#!/bin/bash
# Deploy the VSS 3.3 search profile on MIC-743 (AGX Thor), fully local (Lightning NIM + RT-VLM
# Cosmos3 NVFP4 + RT-CV + RT-Embed). Env: dev-profile-search/user-overrides.env from
# ~/vss-setup/write_search_overrides.py. Same compose project "vss" as alerts: switching
# recreates shared services and removes alerts-only containers; named volumes and data-dir are kept.
# Switch back to alerts: ~/vss-setup/deploy-alerts.sh </dev/null
# Usage over ssh: ~/vss-setup/deploy-search.sh </dev/null   (stdin must be /dev/null: volume prompt)
set -euo pipefail
cd ~/video-search-and-summarization/deploy/docker
P=developer-profiles/dev-profile-search
export VSS_CONTAINER_TAG=3.3.0
export NGC_CLI_API_KEY="$(cat ~/.ngc_api_key_advantech)" NGC_API_KEY="$(cat ~/.ngc_api_key_advantech)"
DC=(docker compose -p vss -f compose.yml -f ~/vss-setup/compose.search-thor.yml
    --env-file containers.env --env-file $P/.env --env-file $P/user-overrides.env)
"${DC[@]}" up --detach --pull missing --remove-orphans --wait --wait-timeout 3600 "$@"
