"""Static checks for the App Store / TestFlight preparation (APPSTORE.md): a separate,
signed workflow that leaves the unsigned AltStore build alone."""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
read = lambda name: (ROOT / name).read_text(encoding="utf-8")


class AppStoreSetupTests(unittest.TestCase):
    def test_signed_workflow_uses_secrets_only(self):
        workflow, script = read(".github/workflows/ios-appstore.yml"), read("scripts/appstore_build.sh")
        for name in ("ASC_ISSUER_ID", "ASC_KEY_ID", "ASC_PRIVATE_KEY", "APPLE_TEAM_ID"):
            self.assertIn(f"secrets.{name}", workflow)
            self.assertIn(name, script)
        self.assertIn("[appstore]", workflow)
        self.assertIn("GITHUB_RUN_NUMBER + 2000", workflow)
        self.assertIn("app-store-connect", script)
        self.assertIn('rm -rf "$KEY_DIR"', script, "the key file is removed")

    def test_altstore_build_stays_unsigned(self):
        self.assertIn("CODE_SIGNING_ALLOWED: NO", read("project.yml"))
        self.assertIn("CODE_SIGNING_ALLOWED=NO", read("scripts/ci_build.sh"))

    def test_app_store_plist_and_privacy(self):
        self.assertIn("INFOPLIST_KEY_ITSAppUsesNonExemptEncryption: NO", read("project.yml"))
        privacy = read("PRIVACY.md")
        self.assertIn("不收集任何個人資料", privacy)
        self.assertIn("We collect no personal data", privacy)


if __name__ == "__main__":
    unittest.main()
