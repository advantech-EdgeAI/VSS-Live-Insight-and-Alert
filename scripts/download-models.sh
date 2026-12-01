#!/bin/bash
# BACKUP ONLY. Bundle 261118 ships the models (install.sh copies them into the volumes from the
# Harbor model images). Use this only if a model volume was lost or the model images are not
# reachable, with internet access and an NGC API key whose org is entitled to Cosmos3 (the
# Advantech org key works; a personal key returned 402 for Cosmos3 NVFP4).
#
#   NGC_API_KEY=<key> ~/vss-setup/download-models.sh
#
# 1. Cosmos3 Nano Reasoner NVFP4 (VLM, ~7.6 GB): NGC CLI download, then copied into RT-VLM's
#    cache volume under the name RT-VLM looks for (owner uid 1001, or RT-VLM fails with a
#    PermissionError on .lock).
# 2. Nemotron 3.5 Lightning NIM (LLM, ~22 GB): the NIM downloads it itself at its next start
#    when its cache volume is empty; this script writes the key into the build so it can.
set -euo pipefail
: "${NGC_API_KEY:?set NGC_API_KEY}"
NGC_ORG="${NGC_ORG:-1085948339060263}"
VSS=$HOME/video-search-and-summarization
B=$VSS/_builds/lvs-insight-offline
NAME=nim_nvidia_cosmos3-nano-reasoner_modelopt-nvfp4-full-quantize-final_format_fix
DEST=$HOME/cosmos3-ngc

echo "== NGC key -> build (Lightning NIM downloads its weights at first start)"
sed -i "s#__NGC_API_KEY__#$NGC_API_KEY#g" "$B/resolved.yml" "$B/override.env"

if docker run --rm -v vss_rtvi-ngc-model-cache:/cache alpine:3.24.1 test -f "/cache/$NAME/model.safetensors"; then
  echo "== Cosmos3 NVFP4 already in vss_rtvi-ngc-model-cache"
else
  echo "== Cosmos3 NVFP4 download (NGC CLI)"
  export NGC_CLI_HOME=$HOME/.ngc-vss NGC_CLI_API_KEY="$NGC_API_KEY" NGC_CLI_ORG="$NGC_ORG"
  mkdir -p "$NGC_CLI_HOME" "$DEST"
  ngc registry model download-version \
    "nim/nvidia/cosmos3-nano-reasoner:modelopt-nvfp4-full-quantize-final_format_fix" \
    --dest "$DEST" 2>&1 | sed -E "s/nvapi-[A-Za-z0-9_-]+/<masked>/g"
  SRC=$(find "$DEST" -maxdepth 1 -mindepth 1 -type d | head -1)
  [ -f "$SRC/model.safetensors" ] || { echo "download failed: no model.safetensors in $SRC"; exit 1; }
  docker run --rm -v vss_rtvi-ngc-model-cache:/cache -v "$SRC":/src:ro alpine:3.24.1 \
    sh -c "rm -rf /cache/$NAME.tmp && cp -a /src /cache/$NAME.tmp && mv /cache/$NAME.tmp /cache/$NAME && chown -R 1001:1001 /cache/$NAME && du -sh /cache/$NAME"
fi
echo "== done. Start with: ~/vss-setup/vss-ctl.sh start  (an empty LLM cache downloads ~22 GB first)"
