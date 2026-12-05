# RenewMyOldPhoto

A SwiftUI app for **macOS and iOS/iPadOS** that restores old photos using Apple's
on-device frameworks, with optional AI enhancement through Core ML. One Xcode
target builds for iPhone, iPad and Mac.

## Features

| Step | What it fixes | Apple technology |
|---|---|---|
| Dust & scratches | Specks, dust, fine scratches | Core Image median filter, blended to keep detail |
| Grain & noise | Film grain, scanner noise | `CINoiseReduction` |
| Apple Auto Enhance | Exposure, tone curve, saturation | `CIImage.autoAdjustmentFilters` |
| Fade recovery | Washed-out prints, lost blacks | `CIHighlightShadowAdjust` + tone curve |
| Remove color cast | Yellowed, red or blue-tinted prints | Grey-world white balance (`CIAreaAverage` + `CIColorMatrix`) |
| Vibrance, brightness, contrast | Dull colors | `CIVibrance`, `CIColorControls` |
| Black & white or sepia | Consistent monochrome look | `CIColorControls`, `CISepiaTone` |
| Sharpen | Soft detail | `CIUnsharpMask` |
| Upscale 2× or 4× | Small scans | `CILanczosScaleTransform`, or the AI model |
| **AI enhancement** (optional) | Super-resolution and restoration | Core ML + Vision on the Neural Engine, tiled for full-resolution detail |

Other features: a before/after slider, presets (Gentle, Standard, Heavy Damage,
Faded Color, Black & White), open from Photos, Files or drag and drop, save to
Photos, and JPEG export. Everything runs on the device; no photos are uploaded.

## Requirements

- A Mac (such as a Mac mini) with **Xcode 16 or later**
- Deployment targets: iOS / iPadOS 17.0+, macOS 14.0+

## Build and run

1. Open `RenewMyOldPhoto.xcodeproj` in Xcode.
2. Select the **RenewMyOldPhoto** target, open **Signing & Capabilities** and choose your **Team**.
   Change the bundle identifier (`com.example.RenewMyOldPhoto`) to one you own.
3. Pick a run destination:
   - **My Mac** to run the macOS app.
   - Your **iPhone** (connected by cable or on the same Wi-Fi with *Connect via network*).
     The first time, enable *Developer Mode* on the iPhone (Settings › Privacy & Security).
4. Press **⌘R**.

## Adding an AI model (optional)

The app works without any model. To add AI super-resolution or restoration, use
any Core ML **image-to-image** model, for example Real-ESRGAN converted with
[coremltools](https://apple.github.io/coremltools/). You can add one in either of two ways:

- **Bundle it:** name it `PhotoEnhancer.mlpackage` (or `.mlmodel`) and drag it into the
  `RenewMyOldPhoto` folder in Xcode. It is compiled into the app and loaded at launch.
- **Load it at runtime:** in the app, choose *AI Enhancement › Load AI Model…* and pick a model file.

Large photos are split into tiles matching the model's input size, so the model
works at full resolution. If the model upscales, its output replaces the
Lanczos upscale on export.

## Project layout

```
RenewMyOldPhoto/
├── RenewMyOldPhotoApp.swift      App entry point
├── ContentView.swift             Main screen (adaptive iPhone / iPad / Mac layout)
├── Views/
│   ├── BeforeAfterView.swift     Draggable before/after comparison
│   └── ControlsView.swift        Presets and adjustment controls
├── Model/
│   ├── RestorationModel.swift    App state, debounced live preview, export
│   ├── PhotoLibrarySaver.swift   Save to Photos (PhotoKit)
│   └── JPEGDocument.swift        File export
├── Restoration/
│   ├── RestorationSettings.swift Settings and presets
│   ├── PhotoRestorer.swift       Core Image restoration pipeline
│   └── CoreMLEnhancer.swift      Optional Core ML / Vision AI step
└── Assets.xcassets               App icon and accent color
```

The project uses Xcode 16 synchronized folders, so new files you add to the
`RenewMyOldPhoto` folder are included in the build automatically.
