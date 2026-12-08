# Native icon package reference

The native Pixli icon uses the same documented packaging approach as Apple's
Landmarks sample, with an `icon.json` document and image layers under `Assets/`.
The accompanying reference JSON is the actual document from the downloaded Apple
sample, retained as engineering reference only. Its Landmarks artwork is not
included in Pixli and the reference document is not part of the application target.

Source: [Apple's Landmarks sample](https://developer.apple.com/documentation/swiftui/landmarks-building-an-app-with-liquid-glass)

Archive: [LandmarksBuildingAnAppWithLiquidGlass.zip](https://docs-assets.developer.apple.com/published/7cb327e44540/LandmarksBuildingAnAppWithLiquidGlass.zip)

Archive path: `Landmarks/Landmarks/Resources/Landmarks App Icon.icon/icon.json`

Apple's project uses the icon document's basename for
`ASSETCATALOG_COMPILER_APPICON_NAME` and sets
`ASSETCATALOG_COMPILER_INCLUDE_ALL_APPICON_ASSETS` to `NO`.

XcodeGen needs `options.fileTypes.icon.file: true` to retain the icon package as
one file instead of copying its JSON and layers individually. See the
[XcodeGen issue documenting this behavior](https://github.com/yonaskolb/XcodeGen/issues/1556).

Pixli's icon is compiled by Xcode in the native build. Visual appearance in light,
dark, clear and tinted Home Screen configurations still requires physical-device
inspection; successful compilation alone does not verify its appearance.
