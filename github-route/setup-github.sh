#!/usr/bin/env bash
# GitHub route: official VSS 3.3 (v3.3.0) from GitHub + the launch scripts and settings that were
# verified on MIC-741 (base / lvs / realtime-alert) and MIC-743 (alert-verification / search).
# Puts them in place on a new AGX Thor (L4T R39.2.1); it does not start anything.
#
#   sudo bash ../scripts/host-prereqs.sh            (once, then log out and in)
#   NGC_API_KEY=<Advantech org key> ./setup-github.sh
#   HOST_IP=192.168.1.20 NGC_API_KEY=... ./setup-github.sh   (default IP: detected)
#   SKIP_MODELS=1 ...                               skip the Cosmos3 NVFP4 download
#
# Afterwards:  ~/vss-setup/vss-up.sh base | lvs | alerts      (alerts = realtime-alert)
#              ~/vss-setup/deploy-alerts.sh < /dev/null        (alert-verification)
#              ~/vss-setup/deploy-search.sh < /dev/null        (search)
set -euo pipefail
D=$(cd "$(dirname "$0")" && pwd)
VSS=$HOME/video-search-and-summarization
TAG=v3.3.0
KEYFILE=$HOME/.ngc_api_key_advantech
HOST_IP="${HOST_IP:-$(ip -4 route get 1.1.1.1 2>/dev/null | sed -n 's/.* src \([0-9.]*\).*/\1/p')}"
STAMP=$(date +%Y%m%d-%H%M%S)

step() { echo; echo "=== $*"; }
die() { echo "ERROR: $*" >&2; exit 1; }
put() {  # put <src> <dst>: copy with placeholders filled; an existing different file is kept as .bak-<stamp>
  local src=$1 dst=$2 tmp
  mkdir -p "$(dirname "$dst")"
  tmp=$(mktemp)
  sed -e "s#__VSS_HOME__#$HOME#g" -e "s#__HOST_IP__#$HOST_IP#g" "$src" > "$tmp"
  if [ -f "$dst" ] && ! cmp -s "$tmp" "$dst"; then cp -p "$dst" "$dst.bak-$STAMP"; echo "  kept old $dst.bak-$STAMP"; fi
  install -m "$( [ -x "$src" ] || [[ "$src" == *.sh ]] && echo 755 || echo 644)" "$tmp" "$dst"; rm -f "$tmp"
}

step "1/7 checks"
grep -q "R39 (release), REVISION: 2.1" /etc/nv_tegra_release 2>/dev/null || die "L4T must be R39.2.1 (verified on it)"
docker info --format '{{json .Runtimes}}' 2>/dev/null | grep -q '"nvidia"' ||
  die "Docker with the NVIDIA runtime is missing: sudo bash $D/../scripts/host-prereqs.sh, then log out and in"
dpkg -s nvidia-l4t-gstreamer >/dev/null 2>&1 || die "nvidia-l4t-gstreamer missing (realtime-alert needs it): host-prereqs.sh"
[ -n "$HOST_IP" ] || die "could not detect the IP: HOST_IP=<ip> $0"
echo "  ok (user $USER, HOST_IP $HOST_IP)"

step "2/7 official VSS $TAG from GitHub -> $VSS"
# Git LFS files stay as pointers, the same as the verified MIC-741/743 checkouts (191 pointers,
# none downloaded): ~1.1 GB of integration-test data and prebuilt libraries used only to build
# the services from source. These launch paths run NVIDIA's prebuilt images from NGC.
export GIT_LFS_SKIP_SMUDGE=1
if [ ! -d "$VSS/.git" ]; then
  git clone https://github.com/NVIDIA-AI-Blueprints/video-search-and-summarization.git "$VSS"
fi
git -C "$VSS" fetch --tags -q 2>/dev/null || true
git -C "$VSS" checkout -q "$TAG"
[ "$(git -C "$VSS" describe --tags)" = "$TAG" ] || die "$VSS is not at $TAG"
echo "  $(git -C "$VSS" describe --tags)"

