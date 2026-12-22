#!/usr/bin/env bash
# Validate every stack's Compose file with `docker compose config`, and each override
# file (compose.<name>.yaml) together with its stack's compose.yaml. Variables that
# would come from the host's env files are unset here, so Compose warns about them;
# only errors fail the check.
set -uo pipefail

status=0
check() {
  local label=$1; shift
  if out=$(docker compose "$@" config --quiet 2>&1); then
    echo "ok    $label"
  else
    echo "FAIL  $label"
    echo "$out" | grep -v 'variable is not set' | sed 's/^/      /'
    status=1
  fi
}

for base in */compose.yaml; do
  dir=${base%/compose.yaml}
  check "$base" --project-directory "$dir" -f "$base"
  for override in "$dir"/compose.*.yaml; do
    [ -e "$override" ] || continue
    check "$base + ${override##*/}" --project-directory "$dir" -f "$base" -f "$override"
  done
done

exit $status
