# FoldUtility

Native macOS desktop fold effect for compatible Apple silicon MacBooks, built with SwiftUI, Metal and ScreenCaptureKit.

Requires macOS 14 or later and Xcode with the Metal compiler. The automatic desktop effect also needs a readable lid-angle sensor and Screen Recording permission. Manual Preview works without either. Screen frames are processed locally in memory.

## Build and test

```sh
./scripts/build.sh
./scripts/test.sh
python3 -m unittest discover -s scripts/tests
```

The local app is built at `build/Build/Products/Release/FoldUtility.app`.

## App Store build

1. Copy `release/Publisher.example.xcconfig` to `release/Publisher.xcconfig`.
2. Fill in your Team ID, registered Bundle ID, copyright holder and live privacy/support URLs.
3. Open `BendMac.xcodeproj`, select **FoldUtilityAppStore**, then archive with Xcode or run `./scripts/archive-app-store.sh`.

For a compilation check without signing, run `./scripts/archive-app-store.sh --unsigned`. The publisher configuration and signing are required for submission.

The App Store configuration enables App Sandbox and USB access for the read-only lid sensor. The sensor uses public IOKit APIs with an Apple-specific report format; hardware availability and App Review acceptance are not guaranteed.

## Mac App Store assets

The [submission kit](app-store/README.md) includes the 1024 px icon, six Mac screenshots at 2560×1600, English/Russian listing text, review notes and support/privacy page templates. Validate the assets on macOS with:

```sh
python3 scripts/app_store.py check-assets
```

## Third-party components

Includes components adapted from the MIT-licensed [BendMac](https://github.com/IuCC123/BendMac) project. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) and [the upstream license](licenses/BendMac-MIT.txt).
