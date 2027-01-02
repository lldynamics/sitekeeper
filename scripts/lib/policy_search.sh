#!/usr/bin/env bash
# Shared search subset for release guards. All regexes use portable POSIX ERE.
# SITEKEEPER_SEARCH_BACKEND=grep also exercises the stock macOS fallback in CI.
policy_search() {
  local backend="${SITEKEEPER_SEARCH_BACKEND:-auto}"
  local manifest="${SCRIPT_INPUT_FILE_LIST_0:-}"
  if [[ -z "$manifest" && "$backend" != grep ]] && command -v rg >/dev/null 2>&1; then
    local rg_status
    # Inspect the declared source trees, independently of local Git exclusions.
    # The Xcode script sandbox does not grant access to repository metadata.
    if rg --no-config --no-ignore "$@"; then return 0; else rg_status=$?; fi
    if [[ "$rg_status" -gt 1 ]]; then echo '[policy-search] rg failed'; fi
    return "$rg_status"
  fi

  local glob='' explicit_pattern=0 arg path status listing matcher=-E entry found
  local -a options=(-H) patterns=() roots=() files=()
  while [[ $# -gt 0 ]]; do
    arg="$1"
    shift
    case "$arg" in
      -n|-q) options+=("$arg") ;;
      --color=never) ;;
      --fixed-strings) matcher=-F ;;
      --glob) glob="$1"; shift ;;
      --regexp) patterns+=(-e "$1"); explicit_pattern=1; shift ;;
      -*) echo "[policy-search] unsupported option: $arg"; return 2 ;;
      *)
        if [[ "$explicit_pattern" == 0 ]]; then
          patterns+=(-e "$arg")
          explicit_pattern=1
        else
          roots+=("$arg")
        fi ;;
    esac
  done
  for path in "${roots[@]}"; do
    if [[ -f "$path" ]]; then
      files+=("$path")
    elif [[ -d "$path" && -n "$manifest" ]]; then
      # Xcode grants access to the declared files, not to vacated directories
      # left by moves. Preflight verifies the list and scans the live tree too.
      if [[ -z "${SRCROOT:-}" || ! -r "$manifest" ]]; then
        echo '[policy-search] missing Xcode input list or source root'
        return 2
      fi
      found=0
      while IFS= read -r entry || [[ -n "$entry" ]]; do
        [[ "$entry" == "$SRCROOT/$path/"* ]] || continue
        [[ -z "$glob" || "${entry##*/}" == $glob ]] || continue
        if [[ ! -f "$entry" ]]; then
          echo "[policy-search] missing declared input: $entry"
          return 2
        fi
        files+=("${entry#"$SRCROOT/"}")
        found=1
      done < "$manifest"
      if [[ "$found" == 0 ]]; then
        echo "[policy-search] no declared inputs for $path"
        return 2
      fi
    elif [[ -d "$path" ]]; then
      listing="$(mktemp "${TMPDIR:-/tmp}/sitekeeper-search.XXXXXX")" || { echo '[policy-search] cannot create file list'; return 2; }
      if ! find "$path" -type f -name "${glob:-*}" -print0 > "$listing"; then
        rm -f "$listing"
        echo "[policy-search] cannot enumerate: $path"
        return 2
      fi
      while IFS= read -r -d '' arg; do
        files+=("$arg")
      done < "$listing"
      rm -f "$listing"
    else
      echo "[policy-search] missing path: $path"
      return 2
    fi
  done
  if [[ ${#files[@]} -eq 0 || ${#patterns[@]} -eq 0 ]]; then
    echo '[policy-search] no files or pattern available'
    return 2
  fi
  if LC_ALL=C grep "$matcher" "${options[@]}" "${patterns[@]}" -- "${files[@]}"; then
    return 0
  else
    status=$?
    # Guards collect matches with `|| true`; emit a diagnostic on stdout so a
    # read/regex error is still a failing guard, never an apparent clean scan.
    if [[ "$status" -gt 1 ]]; then echo '[policy-search] grep failed'; fi
    return "$status"
  fi
}

# A clean no-match (1) is distinct from an unreadable input or broken matcher.
policy_matches() {
  local status
  policy_search "$@" && return 0
  status=$?
  if [[ "$status" -eq 1 ]]; then return 0; fi
  echo "[policy-search] failed with status $status" >&2
  return "$status"
}
