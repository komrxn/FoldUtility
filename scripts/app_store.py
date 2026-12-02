#!/usr/bin/env python3
"""Validate publisher settings and App Store builds."""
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
    app = sub.add_parser("check-app")
    app.add_argument("path", type=pathlib.Path)
    app.add_argument("--unsigned", action="store_true")
    app.add_argument("--require-publisher", action="store_true")
    args = parser.parse_args()
    if args.action == "check-env":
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
