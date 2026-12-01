#!/usr/bin/env python3
"""Push a Docker volume to Harbor as an image (base alpine + /model) WITHOUT a local copy.

Packaging a model with `docker commit` needs about 2x the model size of free disk (the
containerd image store keeps the compressed blob and the unpacked snapshot). This streams
the volume as a gzip tar layer straight to the registry instead: no extra disk at all.
The result is a normal image: `docker run --rm -v vol:/dst IMAGE sh -c "cp -a /model/. /dst/"`.

Run inside a container that has Python 3 (build/push-volume.sh does this):
  /src       the volume (read-only)
  /auth.json ~/.docker/config.json after `docker login 172.17.4.45:5000` (only the auth is read)
  /ca.crt    the Harbor CA certificate
"""
import argparse, base64, gzip, hashlib, json, os, re, ssl, sys, tarfile, time
import urllib.error, urllib.parse, urllib.request

REG = "172.17.4.45:5000"
CHUNK = 64 * 1024 * 1024
OCI_INDEX = "application/vnd.oci.image.index.v1+json"
OCI_MANIFEST = "application/vnd.oci.image.manifest.v1+json"
DOCKER_LIST = "application/vnd.docker.distribution.manifest.list.v2+json"
DOCKER_MANIFEST = "application/vnd.docker.distribution.manifest.v2+json"


def log(msg):
    print(time.strftime("%H:%M:%S"), msg, flush=True)


class Registry:
    def __init__(self, scopes):
        self.ctx = ssl.create_default_context(cafile="/ca.crt")
        self.basic = json.load(open("/auth.json"))["auths"][REG]["auth"]
        self.scopes = scopes
        self.token = None
        self.refresh()

    def refresh(self):
        try:
            urllib.request.urlopen(f"https://{REG}/v2/", context=self.ctx, timeout=30)
        except urllib.error.HTTPError as e:
            auth = e.headers.get("WWW-Authenticate", "")
        realm = re.search(r'realm="([^"]+)"', auth).group(1)
        service = re.search(r'service="([^"]+)"', auth).group(1)
        q = urllib.parse.urlencode([("service", service)] + [("scope", s) for s in self.scopes])
        r = urllib.request.Request(f"{realm}?{q}", headers={"Authorization": "Basic " + self.basic})
        self.token = json.load(urllib.request.urlopen(r, context=self.ctx, timeout=30))["token"]

    def url(self, path):
        return path if path.startswith("http") else f"https://{REG}{path}"

    def req(self, method, path, data=None, headers=None):
        """One request; refreshes the token on 401 (Harbor tokens expire after 30 min)."""
        for _ in range(3):
            h = dict(headers or {})
            h["Authorization"] = "Bearer " + self.token
            r = urllib.request.Request(self.url(path), data=data, method=method, headers=h)
            try:
                return urllib.request.urlopen(r, context=self.ctx, timeout=600)
            except urllib.error.HTTPError as e:
                if e.code == 401:
                    self.refresh()
                    continue
                raise RuntimeError(f"{method} {path} -> {e.code}: {e.read()[:300]!r}")
        raise RuntimeError(f"{method} {path}: still 401 after token refresh")


