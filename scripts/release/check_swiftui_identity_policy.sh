#!/usr/bin/env bash
set -euo pipefail

export PATH="/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/local/sbin:$PATH"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT_DIR"

source "$ROOT_DIR/scripts/lib/policy_search.sh"

MATCHES="$(
  policy_matches -n --color=never --glob '*.swift' \
    --regexp 'ForEach[[:space:]]*\(.*id:[[:space:]]*\\\.offset' \
    --regexp 'ForEach[[:space:]]*\(.*([Ii]ndices|[Ii]ndexes)[^[:alnum:]_].*id:[[:space:]]*\\\.self' \
    --regexp 'ForEach[[:space:]]*\(.*\.enumerated\(\).*id:[[:space:]]*\\\.(0|self)([[:space:]]|\))' \
    --regexp 'ForEach[[:space:]]*\(.*\.\.[<.].*id:[[:space:]]*\\\.self' \
    Sources Widget
)"

if [[ -n "${MATCHES//$'\n'/}" ]]; then
  echo "[swiftui-identity-policy] FAIL: detected positional ForEach identity in production targets:" >&2
  echo "$MATCHES" | sed '/^[[:space:]]*$/d' >&2
  echo >&2
  echo "Use stable identity keys (model id / semantic key / explicit Identifiable wrapper) instead of offset." >&2
  exit 1
fi

echo "[swiftui-identity-policy] PASS: no positional ForEach identities usage in Sources/Widget."
