#!/usr/bin/env bash
# Push every image in images.txt to Harbor, smallest first. Each local image is tagged with
# its Harbor name, pushed, and the extra tag removed again. Safe to re-run: layers already in
# Harbor are skipped by docker push. Needs `docker login 172.17.4.45:5000` first.
#   build/push.sh                 push everything in images.txt
#   REGISTRY=host:port/project build/push.sh
R="${REGISTRY:-172.17.4.45:5000/vss3.3-offline}"
D=$(cd "$(dirname "$0")/.." && pwd)   # repo root (images.txt)
list=$(while read -r type src dst _; do
  case "$type" in (''|\#*) continue;; esac
  echo "$(docker image inspect -f '{{.Size}}' "$src") $src $dst"
done < "$D/images.txt" | sort -n)
n=$(echo "$list" | wc -l); i=0; failed=0
echo "$(date +%T) start: $n images -> $R"
while read -r size src dst; do
  i=$((i+1)); t0=$(date +%s)
  docker tag "$src" "$R/$dst"
  if out=$(docker push "$R/$dst" 2>&1); then
    dt=$(( $(date +%s) - t0 ))
    echo "$(date +%T) [$i/$n] OK   $dst  $(awk -v s=$size 'BEGIN{printf "%.2f GB", s/1e9}')  ${dt}s  $(echo "$out" | grep -o 'digest: sha256:[0-9a-f]\{12\}')"
  else
    failed=$((failed+1)); echo "$(date +%T) [$i/$n] FAIL $dst"; echo "$out" | tail -3 | sed 's/^/      /'
  fi
  docker rmi "$R/$dst" >/dev/null 2>&1
done <<< "$list"
echo "$(date +%T) done: failed=$failed"
[ "$failed" -eq 0 ]
