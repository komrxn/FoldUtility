#!/usr/bin/env python3
"""Validate Mac App Store assets, publisher settings and builds."""
import argparse
import hashlib
import ipaddress
import json
import os
import pathlib
import plistlib
import re
import subprocess
import sys
import urllib.parse


def image_info(path):
    result = subprocess.run(
        ["/usr/bin/sips", "-g", "pixelWidth", "-g", "pixelHeight", "-g", "hasAlpha", "-g", "space", "-g", "format", str(path)],
        check=True, capture_output=True, text=True,
    )
    return dict(re.findall(r"^\s+(pixelWidth|pixelHeight|hasAlpha|space|format):\s*(.+)$", result.stdout, re.MULTILINE))


def screenshot_errors(info):
    errors = []
    size = (int(info.get("pixelWidth", 0)), int(info.get("pixelHeight", 0)))
    if size not in {(1280, 800), (1440, 900), (2560, 1600), (2880, 1800)}:
        errors.append("Use an accepted Mac landscape screenshot size with a 16:10 ratio.")
    if info.get("hasAlpha") != "no" or info.get("space") != "RGB":
        errors.append("Screenshots must use RGB without an alpha channel.")
    if info.get("format") not in {"png", "jpeg"}:
        errors.append("Screenshots must be PNG or JPEG.")
    return errors


def metadata_errors(metadata):
    errors = []
    for key, limit in {"name": 30, "subtitle": 30, "promotionalText": 170, "description": 4000, "whatsNew": 4000}.items():
        if len(metadata.get(key, "")) > limit:
            errors.append(f"{key} exceeds {limit} characters.")
    if len(metadata.get("keywords", "").encode("utf-8")) > 100:
        errors.append("keywords exceeds 100 UTF-8 bytes.")
    return errors


def validate_assets(root):
    catalog = root / "BendMac/Resources/Assets.xcassets/AppIcon.appiconset"
    slots = json.loads((catalog / "Contents.json").read_text())["images"]
    expected = {(f"{n}x{n}", f"{scale}x") for n in (16, 32, 128, 256, 512) for scale in (1, 2)}
    actual = {(slot["size"], slot["scale"]) for slot in slots if slot.get("idiom") == "mac"}
    if actual != expected or len(slots) != 10:
        raise ValueError("The macOS AppIcon catalog must contain all ten 1x/2x slots.")
    for slot in slots:
        info = image_info(catalog / slot["filename"])
        size = int(slot["size"].split("x")[0]) * int(slot["scale"][0])
        if (int(info["pixelWidth"]), int(info["pixelHeight"])) != (size, size):
            raise ValueError("Icon dimensions do not match the catalog slot: " + slot["filename"])
    exported = root / "app-store/icons/FoldUtility-1024.png"
    if exported.read_bytes() != (catalog / "icon-512@2x.png").read_bytes():
        raise ValueError("The exported 1024 px icon must match the AppIcon used by the build.")
    locales = {}
    for locale in ("en-US", "ru-RU"):
        images = sorted(p for p in (root / "app-store/screenshots" / locale).iterdir() if p.suffix.lower() in {".png", ".jpg", ".jpeg"})
        if not 1 <= len(images) <= 10:
            raise ValueError("Provide one to ten Mac screenshots for " + locale)
        for path in images:
            errors = screenshot_errors(image_info(path))
            if errors:
                raise ValueError(path.name + ": " + "; ".join(errors))
        metadata = json.loads((root / "app-store/metadata" / (locale + ".json")).read_text())
        errors = metadata_errors(metadata)
        if errors:
            raise ValueError(locale + ": " + "; ".join(errors))
        locales[locale] = len(images)
    return {"macIconSlots": len(slots), "iconPixels": [1024, 1024], "screenshots": locales, "status": "passed"}


def public_https(value):
    try:
        url = urllib.parse.urlsplit(value)
        host = (url.hostname or "").lower()
        if url.scheme != "https" or "." not in host or url.username or url.password:
            return False
        if "replace" in host or host in ("example.com", "example.org", "example.net"):
            return False
        if host.endswith((".example", ".invalid", ".test", ".localhost", ".local", ".example.com", ".example.org", ".example.net")):
            return False
        _ = url.port
        try:
            ipaddress.ip_address(host)
            return False
        except ValueError:
            return True
    except ValueError:
        return False

