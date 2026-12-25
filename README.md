# SnapTune — Photo Editor & LUT

A SwiftUI photo editor for iOS with one-tap LUT looks, pro adjustments, recipes and batch editing.

<img src=Resources/preview.png width=960/>

[<img src=Resources/app-stoer-black.png width=150/>](https://apps.apple.com/us/app/id1525852224/)

## Features

- **LUT looks** — Basic, Cinematic, Film and Selfie collections, an inline intensity slider, favorites and recently
  used LUTs; the optional **Pro Looks** premium pack (StoreKit 2).
- **My LUTs** — import your own `.cube` 3D LUTs (from the LUT strip, or open them from Files / AirDrop / Mail);
  rename, delete and favorite them.
- **Copy / paste edits** — copy a photo's look and paste it onto another, or use it in Batch Edit.
- **Adjustments** — Brightness, Contrast, Saturation, White Balance, Tone, HSL, Curves, Fade, Highlights, Shadows,
  Sharpen, Vignette, Blur, Clarity, Film Grain, Light Leaks — plus one-tap **Auto Enhance**.
- **Compare** — press-and-hold, or a draggable before/after split; optional live histogram.
- **Apply To** — limit a look to the subject or the background (on-device Vision subject masking).
- **Crop & straighten** — via the vendored [QCropper](Packages/QCropper).
- **Recipes** — save, rename, duplicate and re-apply a look; share them as `.snaptunerecipe` files and import
  recipes from friends.
- **Export as LUT** — turn a recipe or the current look into a `.cube` file for other editors.
- **Photos extension** — apply looks and adjustments from inside the Photos app, non-destructively.
- **Batch edit** — apply the current look to many photos at once.
- **Recent edits** — continue where you left off (adjustments and crop are restored).
- **Export** — JPEG / HEIC / PNG, size presets, borders and watermark; keeps the original photo's metadata and
  Display P3 color.
- **Video & Live Photos** — apply a look to videos in the app, or to videos and Live Photos from the Photos extension.
- **Camera** — shoot with a live LUT preview.
- **Shortcuts** — Apply Recipe, Apply Look and Edit in SnapTune App Intents.

See [CHANGELOG](CHANGELOG) for release notes.

## Requirements

- Xcode 26 or later (the app targets iOS 26 and uses Liquid Glass APIs).
- No CocoaPods: dependencies are local Swift packages (`Packages/PixelEnginePackage` and `Packages/QCropper`).

## Getting started

```bash
open colorful-room.xcodeproj
```

Run the `colorful-room` scheme (it also builds and embeds the `SnapTunePhotoExtension` target). Unit tests:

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
| Recipe files (`.snaptunerecipe`) and look → `.cube` export | `colorful-room/Utility/RecipeFile.swift`, `colorful-room/Utility/LookLUTExporter.swift` |
| Curves and Apply To (subject / background) | `FilterToneCurve` / `FilterMask` in `Packages/PixelEnginePackage`, `colorful-room/Utility/SubjectMasker.swift`, `colorful-room/photoEditor/Components/Controls/` |
| Photos editing extension | `SnapTunePhotoExtension/` (shares `EditSnapshot`, `LUTCache`, `ImagePipeline`, `PhotoAdjustment`, … by target membership) |
| Off-main-thread decode / crop / render / encode (with metadata) | `colorful-room/Utility/ImagePipeline.swift` |
| Export options and saving, borders / watermark | `colorful-room/photoEditor/Controller/ExportController.swift`, `colorful-room/Utility/ExportDecorator.swift` |
| Auto Enhance, recently used LUTs | `colorful-room/Utility/AutoEnhancer.swift`, `colorful-room/Utility/RecentLUTsManager.swift` |
| Grain and light leaks | `FilterGrain` / `FilterLightLeak` in `Packages/PixelEnginePackage`, `colorful-room/photoEditor/Components/Controls/FilmControls.swift` |
| App Intents (Shortcuts / Siri) | `colorful-room/Intents/` |
| Premium packs (StoreKit 2) | `colorful-room/Store/`, `colorful-room/Utility/PremiumLooks.swift`, `colorful-room/SnapTune.storekit` |
| Video looks | `colorful-room/Video/` (`VideoLookRenderer` is shared with the Photos extension) |
| Camera with live look | `colorful-room/Camera/` |

Image processing is built on Core Image through [PixelEngine](https://github.com/muukii/Pixel)
(vendored in `Packages/PixelEnginePackage`). HSL technique:
[selective HSL adjustment in Core Image](https://dzone.com/articles/creating-a-selective-hsl-adjustment-filter-in-core).

## Releasing

Fastlane lanes live in `fastlane/`. Copy `fastlane/.env.sample` to `fastlane/.env`, set your App Store Connect
API issuer ID, and keep the `.p8` key outside the repository (default path:
`~/.appstoreconnect/private_keys/AuthKey_<KEY_ID>.p8`).
