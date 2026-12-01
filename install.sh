#!/usr/bin/env bash
# Install the VSS 3.3 offline bundle 261118 on a Jetson AGX Thor (run after pull.sh or load.sh;
# setup.sh runs everything in order). Services AND models come from the bundle images: nothing
# here needs the internet or an NGC key.
# Run as the user that will run VSS (any name); sudo is asked once (boot service).
#
#   ./install.sh                       install (containers created, not started)
#   HOST_IP=192.168.1.20 ./install.sh  use this IP for the UI/VST URLs instead of the detected one
#   KEEP_MODEL_IMAGES=1 ./install.sh   keep the model images after copying (default: removed, ~27 GB)
# A model image that is not here yet (SKIP_MODELS=1 ./pull.sh) is pulled from Docker Hub (or $REGISTRY) right before
# it is copied, one at a time, so the peak disk use is one model image instead of all of them.
set -euo pipefail

DIR=$(cd "$(dirname "$0")" && pwd)
LIST="$DIR/images.txt"
VER=261118
CONFIG_IMAGE=vss-offline-config:offline-$VER
VSS=$HOME/video-search-and-summarization
B=$VSS/_builds/lvs-insight-offline
INSIGHT=$HOME/vss-live-insight-and-alert
MARKER=$HOME/.vss-offline-bundle-$VER
# Default: Docker Hub, one repo, tag = Harbor name with "/" and ":" -> "-".
# REGISTRY=172.17.4.45:5000/vss3.3-offline: company Harbor, <registry>/<harbor name>.
# Images Docker Hub could not take (big layers) are on the GHCR mirror with the same tag,
# so each image is tried on Docker Hub first, then on GHCR.
REPO="${REPO:-docker.io/ispsae/vss-3.3-offline-bundle}"
MIRROR="${MIRROR:-ghcr.io/advantech-edgeai/vss-3.3-offline-bundle}"
REGISTRY="${REGISTRY:-}"
refs() { if [ -n "$REGISTRY" ]; then echo "$REGISTRY/$1"
         else t=$(echo "$1" | tr '/:' '--'); echo "$REPO:$t"; echo "$MIRROR:$t"; fi; }
# pull_as <harbor name> <local name>: pull from the first place that has it, keep only the local name
pull_as() {
  local r
  for r in $(refs "$1"); do
    if docker pull -q "$r" < /dev/null >/dev/null 2>&1; then
      docker tag "$r" "$2" || return 1
      [ "$r" = "$2" ] || docker rmi "$r" < /dev/null >/dev/null
      return 0
    fi
  done
  return 1
}
FROM="${REGISTRY:-$REPO + $MIRROR}"
HOST_IP="${HOST_IP:-$(ip -4 route get 1.1.1.1 2>/dev/null | sed -n 's/.* src \([0-9.]*\).*/\1/p')}"

step() { echo; echo "=== $(date +%T) $*"; }
die() { echo "ERROR: $*" >&2; exit 1; }
trap 'echo "ERROR: install.sh stopped at line $LINENO: $BASH_COMMAND" >&2' ERR
filled() {  # volume exists and is not empty
  docker volume inspect "$1" >/dev/null 2>&1 &&
    docker run --rm --runtime runc -v "$1:/d:ro" alpine:3.24.1 sh -c '[ -n "$(ls -A /d)" ]' < /dev/null 2>/dev/null
}
entries() { grep -vE '^\s*(#|$)' "$LIST"; }

step "1/6 checks"
[ "$(uname -m)" = aarch64 ] || die "not an aarch64 Jetson"
grep -q "R39 (release), REVISION: 2.1" /etc/nv_tegra_release || die "L4T must be R39.2.1 (same as the source host MIC-741)"
docker info --format '{{json .Runtimes}}' | grep -q '"nvidia"' || die "NVIDIA container runtime missing: sudo bash scripts/host-prereqs.sh"
dpkg -s nvidia-l4t-gstreamer >/dev/null 2>&1 || die "nvidia-l4t-gstreamer missing (RT-VLM live streams need it): see README"
[ -n "$HOST_IP" ] || die "could not detect the host IP; run with HOST_IP=<ip> ./install.sh"
# model images are checked in step 5 (pulled there if missing, or already in their volume)
missing=$(entries | while read -r type src _ vol; do
  [ "$type" = model ] && continue
  docker image inspect "$src" >/dev/null 2>&1 || echo "$src"; done)
[ -z "${missing// /}" ] || die "images missing, run pull.sh or load.sh first:$(printf '\n  %s' $missing)"
echo "  ok (user $USER, HOST_IP $HOST_IP)"

step "2/6 configs from $CONFIG_IMAGE"
if [ -f "$MARKER" ]; then
  echo "  already restored by an earlier run ($MARKER), skipping"
