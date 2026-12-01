#!/usr/bin/env bash
# Push a Docker volume to Harbor as a model image (alpine + /model) with no local copy
# (docker commit would need 2x the model size of free disk). Needs `docker login 172.17.4.45:5000`.
#   build/push-volume.sh <volume> <repo> <tag> [--exclude path]... [--label k=v]...
#   e.g. build/push-volume.sh vss_nemotron_3_5_lightning_cache \
#          vss3.3-offline/models/nemotron-3.5-lightning-cache 2.0.9-offline-261118 \
#          --exclude ngc/hub/tmp --exclude tmp
# Python comes from the compiled Live Insight image (any image with python3 works: PY_IMAGE=...).
set -euo pipefail
[ $# -ge 3 ] || { sed -n '2,8p' "$0"; exit 2; }
vol=$1 repo=$2 tag=$3; shift 3
D=$(cd "$(dirname "$0")" && pwd)
exec docker run --rm --runtime runc --network host --user 0 \
  -v "$vol:/src:ro" \
  -v "$HOME/.docker/config.json:/auth.json:ro" \
  -v /usr/local/share/ca-certificates/harbor-172.17.4.45.crt:/ca.crt:ro \
  -v "$D/push-volume-image.py:/push.py:ro" \
  --entrypoint python3 "${PY_IMAGE:-vss-live-insight-app:latest}" -u /push.py \
  --repo "$repo" --tag "$tag" "$@"
