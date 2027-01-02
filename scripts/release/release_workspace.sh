#!/usr/bin/env bash
# Shared by preflight and the one-click check. Call from the repository root.
release_project_fingerprint() {
  python3 -B - <<'PYSCRIPT'
from pathlib import Path
import hashlib
import os
import subprocess

digest = hashlib.sha256()
names = subprocess.check_output([
    'git', 'ls-files', '-z', '--cached', '--others', '--exclude-standard', '--',
    'project.yml', 'sitekeeper.xcodeproj'
])
for raw in sorted(set(names.split(b'\0')) - {b''}):
    path = Path(os.fsdecode(raw))
    digest.update(raw + b'\0')
    if path.is_symlink():
        digest.update(b'link:' + os.fsencode(os.readlink(path)))
    elif path.is_file():
        digest.update(b'file:' + hashlib.sha256(path.read_bytes()).digest())
    else:
        digest.update(b'missing')
    digest.update(b'\0')
print(digest.hexdigest())
PYSCRIPT
}

release_derived_path() {
  python3 -B - "$ROOT_DIR" "$DERIVED_DATA_PATH" <<'PYSCRIPT'
from pathlib import Path
import os
import re
import sys

root = Path(sys.argv[1]).resolve(strict=True)
requested = Path(sys.argv[2]).expanduser()
parent = requested.parent.resolve(strict=True)
leaf = requested.name
target = parent / leaf
temporary = {Path('/tmp').resolve(strict=True)}
if os.getenv('RUNNER_TEMP'):
    runner = Path(os.environ['RUNNER_TEMP'])
    if runner.is_absolute() and runner.is_dir() and runner.resolve() != Path('/'):
        temporary.add(runner.resolve())
valid = ((parent == root and re.fullmatch(r'\.DerivedData[A-Za-z0-9_.-]+', leaf))
         or (parent in temporary and re.fullmatch(r'sitekeeper-[A-Za-z0-9][A-Za-z0-9_.-]*', leaf)))
if not valid or target.is_symlink() or (target.exists() and not target.is_dir()):
    raise SystemExit(f'Refusing unsafe DerivedData path: {requested}')
print(target)
PYSCRIPT
}

RELEASE_OWNED_DERIVED_DATA=""
release_workspace_finish() {
  local result=$? verified
  if [[ -n "${SITEKEEPER_TEST_STAGE:-}" ]]; then
    sitekeeper_finish_test_project || result=1
  fi
  if [[ -n "$RELEASE_OWNED_DERIVED_DATA" && -d "$RELEASE_OWNED_DERIVED_DATA" ]]; then
    if verified="$(release_derived_path)" && [[ "$verified" == "$RELEASE_OWNED_DERIVED_DATA" ]]; then
      rm -rf -- "$verified" || result=1
    else
      echo "Refusing to clean a changed DerivedData path" >&2
      result=1
    fi
  fi
  return "$result"
}

prepare_derived_data() {
  local verified
  verified="$(release_derived_path)" || return 2
  DERIVED_DATA_PATH="$verified"
  if [[ "$DERIVED_DATA_WAS_EXPLICIT" -eq 0 ]]; then
    # Claim only a directory this invocation created. Never adopt a collision.
    mkdir "$verified" || return 2
    if [[ "${PRE_CLEAN_DERIVED_DATA:-1}" -eq 1 ]]; then
      RELEASE_OWNED_DERIVED_DATA="$verified"
    fi
  else
    if [[ "${PRE_CLEAN_DERIVED_DATA:-1}" -eq 1 ]]; then
      rm -rf -- "$verified"
    fi
    mkdir -p "$verified"
  fi
  trap release_workspace_finish EXIT
}
