#!/usr/bin/env python3
"""Reject a mis-signed App Store export before evidence or upload is allowed."""

from datetime import datetime, timezone
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import tempfile


def validate_distribution(bundle_id, team, signing, profile, leaf, signed, required):
    def require(condition, message):
        if not condition:
            raise ValueError(f"{bundle_id}: {message}")

    lines = signing.splitlines()
    authority = next((line for line in lines if line.startswith("Authority=")), "")
    require(authority.startswith(("Authority=Apple Distribution:", "Authority=iPhone Distribution:")),
            "expected an Apple distribution identity")
    require(f"TeamIdentifier={team}" in lines and team in profile["TeamIdentifier"], "wrong team")
    require(leaf in profile["DeveloperCertificates"], "signing certificate is not in the profile")
    require(profile["ExpirationDate"].replace(tzinfo=timezone.utc) > datetime.now(timezone.utc),
            "expired profile")
    require(not profile.get("ProvisionsAllDevices") and "ProvisionedDevices" not in profile,
            "enterprise or device-limited profile")
    grants = profile["Entitlements"]
    require(grants.get("get-task-allow") is False and signed.get("get-task-allow", False) is False,
            "debugging allowed or profile missing get-task-allow=false")
    for values in (grants, signed):
        require(values.get("application-identifier") == f"{team}.{bundle_id}", "wrong application identifier")
        require(values.get("com.apple.developer.team-identifier") == team, "wrong entitlement team")
    for key, value in required.items():
        actual = signed.get(key)
        if isinstance(value, list):
            require(isinstance(actual, list) and sorted(actual) == sorted(value), f"unexpected {key}")
        else:
            require(actual == value, f"unexpected {key}")


def verify_apple_signature(bundle):
    # Without the leading "=" codesign treats the requirement as a file path.
    subprocess.run(["codesign", "--verify", "--deep", "--strict", "-R", "=anchor apple generic", str(bundle)],
                   check=True)


def verify_bundle(bundle, version, build, team, bundle_id, entitlements):
    info = plistlib.loads((bundle / "Info.plist").read_bytes())
    if (info["CFBundleIdentifier"], info["CFBundleShortVersionString"], info["CFBundleVersion"]) != (
            bundle_id, version, build):
        raise ValueError(f"Unexpected identifier or version in {bundle.name}")
    if not (bundle / "PrivacyInfo.xcprivacy").is_file():
        raise ValueError(f"Missing privacy manifest in {bundle.name}")
    verify_apple_signature(bundle)
    profile = plistlib.loads(subprocess.check_output([
        "security", "cms", "-D", "-i", str(bundle / "embedded.mobileprovision")
    ]))
    signed = plistlib.loads(subprocess.check_output([
        "codesign", "-d", "--entitlements", "-", "--xml", str(bundle)
    ]))
    with tempfile.TemporaryDirectory(prefix="sitekeeper-cert-") as temp:
        signing = subprocess.check_output([
            "codesign", "-dv", "--verbose=4", "--extract-certificates=" + temp + "/cert", str(bundle)
        ], stderr=subprocess.STDOUT, text=True)
        leaf = (Path(temp) / "cert0").read_bytes()
    validate_distribution(bundle_id, team, signing, profile, leaf, signed, plistlib.loads(entitlements.read_bytes()))


def main(payload, version, build, team):
    spec = Path("project.yml").read_text(encoding="utf-8")
    apps = list(payload.glob("*.app"))
    if len(apps) != 1:
        raise ValueError("Expected a single exported app")
    extensions = list((apps[0] / "PlugIns").glob("*.appex"))
    if len(extensions) != 1:
        raise ValueError("Expected the exported widget extension")
    for target, bundle in (("sitekeeper-iOS", apps[0]), ("sitekeeperWidgetExtension", extensions[0])):
        section = re.search(rf"^  {target}:\n((?:    .*\n)+)", spec, re.M)
        if not section or bundle.is_symlink() or not bundle.is_dir():
            raise ValueError(f"Invalid bundle or missing target {target}")
        [bundle_id] = re.findall(r"^ +PRODUCT_BUNDLE_IDENTIFIER: +(\S+)$", section[1], re.M)
        [entitlements] = re.findall(r"^ +CODE_SIGN_ENTITLEMENTS: +(\S+)$", section[1], re.M)
        verify_bundle(bundle, version, build, team, bundle_id, Path(entitlements))


if __name__ == "__main__":
    try:
        main(Path(sys.argv[1]), *sys.argv[2:])
    except (KeyError, OSError, ValueError, subprocess.CalledProcessError) as exc:
        raise SystemExit(f"[exported-ipa] FAIL: {exc}")
    print("[exported-ipa] PASS: app and widget verified.")