step "3/7 NGC key -> $KEYFILE"
if [ -s "$KEYFILE" ]; then
  echo "  already there"
else
  [ -n "${NGC_API_KEY:-}" ] || die "set NGC_API_KEY=<Advantech org key> (a personal key gets 402 for Cosmos3 NVFP4)"
  (umask 077; printf '%s\n' "$NGC_API_KEY" > "$KEYFILE")
  echo "  written (600)"
fi

step "4/7 launch scripts -> ~/vss-setup"
for f in "$D"/vss-setup/*; do put "$f" "$HOME/vss-setup/$(basename "$f")"; done
echo "  $(ls "$D"/vss-setup | wc -l) files"

step "5/7 settings -> $VSS (builds, alerts/search overrides, GDINO threshold)"
(cd "$D/overlay" && find . -type f) | while read -r f; do put "$D/overlay/$f" "$VSS/${f#./}"; done
# alert-verification on Thor: GDINO finds no people at the stock 0.5 threshold (MIC-743, 2026-11-06)
G=$VSS/deploy/docker/developer-profiles/dev-profile-alerts/deepstream/configs/config_triton_nvinferserver_gdino.txt
sed -i 's/"person \. ;0\.5"/"person . ;0.3"/' "$G"
grep -q '"person . ;0.3"' "$G" && echo "  GDINO person threshold 0.3"
# data directories (what dev-profile.sh up creates, for every profile)
DATA=$VSS/deploy/docker/data-dir
for d in data_log/analytics_cache data_log/calibration_toolkit data_log/elastic/data data_log/elastic/logs \
         data_log/kafka data_log/redis/data data_log/redis/log data_log/vss_video_analytics_api \
         agent_eval/dataset agent_eval/results models \
         videos/dev-profile-base videos/dev-profile-lvs videos/dev-profile-alerts videos/dev-profile-search; do
  mkdir -p "$DATA/$d"
done
mkdir -p "$VSS/deploy/docker/engines/gdino" "$VSS/deploy/docker/engines/rtdetr-its"
chmod -R a+rwx "$DATA/data_log" "$DATA/agent_eval" "$DATA/models" "$DATA/videos" "$VSS/deploy/docker/engines"
echo "  data directories ok"

step "6/7 resolve the builds (base-thor, alerts-rt-thor, lvs-thor)"
for b in base-thor alerts-rt-thor lvs-thor; do "$HOME/vss-setup/resolve-build.sh" "$b" | tail -1; done

step "7/7 Cosmos3 Nano Reasoner NVFP4 -> volume vss_rtvi-ngc-model-cache"
NAME=nim_nvidia_cosmos3-nano-reasoner_modelopt-nvfp4-full-quantize-final_format_fix
if [ "${SKIP_MODELS:-0}" = 1 ]; then
  echo "  skipped (SKIP_MODELS=1)"
elif docker run --rm -v vss_rtvi-ngc-model-cache:/c alpine:3.24.1 test -f "/c/$NAME/model.safetensors"; then
  echo "  already in the volume"
else
  command -v ngc >/dev/null || die "NGC CLI missing (host-prereqs.sh installs it)"
  "$HOME/vss-setup/download-cosmos3-nvfp4.sh"
  "$HOME/vss-setup/install-cosmos3-cache.sh"
fi

cat <<EOF

Done. Start one feature at a time (the first start downloads the images and the LLM, ~1-2 h):
  ~/vss-setup/vss-up.sh base                base
  ~/vss-setup/vss-up.sh lvs                 lvs
  ~/vss-setup/vss-up.sh alerts              realtime-alert
  ~/vss-setup/deploy-alerts.sh < /dev/null  alert-verification
  ~/vss-setup/deploy-search.sh < /dev/null  search
  ~/vss-setup/vss-up.sh status | stop
VSS UI http://$HOST_IP:7777/
EOF
