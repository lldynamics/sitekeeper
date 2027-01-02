#!/usr/bin/env bash
set -euo pipefail

# Keep validation under the host's shared simulator lock. This entry point
# never creates, erases, boots, or shuts down a simulator itself.
coordinator="${SITEKEEPER_SIMULATOR_COORDINATOR:-${HOME}/.codex/bin/simulator-session.py}"
if [[ ! -f "$coordinator" ]]; then
  printf '%s\n' 'Set SITEKEEPER_SIMULATOR_COORDINATOR to the shared simulator coordinator on this host.' >&2
  exit 1
fi
pool=primary
if [[ "${1:-}" == --managed ]]; then
  [[ $# -ge 4 && "$3" == -- ]] || { echo "Expected --managed device-alias -- command" >&2; exit 2; }
  case "$2" in
    iphone) pool=ordinary-iphone; target="${CODEX_SIM_IPHONE_UDID:-}" ;;
    ipad) pool=ordinary-ipad; target="${CODEX_SIM_IPAD_UDID:-}" ;;
    ipad-mini|ipad-a16|ipad-pro-11) pool="$2"; target="${CODEX_SIM_IPAD_UDID:-}" ;;
    iphone-18-pro-max) pool="$2"; target="${CODEX_SIM_IPHONE_UDID:-}" ;;
    duo) pool=duo; target="${CODEX_SIM_IPHONE_UDID:-}" ;;
    *) exit 2 ;;
  esac
  if [[ -z "${CODEX_SIM_SESSION_FD:-}${CODEX_SIM_MANAGED_UDID:-}${CODEX_SIM_IPHONE_UDID:-}${CODEX_SIM_IPAD_UDID:-}" ]]; then
    exec /usr/bin/python3 "$coordinator" "$@"
  fi
  [[ "${CODEX_SIM_POOL:-}" == "$pool" ]] || exit 2
  [[ -n "$target" && "${CODEX_SIM_MANAGED_UDID:-}" == "$target" ]] || exit 2
  /usr/bin/python3 "$coordinator" --check-held "$pool"
  shift 3
  exec "$@"
fi
if [[ "${1:-}" == --duo ]]; then
  # Only explicit Duo runs may request the coordinator's serial window.
  pool=duo
  shift
fi
[[ $# -gt 0 ]] || { echo "Provide a foreground command." >&2; exit 2; }
[[ "${CODEX_SIM_POOL:-$pool}" == "$pool" ]] || { echo "Shared simulator pool mismatch." >&2; exit 2; }
if [[ -n "${CODEX_SIM_SESSION_FD:-}${CODEX_SIM_IPHONE_UDID:-}${CODEX_SIM_IPAD_UDID:-}" ]]; then
  /usr/bin/python3 "$coordinator" --check-held "$pool"
  exec "$@"
fi
export CODEX_SIM_POOL="$pool"
exec /usr/bin/python3 "$coordinator" -- "$@"