def configuration_errors(settings):
    errors = []
    if settings.get("CONFIGURATION") != "AppStore" or settings.get("ENABLE_APP_SANDBOX") != "YES":
        errors.append("Use the sandboxed AppStore configuration.")
    if pathlib.Path(settings.get("CODE_SIGN_ENTITLEMENTS", "")).name != "AppStore.entitlements":
        errors.append("Use BendMac/AppStore.entitlements.")
    bundle = settings.get("PRODUCT_BUNDLE_IDENTIFIER", "")
    if not re.fullmatch(r"[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+", bundle) or bundle.startswith(("local.", "com.example.")) or "replace" in bundle.lower():
        errors.append("Set your registered PRODUCT_BUNDLE_IDENTIFIER in release/Publisher.xcconfig.")
    if not re.fullmatch(r"[A-Z0-9]{10}", settings.get("DEVELOPMENT_TEAM", "")):
        errors.append("Set your 10-character Apple Developer Team ID.")
    for key in ("FOLD_PRIVACY_POLICY_URL", "FOLD_SUPPORT_URL"):
        if not public_https(settings.get(key, "")):
            errors.append("Set a real public HTTPS URL for " + key + ".")
    copyright_text = settings.get("FOLD_PUBLISHER_COPYRIGHT", "").strip()
    if not copyright_text or "replace" in copyright_text.lower():
        errors.append("Set FOLD_PUBLISHER_COPYRIGHT to the actual rights holder.")
    if not re.fullmatch(r"\d+\.\d+(?:\.\d+)?", settings.get("MARKETING_VERSION", "")):
        errors.append("Set a numeric marketing version.")
    if not re.fullmatch(r"\d+(?:\.\d+){0,2}", settings.get("CURRENT_PROJECT_VERSION", "")):
        errors.append("Set a numeric build number.")
    return errors

def validate_app(app, unsigned=False, require_publisher=False):
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    if require_publisher:
        if not public_https(info.get("FoldPrivacyPolicyURL", "")) or not public_https(info.get("FoldSupportURL", "")):
            raise ValueError("Built app is missing the publisher's real privacy/support URLs.")
        if not info.get("NSHumanReadableCopyright", "").strip():
            raise ValueError("Built app is missing its rights-holder copyright.")
    resources = app / "Contents/Resources"
    manifest = plistlib.loads((resources / "PrivacyInfo.xcprivacy").read_bytes())
    reasons = {item["NSPrivacyAccessedAPIType"]: item["NSPrivacyAccessedAPITypeReasons"] for item in manifest["NSPrivacyAccessedAPITypes"]}
    if "CA92.1" not in reasons.get("NSPrivacyAccessedAPICategoryUserDefaults", []) or "35F9.1" not in reasons.get("NSPrivacyAccessedAPICategorySystemBootTime", []):
        raise ValueError("Required-reason API declarations are missing.")
    if manifest.get("NSPrivacyTracking") is not False or manifest.get("NSPrivacyCollectedDataTypes") != []:
        raise ValueError("Privacy declarations no longer match the reviewed no-collection design.")
    license_text = (resources / "ThirdPartyNotices.txt").read_text()
    if "Copyright (c) 2026 BendMac contributors" not in license_text or 'THE SOFTWARE IS PROVIDED "AS IS"' not in license_text:
        raise ValueError("Full upstream MIT notice is missing.")
    if not re.fullmatch(r"\d+\.\d+(?:\.\d+)?", info.get("CFBundleShortVersionString", "")) or not info.get("NSScreenCaptureUsageDescription"):
        raise ValueError("Invalid release version or missing Screen Recording purpose.")
    binary = app / "Contents/MacOS" / info["CFBundleExecutable"]
    architecture = subprocess.check_output(["lipo", "-archs", str(binary)], text=True).strip()
    if architecture != "arm64":
        raise ValueError("Expected the documented Apple silicon build, got " + architecture)
    if not unsigned:
        subprocess.run(["codesign", "--verify", "--strict", str(app)], check=True)
        result = subprocess.run(["codesign", "-d", "--entitlements", ":-", str(app)], capture_output=True, check=True)
        entitlements = plistlib.loads(result.stdout)
        if entitlements.get("com.apple.security.app-sandbox") is not True or entitlements.get("com.apple.security.device.usb") is not True:
            raise ValueError("Signed app lacks Sandbox or the sensor's USB entitlement.")
    return {"bundleID": info["CFBundleIdentifier"], "version": info["CFBundleShortVersionString"], "architecture": architecture, "binarySHA256": hashlib.sha256(binary.read_bytes()).hexdigest(), "signatureChecked": not unsigned}

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="action", required=True)
    sub.add_parser("check-env")
    assets = sub.add_parser("check-assets")
    assets.add_argument("--root", type=pathlib.Path, default=pathlib.Path(__file__).resolve().parents[1])
    app = sub.add_parser("check-app")
    app.add_argument("path", type=pathlib.Path)
    app.add_argument("--unsigned", action="store_true")
    app.add_argument("--require-publisher", action="store_true")
    args = parser.parse_args()
    if args.action == "check-assets":
        print(json.dumps(validate_assets(args.root), indent=2))
    elif args.action == "check-env":
        errors = configuration_errors(os.environ)
        if errors:
            raise ValueError("\n".join(errors))
    else:
        print(json.dumps(validate_app(args.path, args.unsigned, args.require_publisher), indent=2))


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, KeyError, subprocess.CalledProcessError) as error:
        print("App Store validation failed: " + str(error), file=sys.stderr)
        sys.exit(1)