class BlobUpload:
    """File-like sink: chunked blob upload (PATCH per 64 MB), resumes after network errors."""

    def __init__(self, reg, repo):
        self.reg, self.repo = reg, repo
        self.loc = reg.req("POST", f"/v2/{repo}/blobs/uploads/").headers["Location"]
        self.off, self.buf, self.sha = 0, bytearray(), hashlib.sha256()

    def write(self, b):
        self.buf += b
        self.sha.update(b)
        if len(self.buf) >= CHUNK:
            self.send()
        return len(b)

    def flush(self):  # called by GzipFile; chunks are sent by size, not on flush
        pass

    def send(self):
        data, self.buf = bytes(self.buf), bytearray()
        start = 0
        for attempt in range(20):
            part = data[start:]
            try:
                r = self.reg.req("PATCH", self.loc, data=part, headers={
                    "Content-Type": "application/octet-stream",
                    "Content-Length": str(len(part)),
                    "Content-Range": f"{self.off + start}-{self.off + len(data) - 1}"})
                self.loc = r.headers["Location"]
                self.off += len(data)
                return
            except (urllib.error.URLError, OSError, RuntimeError) as e:
                log(f"  chunk at {self.off} failed ({e}); retry {attempt + 1}")
                time.sleep(min(60, 5 * (attempt + 1)))
                try:  # how much of this chunk did the registry keep?
                    r = self.reg.req("GET", self.loc)
                    end = int(r.headers.get("Range", "0-0").split("-")[1])
                    self.loc = r.headers.get("Location", self.loc)
                    start = max(0, end + 1 - self.off)
                except Exception as e2:
                    log(f"  status check failed ({e2})")
        raise RuntimeError("blob upload failed after 20 retries")

    def finish(self):
        if self.buf:
            self.send()
        digest = "sha256:" + self.sha.hexdigest()
        sep = "&" if "?" in self.loc else "?"
        self.reg.req("PUT", f"{self.loc}{sep}digest={digest}", data=b"", headers={"Content-Length": "0"})
        return digest, self.off


class Tee:
    """tar stream -> sha256 of the uncompressed layer (diff_id) + gzip -> upload."""

    def __init__(self, gz):
        self.gz, self.sha, self.n = gz, hashlib.sha256(), 0

    def write(self, b):
        self.sha.update(b)
        self.n += len(b)
        return self.gz.write(b)


