#!/usr/bin/env bash
# Write the bundle as a file archive (no Harbor): images.tar (docker save of every image in
# images.txt, local names kept) + SHA256SUMS, for load.sh on a host without registry access.
#   build/save.sh <output dir>      e.g. a USB disk or a mounted NAS share (~60 GB free)
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT=${1:?usage: build/save.sh <output dir>}
mkdir -p "$OUT"
imgs=$(grep -vE '^\s*(#|$)' "$ROOT/images.txt" | awk '{print $2}')
echo "$(date +%T) docker save $(echo "$imgs" | wc -l) images -> $OUT/images.tar"
docker save $imgs -o "$OUT/images.tar"
cp "$ROOT"/{images.txt,load.sh,install.sh,README.md} "$OUT/"; cp -r "$ROOT/scripts" "$ROOT/systemd" "$OUT/"
(cd "$OUT" && sha256sum images.tar > SHA256SUMS)
echo "$(date +%T) done: $(du -sh "$OUT/images.tar" | cut -f1). Add nvidia-l4t-gstreamer_39.2.1*.deb to $OUT."
