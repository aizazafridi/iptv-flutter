# Windows layout previews

From PowerShell in the project directory, run

```powershell
.\scripts\run_device_preview.ps1
```

The script finds the local SDK relative to itself, uses config.dev.json when present and runs the Windows debug app with DEVICE_PREVIEW=true. In the Flutter terminal press **r** after saving Dart changes for hot reload, **R** for a full hot restart or **q** to quit. Changing a Dart define requires stopping and running the app again.

To run Windows normally with the development configuration, use

```powershell
& ".\.tooling\flutter\bin\flutter.bat" run -d windows --debug --dart-define-from-file=config.dev.json
```

Omit the final argument if you have no local config. To preview without a config file, use

```powershell
& ".\.tooling\flutter\bin\flutter.bat" run -d windows --debug --dart-define=DEVICE_PREVIEW=true
```

## Testing the layouts

The preview starts with **iPad Air (4th gen)**. Click the current model and select **iOS**. Scroll down past the phones for iPads. The picker sorts by screen width, so models from the same generation can appear far apart. Press **R** in the Flutter terminal after preset changes to reload the list.

Use Orientation to rotate the viewport. Use Custom for dimensions, pixel ratio, safe areas, system and form factor. Select phone or tablet for touch controls, desktop or laptop for the Windows layout. For custom devices without a rotation control, swap the width and height. The keyboard is a simulated inset. Experiment with text scaling and dark mode in the preview panel.

Newer models reuse matching frames or generic outlines. Safe areas and camera cutouts are approximate. The two iPhone Duo presets simulate separate static screens without folding or system bar transitions.

| Logical viewport | Preset |
|---|---|
| 320 × 568 | Small phone |
| 375 × 667 | iPhone SE |
| 390 × 844 | iPhone 16e, 17e |
| 393 × 852 | iPhone 15 Pro, 16 |
| 402 × 874 | iPhone 16 Pro, 17, 17 Pro, 18 Pro |
| 420 × 912 | iPhone Air |
| 430 × 932 | iPhone 15 Pro Max, 16 Plus |
| 440 × 956 | iPhone 16, 17 and 18 Pro Max |
| 466 × 678, 626 × 890 | iPhone Duo cover and inner displays |
| 360 × 800 | Samsung Galaxy S20 or OnePlus 8 Pro |
| 744 × 1133 | iPad mini |
| 820 × 1180 | iPad Air 4th and 5th gen, Air 11-inch M2–M4, iPad 10th gen and A16 |
| 1024 × 1366 | iPad Air 13-inch M2–M4 |
| 834 × 1210 | iPad Pro 11-inch M4 and M5 |
| 1032 × 1376 | iPad Pro 13-inch M4 and M5 |
| 600 × 960 | Tablet 600 × 960 |
| 800 × 1280 | Android Small tablet |
| 1366 × 768 and 1920 × 1080 | Desktop presets labeled with the app viewport size |

The built-in catalog remains available. Equivalent-size frames can differ from the named hardware in pixel density, cutouts and safe areas. Windows monitor presets supplied by the package include desktop chrome, so the two additional presets compensate for it.

Touch layouts use Streamlane's existing 600, 840 and 1200 logical pixel breakpoints. Windows shorter than 500 logical pixels remain compact. A large tablet stays in the touch presentation. The preview's light mode uses the existing Arctic palette and dark mode uses the selected dark palette or Classic. The preview never saves these selections. The app still uses its own supported locales.

The preview is a debug-only Windows tool. The real Windows profile, PINs, encrypted recording storage, network, media engine and Drive account are in use. Changes made through the app itself, including deletes and sync actions, affect real data. Layout-specific state can reset when changing between the desktop and mobile shells. The preview cannot validate native iOS playback, permissions, signing, gestures, hardware codecs or performance.

## Regression checks

Run the preview test both ways so the actual root widget is exercised with and without the define.

```powershell
& ".\.tooling\flutter\bin\flutter.bat" test test/windows_preview_test.dart
& ".\.tooling\flutter\bin\flutter.bat" test --dart-define=DEVICE_PREVIEW=true test/windows_preview_test.dart
```
