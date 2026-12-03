# SnapTune — Photo Editor & LUT

A SwiftUI photo editor for iOS with one-tap LUT looks, pro adjustments, recipes and batch editing.

<img src=Resources/preview.png width=960/>

[<img src=Resources/app-stoer-black.png width=150/>](https://apps.apple.com/us/app/id1525852224/)

## Features

- **LUT looks** — Basic, Cinematic, Film and Selfie collections; tap again to adjust intensity; favorites.
- **My LUTs** — import your own `.cube` 3D LUTs (from the LUT strip, or open them from Files / AirDrop / Mail);
  rename, delete and favorite them.
- **Copy / paste edits** — copy a photo's look and paste it onto another, or use it in Batch Edit.
- **Adjustments** — Brightness, Contrast, Saturation, White Balance, Tone, HSL, Fade, Highlights, Shadows,
  Sharpen, Vignette, Blur, Clarity.
- **Crop & straighten** — via the vendored [QCropper](Packages/QCropper).
- **Recipes** — save, rename, duplicate and re-apply a look.
- **Batch edit** — apply the current look to many photos at once.
- **Recent edits** — continue where you left off (adjustments and crop are restored).
- **Export** — JPEG / HEIC / PNG, size presets, keeps the original photo's metadata and Display P3 color.

See [CHANGELOG](CHANGELOG) for release notes.

## Requirements

- Xcode 26 or later (the app targets iOS 26 and uses Liquid Glass APIs).
- No CocoaPods: dependencies are Swift packages
  ([PixelEnginePackage](https://github.com/j1mmyto9/PixelEnginePackage) and the local `Packages/QCropper`).

## Getting started

```bash
open colorful-room.xcodeproj
```

Run the `colorful-room` scheme. Unit tests:

```bash
xcodebuild test -project colorful-room.xcodeproj -scheme colorful-room \
  -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:colorful-roomTests
```

## Architecture

| Area | Where |
| --- | --- |
| Editor state, undo/redo, background preview rendering | `colorful-room/photoEditor/Controller/PhotoEditorController.swift` (`PECtl`) |
| Codable edit model shared by recipes, recent edits and batch | `colorful-room/Utility/EditSnapshot.swift` |
| LUT catalog, cube cache, thumbnail rendering | `colorful-room/Utility/LUTCache.swift` |
| `.cube` parser, imported LUTs ("My LUTs") | `colorful-room/Utility/CubeLUT.swift`, `colorful-room/Utility/CustomLUTLibrary.swift` |
| Copy / paste edits | `colorful-room/Utility/EditClipboard.swift` |
| Off-main-thread decode / crop / render / encode (with metadata) | `colorful-room/Utility/ImagePipeline.swift` |
| Export options and saving | `colorful-room/photoEditor/Controller/ExportController.swift` |

Image processing is built on Core Image through [PixelEngine](https://github.com/muukii/Pixel)
(forked as PixelEnginePackage). HSL technique:
[selective HSL adjustment in Core Image](https://dzone.com/articles/creating-a-selective-hsl-adjustment-filter-in-core).

## Releasing

Fastlane lanes live in `fastlane/`. Copy `fastlane/.env.sample` to `fastlane/.env`, set your App Store Connect
API issuer ID, and keep the `.p8` key outside the repository (default path:
`~/.appstoreconnect/private_keys/AuthKey_<KEY_ID>.p8`).
