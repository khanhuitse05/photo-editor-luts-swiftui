# PixelEnginePackage

Core Image editing stack used by SnapTune. Based on [Pixel](https://github.com/muukii/Pixel) by muukii (MIT),
via the [PixelEnginePackage](https://github.com/j1mmyto9/PixelEnginePackage) fork, and vendored here so the app
can extend `EditingStack.Edit.Filters`.

Additions in this copy:

- `FilterToneCurve` — RGB + per-channel tone curves (monotone cubic, applied with `CIColorCurves`).
- `FilterMask` — limits every edit to the subject or the background, using a mask supplied by the app
  through `MaskProvider`.
