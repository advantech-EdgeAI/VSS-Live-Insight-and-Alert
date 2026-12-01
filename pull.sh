#!/usr/bin/env bash
# Pull the offline bundle from Docker Hub (or Harbor) and re-tag every image back to the local
# name the VSS / Live Insight / LLM compose files expect. Safe to re-run:
# images that are already present under their local name are skipped.
#
#   ./pull.sh                 pull everything in images.txt
#   REGISTRY=172.17.4.45:5000/vss3.3-offline ./pull.sh   pull from the company Harbor instead
#   SKIP_MODELS=1 ./pull.sh   services only; install.sh then pulls each model just before
#                             copying it into its volume (less free disk needed; setup.sh does this)
#
# Model images (models/...) are only pulled here; install.sh copies their /model contents
# into the volumes and removes the images. A model whose volume is already filled is skipped.
set -uo pipefail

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
DIR=$(cd "$(dirname "$0")" && pwd)
LIST="$DIR/images.txt"

entries=$(grep -vE '^\s*(#|$)' "$LIST")
total=$(echo "$entries" | wc -l)
i=0; pulled=0; skipped=0; failed=0

echo "$(date +%T) pulling $total images from $FROM"
filled() {  # volume exists and is not empty
  docker volume inspect "$1" >/dev/null 2>&1 &&
    docker run --rm --runtime runc -v "$1:/d:ro" alpine:3.24.1 sh -c '[ -n "$(ls -A /d)" ]' < /dev/null 2>/dev/null
}

while read -r type src dst vol; do
  i=$((i + 1))
  if [ "$type" = model ] && [ "${SKIP_MODELS:-0}" = 1 ]; then
    echo "$(date +%T) [$i/$total] later $src (install.sh pulls it)"
    skipped=$((skipped + 1))
    continue
  fi
  if [ "$type" = model ] && [ -n "$vol" ] && filled "$vol"; then
    echo "$(date +%T) [$i/$total] skip  $src (already in volume $vol)"
    skipped=$((skipped + 1))
    continue
  fi
  if docker image inspect "$src" >/dev/null 2>&1; then
    echo "$(date +%T) [$i/$total] skip  $src (already present)"
    skipped=$((skipped + 1))
    continue
  fi
  t0=$(date +%s)
  # Keeps only the local name so `docker images` matches the original host.
  if pull_as "$dst" "$src"; then
    echo "$(date +%T) [$i/$total] ok    $src  ($(( $(date +%s) - t0 ))s)"
    pulled=$((pulled + 1))
  else
    echo "$(date +%T) [$i/$total] FAIL  $(refs "$dst" | tr '\n' ' ')"
    failed=$((failed + 1))
  fi
done <<< "$entries"

echo "$(date +%T) done: pulled=$pulled skipped=$skipped failed=$failed"
[ "$failed" -eq 0 ]