else
  for d in "$VSS" "$INSIGHT" "$HOME/vss-translation-service" "$HOME/vss-setup" "$HOME/demo-rtsp"; do
    [ -e "$d" ] && die "$d already exists; remove it or install on a clean host"
  done
  cid=$(docker create "$CONFIG_IMAGE")
  docker cp "$cid:/bundle/." "$HOME/"
  docker rm "$cid" >/dev/null
  # Host-specific placeholders -> this host. The NGC key stays a placeholder: the models are
  # in the bundle (tested on MIC-741 with the cable unplugged and the placeholder key).
  for f in "$B/override.env" "$B/resolved.yml" "$INSIGHT/.env"; do
    sed -i -e "s#__VSS_HOME__#$HOME#g" -e "s#__HOST_IP__#$HOST_IP#g" "$f"
  done
  echo "$CONFIG_IMAGE restored $(date -Is), HOST_IP $HOST_IP" > "$MARKER"
  echo "  restored VSS repo + lvs-insight-offline build, Live Insight settings, ~/vss-setup scripts"
fi
# The scripts come from this checkout (newer than the config image when the repo was updated).
cp "$DIR"/scripts/*.sh "$HOME/vss-setup/" && chmod +x "$HOME"/vss-setup/*.sh
echo "  ~/vss-setup scripts updated from $DIR/scripts"

step "3/6 data directories"
DATA=$VSS/deploy/docker/data-dir
for d in data_log/analytics_cache data_log/calibration_toolkit data_log/elastic/data data_log/elastic/logs \
         data_log/kafka data_log/redis/data data_log/redis/log data_log/vss_video_analytics_api \
         data_log/vst/clip_storage data_log/nvstreamer/vst_data agent_eval/dataset agent_eval/results \
         models videos/dev-profile-lvs; do
  mkdir -p "$DATA/$d"
done
chmod -R a+rwx "$DATA/data_log" "$DATA/agent_eval" "$DATA/models" "$DATA/videos"
mkdir -p "$INSIGHT/data/videos" "$INSIGHT/data/clips" "$INSIGHT/data/rtsp"
echo "  ok"

step "4/6 create containers and volumes (not started)"
docker compose -f "$B/resolved.yml" up --no-start --pull never < /dev/null 2>&1 | grep -vE "Created|Creating" || true
docker compose --project-directory "$INSIGHT" -f "$INSIGHT/compose.yml" --env-file "$INSIGHT/.env" \
  up --no-start --no-build --pull never < /dev/null 2>&1 | grep -vE "Created|Creating" || true

step "5/6 models -> volumes (LLM, VLM, translation)"
entries | while read -r type src dst vol; do
  [ "$type" = model ] || continue
  if filled "$vol"; then
    echo "  $vol already filled, skipping"
  else
    if ! docker image inspect "$src" >/dev/null 2>&1; then
      echo "  pulling $dst"
      pull_as "$dst" "$src" ||
        die "$src is not here and could not be pulled from $FROM (pull.sh / load.sh first)"
    fi
    t0=$(date +%s)
    # cp -a keeps file owners (Lightning uid 1000, Cosmos uid 1001); the volume root gets
    # the owner and mode of /model, which is the source volume's root.
    # Docker Hub model images store big files as <name>.vsspart.000, .001, ... (small layers
    # upload faster, build/split-model-layer.py): join them back with the same owner/mode/mtime.
    size=$(docker run --rm --runtime runc -v "$vol:/dst" "$src" sh -c '
      cp -a /model/. /dst/ &&
      find /dst -type f -name "*.vsspart.000" | while read -r p; do
        f=${p%.vsspart.000}
        cat "$f".vsspart.* > "$f" && chown "$(stat -c %u:%g "$p")" "$f" && chmod "$(stat -c %a "$p")" "$f" &&
          touch -r "$p" "$f" && rm -f "$f".vsspart.* || exit 1
      done &&
      chown "$(stat -c %u:%g /model)" /dst && chmod "$(stat -c %a /model)" /dst && du -sh /dst | cut -f1' \
      < /dev/null) || die "copying $src into $vol failed (disk full?)"
    echo "  $vol <- $src: $size ($(( $(date +%s) - t0 ))s)"
  fi
  if [ "${KEEP_MODEL_IMAGES:-0}" != 1 ] && docker image inspect "$src" >/dev/null 2>&1; then
    docker rmi "$src" < /dev/null >/dev/null && echo "  removed image $src (copied into $vol; KEEP_MODEL_IMAGES=1 keeps it)"
  fi
done

step "6/6 boot service (starts the stack in order at boot)"
sed -e "s#__VSS_USER__#$USER#g" -e "s#__VSS_HOME__#$HOME#g" "$DIR/systemd/vss-offline.service" > /tmp/vss-offline.service
sudo install -m 644 /tmp/vss-offline.service /etc/systemd/system/vss-offline.service
sudo systemctl daemon-reload
sudo systemctl enable vss-offline.service >/dev/null 2>&1
echo "  vss-offline.service enabled"

cat <<EOF

Installed (services + models). Next:
  ~/vss-setup/vss-ctl.sh start      (first start ~10 min; it also starts at every boot)
  VSS UI http://$HOST_IP:7777/   Live Insight http://$HOST_IP:8088/
Status: ~/vss-setup/vss-ctl.sh status    Stop: ~/vss-setup/vss-ctl.sh stop
EOF
