#!/usr/bin/env bash
# Read-only audit: list images used by the offline VSS stack and flag
# secret-like environment variables / build history. Prints names only, never values.
set -u
PATTERN='KEY|TOKEN|PASSWORD|PASSWD|SECRET|CREDENTIAL'

images=$(
  {
    for p in vss vss-live-insight; do
      docker ps -a --filter "label=com.docker.compose.project=$p" --format '{{.Image}}'
    done
    docker images --format '{{.Repository}}:{{.Tag}}' | grep -- '-offline$'
  } | sort -u
)

printf '%-75s %8s  %-6s %s\n' IMAGE SIZE_GB SOURCE SECRET_ENV_NAMES
total=0
for img in $images; do
  if ! docker image inspect "$img" >/dev/null 2>&1; then
    printf '%-75s %8s  %-6s %s\n' "$img" "-" "-" "IMAGE MISSING"
    continue
  fi
  size=$(docker image inspect -f '{{.Size}}' "$img")
  total=$((total + size))
  case "$img" in
    *-offline) src=commit ;;
    vss-live-insight-*|elasticsearch|vss-*init*|vss-broker-health-check*) src=build ;;
    *) src=pull ;;
  esac
  names=$(docker image inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$img" \
    | grep -E "^[^=]*($PATTERN)[^=]*=." | cut -d= -f1 | tr '\n' ' ')
  hist=$(docker history --no-trunc --format '{{.CreatedBy}}' "$img" 2>/dev/null \
    | grep -ciE "($PATTERN)[A-Z_]*=[^ \$]")
  [ "$hist" -gt 0 ] && names="$names[history:$hist line(s)]"
  printf '%-75s %8.1f  %-6s %s\n' "$img" "$(awk -v s="$size" 'BEGIN{print s/1e9}')" "$src" "${names:-none}"
done
printf '\nTOTAL (no layer sharing): %.1f GB\n' "$(awk -v s="$total" 'BEGIN{print s/1e9}')"
echo
echo "Volumes to ship separately:"
docker system df -v 2>/dev/null | awk '/VOLUME NAME/{f=1;next} f&&NF==0{exit} f' \
  | grep -E 'rtvi|translation|logstash' | awk '{print "  "$1, $3}'
