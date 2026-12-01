#!/usr/bin/env python3
"""Split one big model layer (tar stream on stdin) into many small .tar.gz layers.

Why: from the office network every TCP connection to Docker Hub gets only ~150 KB/s, so a
20 GB layer would take a day and a half. Many small layers upload in parallel instead
(build/push-layers). A file bigger than --part is stored as <name>.vsspart.000, .001, ...
(same owner, mode and mtime); install.sh joins the parts back after copying /model.

  crane blob --insecure <harbor repo>@<layer digest> | gzip -dc | \
      build/split-model-layer.py OUT_DIR [--layer 400] [--part 400]      (MB)

Entries keep their order, so directories come before their files and hardlinks after
their targets. Writes OUT_DIR/layer-000.tar.gz, layer-001.tar.gz, ...
"""
import argparse, copy, gzip, os, sys, tarfile

ap = argparse.ArgumentParser()
ap.add_argument("out")
ap.add_argument("--layer", type=int, default=400, help="target layer size, MB")
ap.add_argument("--part", type=int, default=400, help="split files bigger than this, MB")
a = ap.parse_args()
LAYER, PART = a.layer << 20, a.part << 20
os.makedirs(a.out, exist_ok=True)


class Limited:
    """Read at most n bytes from f (one part of a member's data)."""
    def __init__(self, f, n): self.f, self.n = f, n
    def read(self, k=-1):
        if self.n <= 0: return b""
        k = self.n if k < 0 else min(k, self.n)
        b = self.f.read(k); self.n -= len(b); return b


idx, cur, cur_size = 0, None, 0
def layer():
    global idx, cur, cur_size
    if cur is None or cur_size >= LAYER:
        if cur is not None:
            cur.close(); cur.fileobj.close()
            print(f"layer-{idx - 1:03d} {cur_size / 1e6:8.0f} MB", flush=True)
        gz = gzip.open(os.path.join(a.out, f"layer-{idx:03d}.tar.gz"), "wb", compresslevel=1)
        cur, cur_size, idx = tarfile.open(fileobj=gz, mode="w", format=tarfile.PAX_FORMAT), 0, idx + 1
    return cur


src = tarfile.open(fileobj=sys.stdin.buffer, mode="r|")
files = parts = 0
for m in src:
    if m.isfile() and m.size > PART:
        f = src.extractfile(m)
        for i, off in enumerate(range(0, m.size, PART)):
            p = copy.copy(m)
            p.name = f"{m.name}.vsspart.{i:03d}"
            p.size = min(PART, m.size - off)
            p.pax_headers = {}
            layer().addfile(p, Limited(f, p.size)); cur_size += p.size
            parts += 1
    else:
        layer().addfile(m, src.extractfile(m) if m.isfile() else None)
        cur_size += m.size + 512
    files += 1
cur.close(); cur.fileobj.close()
print(f"layer-{idx - 1:03d} {cur_size / 1e6:8.0f} MB", flush=True)
print(f"done: {files} entries, {parts} parts, {idx} layers", flush=True)
