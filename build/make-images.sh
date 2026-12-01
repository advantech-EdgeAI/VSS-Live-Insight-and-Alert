#!/usr/bin/env bash
# Build the non-original images of the VSS 3.3 offline bundle on the SOURCE host
# (MIC-741: AGX Thor, L4T R39.2.1, user mic-741, build lvs-insight-offline running and
# verified). Same approach as the 3.2.1 bundle (GitLab vss-3.2.1-offline-bundle). Run
# step by step:
#
#   build/make-images.sh commits   # 5 "-offline" images with the runtime installs done (build/offline-images)
#   build/make-images.sh compile   # Live Insight + translation compiled with Cython
#   build/make-images.sh config    # vss-offline-config image (deploy dir + build + scripts,
#                                  # host values replaced by placeholders, NGC key removed)
#   build/audit.sh, then build/push.sh (or build/save.sh for a tar archive)
#
# Models (Lightning NIM cache, Cosmos3 NVFP4) are NOT packaged in this version.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
VER=261118
# The source host (where the stack was built and tested): its home dir and IP become placeholders.
SRC_HOME=${SRC_HOME:-$HOME}
SRC_IP=${SRC_IP:-$(ip -4 route get 1.1.1.1 2>/dev/null | sed -n 's/.* src \([0-9.]*\).*/\1/p')}
BUILD=lvs-insight-offline

commits() {
  # Containers that install packages from the internet at every start get "-offline" images
  # with the install already done. Their installers keep a marker file, so the container
  # skips the download. Unlike 3.2.1 (docker commit), these are Dockerfile builds on the
  # stock image (build/offline-images/), so no runtime env (host IP, DB names) leaks in.
  # The agent image has no shell: its codecs dir is copied from a commit of a running agent
  # that already installed them (INSTALL_PROPRIETARY_CODECS=true).
  local O="$ROOT/build/offline-images"
  docker commit vss-agent nvcr.io/nvidia/vss-core/vss-agent:3.3.0-codecs-src
  docker build -t alpine:3.24.1-gettext-yq-offline "$O/alpine-gettext-yq"
  docker build -t docker.elastic.co/logstash/logstash:9.4.4-offline "$O/logstash"
  docker build -t nvcr.io/nvidia/vss-core/vss-agent:3.3.0-offline \
    --build-arg CODECS_FROM=nvcr.io/nvidia/vss-core/vss-agent:3.3.0-codecs-src "$O/agent"
  docker build -t nvcr.io/nvidia/vss-core/vss-vios-streamprocessing:3.3.0-offline "$O/vst-streamprocessing"
  docker build -t nvcr.io/nvidia/vss-core/vss-vios-nvstreamer:3.3.0-offline "$O/vst-nvstreamer"
  docker rmi nvcr.io/nvidia/vss-core/vss-agent:3.3.0-codecs-src
}

compile() {
  # Built from the already-built source images (vss-live-insight-and-alert 8a85a68,
  # vss-translation-service 7664230); the source images stay tagged source-<sha>.
  docker build -f "$ROOT/compile/insight/Dockerfile"     -t vss-live-insight-app:latest         ~/vss-live-insight-and-alert
  docker build -f "$ROOT/compile/translation/Dockerfile" -t vss-live-insight-translation:latest ~/vss-translation-service
}

config() {
  local stage=~/vss-bundle-$VER/config
  rm -rf "$stage"; mkdir -p "$stage/bundle"
  cd ~
  # sdrc files rendered from *.tmpl at runtime are root-owned and regenerated on start
  find video-search-and-summarization/deploy/docker -type f \
    \( -path '*/sdrc/configs/*.tmpl' -o -path '*/sdrc/*/configs/*.tmpl' \) | sed 's/\.tmpl$//' > "$stage/rendered.txt"
  tar -cf - \
    --exclude='.git' --exclude='__pycache__' \
    --exclude='video-search-and-summarization/deploy/docker/data-dir' \
    --exclude='video-search-and-summarization/deploy/docker/services/infra/sdrc/log' \
    --exclude='video-search-and-summarization/deploy/docker/services/infra/sdrc/.wdm-env' \
    -X "$stage/rendered.txt" \
    --exclude='video-search-and-summarization/_builds' \
    video-search-and-summarization \
    vss-live-insight-and-alert/compose.yml vss-live-insight-and-alert/.env vss-live-insight-and-alert/config \
    demo-rtsp/mediamtx.yml \
    | tar -xf - -C "$stage/bundle"
  # Only the offline build goes in (the other _builds are experiments on the source host).
  mkdir -p "$stage/bundle/video-search-and-summarization/_builds"
  cp -a "video-search-and-summarization/_builds/$BUILD" "$stage/bundle/video-search-and-summarization/_builds/"
  # Bundle scripts (vss-ctl.sh, host-prereqs.sh, model download helpers) from this repo.
  mkdir -p "$stage/bundle/vss-setup"
  cp "$ROOT"/scripts/*.sh "$stage/bundle/vss-setup/"
  # Live Insight / translation ship as compiled images; only their compose settings go
  # here. The translation dir must exist (compose build context) but stays empty.
  mkdir -p "$stage/bundle/vss-translation-service"
  if find "$stage/bundle/vss-live-insight-and-alert" "$stage/bundle/vss-translation-service" -name '*.py' | grep -q .; then
    echo "ERROR: Live Insight / translation source found in config bundle" >&2; exit 1
  fi
  # Host-specific values -> placeholders that install.sh fills on the target.
  grep -rlE "$SRC_HOME|$SRC_IP|nvapi-[A-Za-z0-9_-]{20,}" "$stage/bundle" 2>/dev/null \
    | grep -v '/skills/\|/.github/\|/docs/' | while read -r f; do
      sed -i -E -e "s#$SRC_HOME#__VSS_HOME__#g" -e "s#$SRC_IP#__HOST_IP__#g" \
        -e 's#nvapi-[A-Za-z0-9_-]{20,}#__NGC_API_KEY__#g' "$f"
      echo "  placeholders: ${f#$stage/bundle/}"
    done
  if grep -rnqE "nvapi-[A-Za-z0-9_-]{20,}|hf_[A-Za-z0-9]{20,}" "$stage/bundle"; then
    echo "ERROR: key-like value found in $stage/bundle" >&2; exit 1
  fi
  if grep -rlqE "$SRC_HOME|$SRC_IP" "$stage/bundle/video-search-and-summarization/_builds" \
       "$stage/bundle/vss-live-insight-and-alert" "$stage/bundle/vss-setup"; then
    echo "ERROR: source host path/IP left in bundle" >&2; exit 1
  fi
  cp "$ROOT/build/config/Dockerfile" "$stage/Dockerfile"
  printf '%s\n' rendered.txt Dockerfile > "$stage/.dockerignore"
  docker build -t "vss-offline-config:offline-$VER" "$stage"
}

case "${1:-}" in
  commits|compile|config) "$1" ;;
  *) echo "usage: $0 commits|compile|config" >&2; exit 2 ;;
esac
