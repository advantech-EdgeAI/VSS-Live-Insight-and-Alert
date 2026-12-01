#!/usr/bin/env bash
# Copy the bundle from Harbor to Docker Hub, registry to registry (no local copy), with crane.
# Docker Hub keeps everything in ONE repo; the tag is the Harbor name with "/" and ":" -> "-":
#   172.17.4.45:5000/vss3.3-offline/vss-rt-vlm:3.3.0-offline-261118
#   -> docker.io/ispsae/vss-3.3-offline-bundle:vss-rt-vlm-3.3.0-offline-261118
#
#   docker login            (Docker Hub account that can push to ispsae)
#   build/push-dockerhub.sh [harbor-name ...]     default: every entry in images.txt
#   SKIP="name1 name2" build/push-dockerhub.sh    leave some out
#   P=6 JOBS=8 build/push-dockerhub.sh             images in parallel / layers per image
# Safe to re-run: tags already on Docker Hub with the same digest are skipped.
#
# Speed: from the office network each TCP connection to Docker Hub gets only ~150 KB/s, while
# the uplink is ~70 Mbit/s. So HTTP/2 is turned off (it multiplexes every layer of an image on
# ONE connection) and many layers are uploaded at once. A single big layer is still limited to
# ~150 KB/s (about 2 h per GB), and long uploads are often cut off and start over.
# Images with big layers go to GHCR instead (faster, and it survived a 4.9 GB layer):
#   DST=ghcr.io/advantech-edgeai/vss-3.3-offline-bundle build/push-dockerhub.sh <harbor name> ...
# pull.sh / install.sh try Docker Hub first, then GHCR.
set -uo pipefail
SRC="${SRC:-172.17.4.45:5000/vss3.3-offline}"
DST="${DST:-docker.io/ispsae/vss-3.3-offline-bundle}"
DIR=$(cd "$(dirname "$0")/.." && pwd)
command -v crane >/dev/null || { echo "need crane (brew install crane)"; exit 1; }

if [ $# -gt 0 ]; then names="$*"
else names=$(grep -vE '^\s*(#|$)' "$DIR/images.txt" | awk '{print $3}'); fi

export GODEBUG=http2client=0 SRC DST
one() {
  n=$1
  tag=$(echo "$n" | tr '/:' '--')
  # crane --insecure: Harbor has a self-signed certificate
  src_d=$(crane digest --insecure "$SRC/$n" 2>/dev/null) || { echo "$(date +%T) FAIL  $n (not on Harbor)"; return 1; }
  if [ "$(crane digest "$DST:$tag" 2>/dev/null)" = "$src_d" ]; then
    echo "$(date +%T) skip  $tag (already there)"; return 0
  fi
  t0=$(date +%s)
  echo "$(date +%T) start $tag"
  err=$(mktemp)
  if crane copy --insecure --jobs "${JOBS:-8}" "$SRC/$n" "$DST:$tag" >/dev/null 2>"$err"; then
    echo "$(date +%T) ok    $tag ($(( $(date +%s) - t0 ))s)"; rm -f "$err"
  else
    echo "$(date +%T) FAIL  $tag: $(tail -1 "$err")"; rm -f "$err"; return 1
  fi
}
export -f one

todo=""
for n in $names; do
  case " ${SKIP:-} " in *" $n "*) echo "$(date +%T) held  $n";; *) todo="$todo $n";; esac
done
# xargs exits non-zero if any copy failed
echo $todo | tr ' ' '\n' | grep . | xargs -P "${P:-6}" -I{} bash -c 'one "$1"' _ {}
rc=$?
echo "$(date +%T) done (exit $rc)"
exit $rc