def walk(src, excludes):
    for root, dirs, files in os.walk(src):
        rel = os.path.relpath(root, src)
        dirs[:] = sorted(d for d in dirs if os.path.normpath(os.path.join(rel, d)) not in excludes)
        yield rel
        for f in sorted(files):
            yield os.path.normpath(os.path.join(rel, f))


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--repo", required=True, help="e.g. vss3.3-offline/models/xyz")
    p.add_argument("--tag", required=True)
    p.add_argument("--base-repo", default="vss3.3-offline/alpine")
    p.add_argument("--base-tag", default="3.24.1-offline-261118")
    p.add_argument("--exclude", action="append", default=[], help="path relative to the volume")
    p.add_argument("--label", action="append", default=[], help="key=value")
    a = p.parse_args()
    excludes = {os.path.normpath(e) for e in a.exclude}

    reg = Registry([f"repository:{a.repo}:pull,push", f"repository:{a.base_repo}:pull"])
    total = sum(os.lstat(os.path.join("/src", r)).st_size for r in walk("/src", excludes)
                if os.path.isfile(os.path.join("/src", r)) and not os.path.islink(os.path.join("/src", r)))
    log(f"{a.repo}:{a.tag}  {total / 1e9:.2f} GB of files, excluded {sorted(excludes) or '-'}")

    # 1. model layer: tar of /src as model/..., gzip level 1 (weights barely compress)
    up = BlobUpload(reg, a.repo)
    gz = gzip.GzipFile(fileobj=up, mode="wb", compresslevel=1, mtime=0)
    tee = Tee(gz)
    t0, last = time.time(), 0
    with tarfile.open(fileobj=tee, mode="w|", format=tarfile.PAX_FORMAT) as tar:
        for rel in walk("/src", excludes):
            arc = "model" if rel == "." else "model/" + rel
            path = os.path.join("/src", rel)
            info = tar.gettarinfo(path, arcname=arc)
            if info is None:  # socket / fifo
                continue
            if info.isreg():
                with open(path, "rb") as f:
                    tar.addfile(info, f)
            else:
                tar.addfile(info)
            if tee.n - last >= 1e9:
                last = tee.n
                rate = tee.n / (time.time() - t0)
                log(f"  {tee.n / 1e9:6.2f}/{total / 1e9:.2f} GB  {rate / 1e6:5.1f} MB/s  "
                    f"ETA {max(0, total - tee.n) / rate / 60:4.0f} min")
    gz.close()
    layer_digest, layer_size = up.finish()
    diff_id = "sha256:" + tee.sha.hexdigest()
    log(f"layer uploaded {layer_size / 1e9:.2f} GB {layer_digest[:19]} in {(time.time() - t0) / 60:.0f} min")

    # 2. base image (alpine, linux/arm64) layers mounted from base repo, no upload
    acc = ", ".join([OCI_INDEX, OCI_MANIFEST, DOCKER_LIST, DOCKER_MANIFEST])
    r = reg.req("GET", f"/v2/{a.base_repo}/manifests/{a.base_tag}", headers={"Accept": acc})
    m = json.load(r)
    if m.get("mediaType", r.headers.get("Content-Type")) in (OCI_INDEX, DOCKER_LIST) or "manifests" in m:
        d = next(x["digest"] for x in m["manifests"]
                 if x.get("platform", {}).get("architecture") == "arm64" and x["platform"].get("os") == "linux")
        r = reg.req("GET", f"/v2/{a.base_repo}/manifests/{d}", headers={"Accept": acc})
        m = json.load(r)
    mtype = m.get("mediaType") or r.headers.get("Content-Type")
    for l in m["layers"]:
        r = reg.req("POST", f"/v2/{a.repo}/blobs/uploads/?mount={l['digest']}&from={a.base_repo}")
        if r.status != 201:
            raise RuntimeError(f"could not mount base layer {l['digest']} (HTTP {r.status})")
    cfg = json.load(reg.req("GET", f"/v2/{a.base_repo}/blobs/{m['config']['digest']}"))

    # 3. config + manifest
    now = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    cfg["created"] = now
    cfg.setdefault("config", {})["Labels"] = dict(x.split("=", 1) for x in a.label) or None
    cfg["config"]["Cmd"] = ["sh"]
    cfg["rootfs"]["diff_ids"].append(diff_id)
    cfg.setdefault("history", []).append({"created": now, "created_by": "build/push-volume-image.py: /model from a volume"})
    cfg_bytes = json.dumps(cfg, separators=(",", ":")).encode()
    cfg_digest = "sha256:" + hashlib.sha256(cfg_bytes).hexdigest()
    loc = reg.req("POST", f"/v2/{a.repo}/blobs/uploads/").headers["Location"]
    sep = "&" if "?" in loc else "?"
    reg.req("PUT", f"{loc}{sep}digest={cfg_digest}", data=cfg_bytes,
            headers={"Content-Type": "application/octet-stream", "Content-Length": str(len(cfg_bytes))})
    layer_type = ("application/vnd.oci.image.layer.v1.tar+gzip" if mtype == OCI_MANIFEST
                  else "application/vnd.docker.image.rootfs.diff.tar.gzip")
    man = {"schemaVersion": 2, "mediaType": mtype,
           "config": {"mediaType": m["config"]["mediaType"], "size": len(cfg_bytes), "digest": cfg_digest},
           "layers": m["layers"] + [{"mediaType": layer_type, "size": layer_size, "digest": layer_digest}]}
    man_bytes = json.dumps(man, separators=(",", ":")).encode()
    r = reg.req("PUT", f"/v2/{a.repo}/manifests/{a.tag}", data=man_bytes,
                headers={"Content-Type": mtype, "Content-Length": str(len(man_bytes))})
    log(f"OK {REG}/{a.repo}:{a.tag}  manifest {r.headers.get('Docker-Content-Digest', '')[:19]}  "
        f"layer {layer_size / 1e9:.2f} GB  diff_id {diff_id[:19]}")


if __name__ == "__main__":
    try:
        main()
    except Exception as e:
        log(f"FAIL {e}")
        sys.exit(1)
