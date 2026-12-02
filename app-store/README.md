# Mac App Store submission kit

## Screenshots

Upload the three images from `screenshots/en-US/` for English (U.S.) and `screenshots/ru-RU/` for Russian to the **Mac** screenshot section of the macOS version in App Store Connect. Keep this order:

1. `01-silk.png` — Silk style.
2. `02-shade.png` — Shade style.
3. `03-frost.png` — Frost style.

All six are real app captures of Studio using the built-in sample desktop at a manual preview angle of 59°. They are **2560×1600, landscape 16:10, sRGB PNG, RGB, without alpha or transparency**. They show the scrollable upper Studio view. No personal desktop content is included.

Apple accepts Mac screenshots at 1280×800, 1440×900, 2560×1600 or 2880×1800, with 1–10 images per device size. The supplied 2560×1600 set can be uploaded directly. See [Apple's screenshot specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/), checked December 2, 2026. Recapture the actual app if the interface changes before release.

## Icon

`icons/FoldUtility-1024.png` is the exact 1024×1024 image used by the build. The complete ten-slot macOS icon catalog is already wired into the Xcode target at `BendMac/Resources/Assets.xcassets/AppIcon.appiconset/` (16, 32, 128, 256 and 512 pt at 1x/2x).

The icon reaches App Store Connect **with the uploaded app build**. The standalone PNG is a reference/export, not a screenshot to upload. See [Apple's app icon instructions](https://developer.apple.com/help/app-store-connect/manage-app-information/add-an-app-icon/).

## Listing and review

Copy fields from `metadata/en-US.json` and `metadata/ru-RU.json` into the matching localizations. Categories are suggestions. `whatsNew` is supplied for reuse; the first version may not request it. Text lengths are checked, including Apple's **100 UTF-8 byte** keyword limit. See [Apple's platform version fields](https://developer.apple.com/help/app-store-connect/reference/app-information/platform-version-information).

Paste `review-notes-en.txt` into App Review notes. No sign-in or demo account is needed. The current app collects no data or tracking; use that implementation when completing App Privacy and reassess if the build changes.

## Publisher steps

1. Replace the contact placeholder in both `web/support*.html` pages. Review the privacy text for any website/support services used by the publisher, then host the four pages at public HTTPS URLs. Templates with placeholders are not ready to serve as the submitted Support URL.
2. Fill `release/Publisher.xcconfig` from the example with the real Team ID, registered Bundle ID, rights holder and hosted privacy/support URLs. Keep this local file out of Git.
3. Archive and upload the **FoldUtilityAppStore** scheme using the publisher's App Store signing. Follow the [repository build instructions](https://github.com/komrxn/FoldUtility#app-store-build).
4. In App Store Connect, create/select the macOS app, choose the uploaded build, add the localized metadata and Mac screenshots, and enter the publisher's App Review contact.
5. Complete the age-rating, content-rights, export-compliance, pricing and availability fields for the actual release, then submit for review.

## Validate on macOS

From the repository root:

```sh
python3 scripts/app_store.py check-assets
python3 -m unittest discover -s scripts/tests
```

This checks screenshot dimensions, format and alpha, all ten icon slots, icon export consistency and listing text limits. It does not upload or sign a build.
