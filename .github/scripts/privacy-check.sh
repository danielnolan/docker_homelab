#!/usr/bin/env bash
# Fail if a pull request adds site-specific values to this public repo.
#
# Scans only the lines the PR adds (and its commit messages), so existing text never
# trips it. Two pattern sets, both extended regexes, matched case-insensitively:
#   - built in (below): private IPv4 addresses and home-directory paths;
#   - PRIVATE_PATTERNS: one regex per line, from a repository secret, for the things
#     that must not appear here and so can't be written here either (domain, user
#     name, host names, serials...).
# The job log of a public repo is public too, so a hit is reported by file and line
# number only, never with the matching text.
#
# Usage: privacy-check.sh <base-ref>
set -uo pipefail

base=${1:?usage: privacy-check.sh <base-ref>}

# 10/8, 192.168/16, 172.16/12 except the documented proxy subnet 172.20/16.
builtin_patterns='\b(10\.[0-9]{1,3}|192\.168|172\.(1[6-9]|2[1-9]|3[01]))\.[0-9]{1,3}\.[0-9]{1,3}\b
/home/[a-z_][a-z0-9_-]*
/Users/[A-Za-z]'

patterns=$(mktemp)
{
  printf '%s\n' "$builtin_patterns"
  printf '%s\n' "${PRIVATE_PATTERNS:-}"
} | sed '/^[[:space:]]*$/d' > "$patterns"

if [ -z "${PRIVATE_PATTERNS:-}" ]; then
  echo "::warning::PRIVATE_PATTERNS is not set: checking the built-in patterns only."
fi

hits=0

# Added lines as "file<TAB>line<TAB>text".
added=$(git diff --unified=0 --no-color --no-ext-diff "$base...HEAD" | awk '
  /^\+\+\+ /   { file = substr($0, 7); next }
  /^@@ /       { split($3, a, ","); line = substr(a[1], 2) + 0; next }
  /^\+/        { printf "%s\t%d\t%s\n", file, line, substr($0, 2); line++ }
')

while IFS=$'\t' read -r file line text; do
  [ -n "$file" ] || continue
  if printf '%s\n' "$text" | grep -qiEf "$patterns"; then
    echo "::error file=$file,line=$line::Site-specific value added (pattern match). Use a \${VAR} or a placeholder instead."
    hits=$((hits + 1))
  fi
done <<< "$added"

# Commit messages of the PR.
while read -r sha; do
  [ -n "$sha" ] || continue
  if git log -1 --format=%B "$sha" | grep -qiEf "$patterns"; then
    echo "::error::Commit ${sha:0:7}: its message contains a site-specific value (pattern match)."
    hits=$((hits + 1))
  fi
done < <(git rev-list "$base..HEAD")

if [ "$hits" -gt 0 ]; then
  echo "$hits site-specific value(s) found. The repo is public: see README, 'Per-host settings'."
  exit 1
fi
echo "ok    no site-specific values added"
