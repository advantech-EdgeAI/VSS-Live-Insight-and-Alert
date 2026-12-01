#!/bin/bash
# Deploy the VSS 3.3 alerts profile in alert-verification mode (MODE=2d_cv) on MIC-743 (AGX Thor).
# LLM + VLM = Omni vLLM (~/vss-setup/omni-vllm.sh). RT-VLM is an openai-compat proxy (no weights).
# Usage: ~/vss-setup/deploy-alerts.sh [extra compose up args]   (log: ~/vss-setup/deploy-alerts.log)
set -euo pipefail
cd ~/video-search-and-summarization/deploy/docker
P=developer-profiles/dev-profile-alerts
export VSS_CONTAINER_TAG=3.3.0
# advantech-account key: the gmail key ~/.ngc_api_key has no Cosmos3 NVFP4 entitlement (402)
export NGC_CLI_API_KEY="$(cat ~/.ngc_api_key_advantech)" NGC_API_KEY="$(cat ~/.ngc_api_key_advantech)"
DC=(docker compose -p vss -f compose.yml -f ~/vss-setup/compose.alerts-thor.yml
    --env-file containers.env --env-file $P/.env --env-file $P/user-overrides.env)
"${DC[@]}" up --detach --pull missing --build --remove-orphans --wait --wait-timeout 3600 "$@"
