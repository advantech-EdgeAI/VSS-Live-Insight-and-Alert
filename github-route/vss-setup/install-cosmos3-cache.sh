#!/bin/bash
# Put the NGC-CLI-downloaded Cosmos3 NVFP4 into RT-VLM's NGC cache volume under the name
# ngc_model_downloader.py looks for, so RT-VLM uses it without downloading again.
set -euo pipefail
SRC=$(find ~/cosmos3-ngc -maxdepth 1 -mindepth 1 -type d | head -1)
NAME=nim_nvidia_cosmos3-nano-reasoner_modelopt-nvfp4-full-quantize-final_format_fix
[ -f "$SRC/model.safetensors" ] || { echo "no model.safetensors in $SRC"; exit 1; }
docker run --rm -v vss_rtvi-ngc-model-cache:/cache -v "$SRC":/src:ro alpine \
  sh -c "rm -rf /cache/$NAME.tmp && cp -a /src /cache/$NAME.tmp && mv /cache/$NAME.tmp /cache/$NAME && chown -R 1001:1001 /cache/$NAME && ls -la /cache/$NAME && du -sh /cache/$NAME"
