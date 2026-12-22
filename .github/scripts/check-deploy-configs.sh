#!/usr/bin/env bash
# Check the Doco-CD deploy configs against the repo: every working_dir exists and has
# its compose files, and every stack folder is deployed by at least one target (a
# stack that is in git but in no deploy config never runs).
set -uo pipefail

status=0
deployed=$(mktemp)

for cfg in doco-cd/deploy/.doco-cd.*.yaml; do
  # One YAML document per stack: working_dir, then compose_files (default compose.yaml).
  while IFS=$'\t' read -r dir files; do
    echo "$dir" >> "$deployed"
    if [ ! -d "$dir" ]; then
      echo "FAIL  $cfg: working_dir '$dir' does not exist"
      status=1
      continue
    fi
    for f in $files; do
      if [ ! -f "$dir/$f" ]; then
        echo "FAIL  $cfg: $dir/$f does not exist"
        status=1
      fi
    done
  done < <(yq -N '[.working_dir, ((.compose_files // ["compose.yaml"]) | join(" "))] | @tsv' "$cfg")
done

for base in */compose.yaml; do
  dir=${base%/compose.yaml}
  if ! grep -qx "$dir" "$deployed"; then
    echo "FAIL  $dir/ is in no doco-cd/deploy/.doco-cd.*.yaml, so it is never deployed"
    status=1
  fi
done

[ $status -eq 0 ] && echo "ok    deploy configs match the stack folders"
exit $status
