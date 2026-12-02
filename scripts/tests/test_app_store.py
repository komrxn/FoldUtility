import importlib.util
import pathlib
import unittest

SPEC = importlib.util.spec_from_file_location("app_store", pathlib.Path(__file__).parents[1] / "app_store.py")
STORE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(STORE)


class AppStoreTests(unittest.TestCase):
    def test_mac_screenshot_accepts_supported_landscape_size(self):
        info = {"pixelWidth": "2560", "pixelHeight": "1600", "hasAlpha": "no", "space": "RGB", "format": "png"}
        self.assertEqual(STORE.screenshot_errors(info), [])

    def test_other_platform_sizes_and_alpha_are_rejected(self):
        for width, height, alpha in [(1920, 1080, "no"), (1600, 2560, "no"), (2560, 1600, "yes")]:
            info = {"pixelWidth": str(width), "pixelHeight": str(height), "hasAlpha": alpha, "space": "RGB", "format": "png"}
            with self.subTest(width=width, height=height, alpha=alpha):
                self.assertTrue(STORE.screenshot_errors(info))

    def test_keyword_limit_counts_utf8_bytes(self):
        self.assertEqual(STORE.metadata_errors({"keywords": "я" * 50}), [])
        self.assertTrue(STORE.metadata_errors({"keywords": "я" * 51}))

    def settings(self):
        return {
            "CONFIGURATION": "AppStore", "ENABLE_APP_SANDBOX": "YES",
            "CODE_SIGN_ENTITLEMENTS": "BendMac/AppStore.entitlements",
            "PRODUCT_BUNDLE_IDENTIFIER": "com.publisher.foldutility",
            "DEVELOPMENT_TEAM": "ABCD123456", "MARKETING_VERSION": "1.0.0",
            "CURRENT_PROJECT_VERSION": "1", "FOLD_PRIVACY_POLICY_URL": "https://publisher.com/privacy.html",
            "FOLD_SUPPORT_URL": "https://publisher.com/support.html",
            "FOLD_PUBLISHER_COPYRIGHT": "Copyright 2026 Publisher",
        }

    def test_signed_archive_rejects_unconfigured_owner_and_links(self):
        self.assertEqual(STORE.configuration_errors(self.settings()), [])
        for key, value in [
            ("PRODUCT_BUNDLE_IDENTIFIER", "local.foldutility.appstore"),
            ("DEVELOPMENT_TEAM", "REPLACE"),
            ("FOLD_PRIVACY_POLICY_URL", "https://example.com/privacy.html"),
            ("FOLD_PRIVACY_POLICY_URL", "https://privacy.example.com/privacy.html"),
            ("FOLD_SUPPORT_URL", "file:///tmp/support.html"),
            ("FOLD_SUPPORT_URL", "https://user:secret@publisher.com/support.html"),
            ("FOLD_PUBLISHER_COPYRIGHT", ""),
            ("ENABLE_APP_SANDBOX", "NO"),
            ("CONFIGURATION", "Release"),
        ]:
            settings = self.settings()
            settings[key] = value
            with self.subTest(key=key):
                self.assertTrue(STORE.configuration_errors(settings))


if __name__ == "__main__":
    unittest.main()
