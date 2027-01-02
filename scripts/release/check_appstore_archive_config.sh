#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT_DIR"

TEAM_ID="$(sed -n 's/^[[:space:]]*DEVELOPMENT_TEAM: "\([^"]*\)"/\1/p' project.yml | head -n 1)"
if [[ -z "$TEAM_ID" ]]; then
  echo "[appstore-archive-config] ERROR: DEVELOPMENT_TEAM is missing from project.yml." >&2
  exit 1
fi

python3 - \
  "$TEAM_ID" \
  "${EXPORT_OPTIONS_PLIST:-Config/ExportOptions-AppStore.plist}" \
  "${TESTFLIGHT_EXPORT_OPTIONS_PLIST:-Config/ExportOptions-TestFlight.plist}" <<'PY'
import plistlib
import re
import sys
from pathlib import Path

source = Path("project.yml").read_text(encoding="utf-8")
for setting in ("MARKETING_VERSION", "CURRENT_PROJECT_VERSION", "DEVELOPMENT_TEAM"):
    values = re.findall(r'^\s*' + setting + r':\s*"([^"]+)"', source, re.M)
    if not values or len(set(values)) != 1:
        raise SystemExit(f"Missing or inconsistent {setting} in project.yml")
    if setting == "MARKETING_VERSION":
        metadata = Path("AppStoreMetadata") / values[0]

from urllib.parse import urlsplit
import os

fields = {
    'en-US': ['Name', 'Subtitle', 'Keywords', 'Promotional Text', 'Description', "What's New", 'App Review Notes', 'URLs'],
    'zh-Hans': ['名称', '副标题', '关键词', '推广文本', '描述', '此版本的新功能', '审核备注', 'URL'],
    'zh-Hant': ['名稱', '副標題', '關鍵字', '推廣文字', '描述', '此版本的新功能', '審核備註', 'URL'],
}
page_mismatch = False
for locale, headings in fields.items():
    path = metadata / f"{locale}.md"
    sections = re.split(r"^##[ \t]+(.+?)[ \t]*$", path.read_text(encoding="utf-8"), flags=re.M)
    for index, (heading, limit) in enumerate(zip(headings, [30, 30, 100, 170, 4000, 4000, 4000, None])):
        texts = [body.strip() for title, body in zip(sections[1::2], sections[2::2]) if title == heading]
        if len(texts) != 1 or not texts[0]:
            raise SystemExit(f"{path}: expected one nonempty {heading} section")
        value = texts[0]
        # App Store Connect specifies the keyword field in bytes, not characters.
        count = len(value.encode("utf-8")) if index == 2 else len(value)
        if limit and (count > limit or (index == 0 and count < 2)):
            raise SystemExit(f"{path}: invalid {heading} length ({count}, maximum {limit})")
    urls = re.findall(r"^-\s+[^:：\n]+[:：]\s*(\S+)\s*$", value, flags=re.M)
    if len(urls) != 2 or len(set(urls)) != 2:
        raise SystemExit(f"{path}: expected distinct support and privacy URLs")
    for url in urls:
        parsed = urlsplit(url)
        if parsed.scheme != "https" or not parsed.hostname or parsed.username is not None or parsed.password is not None:
            raise SystemExit(f"{path}: invalid public URL")
        if os.getenv("SITEKEEPER_VERIFY_STORE_PAGES") == "1":
            # Live verification is opt-in. Read only the configured public site.
            import subprocess
            if parsed.netloc != "apps.chengjinfang.com" or not parsed.path.startswith("/sitekeeper/"):
                raise SystemExit(f"{path}: unexpected site for live verification")
            html = subprocess.check_output(["curl", "--proto", "=https", "-fsS", "--max-time", "15",
                                            "--max-filesize", "2000000", url], text=True)
            language = re.search(r"""<html\b[^>]*\blang=["']([^"']+)["']""", html, re.I)
            expected = 'en' if locale == 'en-US' else locale
            if not language or language[1].lower().split('-')[:len(expected.split('-'))] != expected.lower().split('-'):
                print(f"{path}: expected {expected} at {url}, got {language[1] if language else 'unknown'}", file=sys.stderr)
                page_mismatch = True
if page_mismatch:
    raise SystemExit("Review the live localization before submission.")

team_id = sys.argv[1]
for path, destination in ((Path(sys.argv[2]), "export"), (Path(sys.argv[3]), "upload")):
    try:
        with path.open("rb") as handle:
            values = plistlib.load(handle)
    except (OSError, plistlib.InvalidFileException) as error:
        raise SystemExit(f"[appstore-archive-config] ERROR: cannot read {path}: {error}")

    expected = {
        "method": "app-store-connect",
        "destination": destination,
        "signingStyle": "automatic",
        "teamID": team_id,
        "manageAppVersionAndBuildNumber": False,
        "stripSwiftSymbols": True,
        "uploadSymbols": True,
    }
    mismatches = [
        f"{key}={values.get(key)!r}, expected {value!r}"
        for key, value in expected.items()
        if values.get(key) != value
    ]
    if mismatches:
        joined = "; ".join(mismatches)
        raise SystemExit(f"[appstore-archive-config] ERROR: {path}: {joined}")
PY

bash -n scripts/release/archive_appstore.sh

echo "[appstore-archive-config] PASS: App Store export and TestFlight upload settings are aligned."
