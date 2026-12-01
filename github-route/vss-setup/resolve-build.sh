#!/usr/bin/env bash
# Resolve a vss-build-vision-ai build (skill references/composition.md "Resolve").
# Usage: ~/vss-setup/resolve-build.sh <build-name>
set -euo pipefail
REPO=$HOME/video-search-and-summarization
BUILD_DIR="$REPO/_builds/$1"
FOUNDATION="$(sed -n "s/^FOUNDATION=//p" "$BUILD_DIR/override.env")"
FOUNDATION_DIR="$REPO/deploy/docker/developer-profiles/dev-profile-$FOUNDATION"
export NGC_CLI_API_KEY="$(cat ~/.ngc_api_key_advantech)"; export NGC_API_KEY="$NGC_CLI_API_KEY"
export VSS_CONTAINER_TAG="$(sed -n "s/^VSS_CONTAINER_TAG=//p" "$BUILD_DIR/override.env")"
cd "$REPO"
docker compose --env-file deploy/docker/containers.env --env-file "$FOUNDATION_DIR/.env" \
  --env-file "$FOUNDATION_DIR/overrides.env" --env-file "$BUILD_DIR/override.env" \
  -f "$BUILD_DIR/compose.yml" config --no-consistency > "$BUILD_DIR/resolved.yml"
python3 skills/vss-build-vision-ai/scripts/normalize_resolved_yml.py "$BUILD_DIR/resolved.yml"
python3 skills/vss-build-vision-ai/scripts/validate_resolved_yml.py "$BUILD_DIR/resolved.yml" \
  --repo-root "$REPO" --expect-container-tag "$VSS_CONTAINER_TAG"
docker compose -f "$BUILD_DIR/resolved.yml" config --quiet && echo "RESOLVED OK: $1"
