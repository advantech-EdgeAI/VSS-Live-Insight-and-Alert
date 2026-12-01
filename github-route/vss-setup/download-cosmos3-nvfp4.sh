#!/bin/bash
# Jetson AI Lab cosmos3-nano command: download Cosmos3 Nano Reasoner NVFP4 from NGC.
# Uses the advantech-account key (gmail key got 402 = no Cosmos3 entitlement).
set -o pipefail
export NGC_CLI_HOME=$HOME/.ngc-advantech
mkdir -p "$NGC_CLI_HOME" ~/cosmos3-ngc
export NGC_CLI_API_KEY="$(cat ~/.ngc_api_key_advantech)" NGC_CLI_ORG=1085948339060263
ngc registry model download-version \
  "nim/nvidia/cosmos3-nano-reasoner:modelopt-nvfp4-full-quantize-final_format_fix" \
  --dest ~/cosmos3-ngc 2>&1 | sed -E "s/nvapi-[A-Za-z0-9_-]+/<masked>/g"
echo "EXIT=$?"
