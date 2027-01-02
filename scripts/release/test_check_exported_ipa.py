from datetime import datetime, timedelta
import unittest
from unittest.mock import patch

from check_exported_ipa import validate_distribution, verify_apple_signature


class DistributionTests(unittest.TestCase):
    def setUp(self):
        self.signing = "Authority=Apple Distribution: Example\nTeamIdentifier=TEAM"
        self.signed = {
            "application-identifier": "TEAM.app",
            "com.apple.developer.team-identifier": "TEAM",
            "com.apple.security.application-groups": ["group.app"],
        }
        self.profile = {
            "TeamIdentifier": ["TEAM"], "ExpirationDate": datetime.now() + timedelta(days=5),
            "DeveloperCertificates": [b"public fixture"],
            "Entitlements": dict(self.signed, **{"get-task-allow": False}),
        }

    def check(self):
        validate_distribution("app", "TEAM", self.signing, self.profile, b"public fixture", self.signed,
                              {"com.apple.security.application-groups": ["group.app"]})

    def test_distribution_with_no_debug_entitlement(self):
        self.check()

    @patch("check_exported_ipa.subprocess.run")
    def test_codesign_receives_a_literal_apple_requirement(self, run):
        verify_apple_signature("Payload/Example.app")
        run.assert_called_once_with(
            ["codesign", "--verify", "--deep", "--strict", "-R", "=anchor apple generic", "Payload/Example.app"],
            check=True,
        )

    def test_rejects_developer_signature(self):
        self.signing = self.signing.replace("Apple Distribution", "Apple Development")
        self.assertRaises(ValueError, self.check)

    def test_rejects_device_profile(self):
        self.profile["ProvisionedDevices"] = ["device"]
        self.assertRaises(ValueError, self.check)

    def test_rejects_wrong_leaf(self):
        self.profile["DeveloperCertificates"] = [b"another fixture"]
        self.assertRaises(ValueError, self.check)

    def test_rejects_debugging_or_wrong_identity(self):
        for data in (self.signed, self.profile["Entitlements"]):
            for key, new_value in (("get-task-allow", True), ("application-identifier", "TEAM.other")):
                with self.subTest(key=key):
                    original = dict(data)
                    data[key] = new_value
                    self.assertRaises(ValueError, self.check)
                    data.clear()
                    data.update(original)

    def test_rejects_wrong_group(self):
        self.signed["com.apple.security.application-groups"] = ["group.other"]
        self.assertRaises(ValueError, self.check)
