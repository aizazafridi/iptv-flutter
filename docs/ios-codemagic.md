# Streamlane on iPhone and iPad

## Build and installation

The unsigned workflow in [codemagic.yaml](../codemagic.yaml) targets the `ios-development` branch of `aizazafridi/iptv-flutter`. This is a Windows preparation report. No macOS compile, Apple signing, Codemagic run or physical iPhone test has taken place.

1. Review the changes, including the new Podfile and workflow. After you choose to commit and push to `ios-development`, select that branch and **Streamlane iOS Unsigned Build** in Codemagic. Start manually. There are no publishing steps, signing credentials or triggers.
2. The workflow uses an M2 Mac mini, Xcode 26.4, the image's default CocoaPods and a 60-minute limit. It checks the exact Flutter revision, enforces the committed Dart lock, lets Flutter prepare both native dependency managers, builds a release device app with `--no-codesign`, and checks the bundle identity, ARM64 executable, frameworks and absence of an embedded profile. It creates a fresh ZIP with `Payload/Runner.app`, retaining symlinks. Download **Streamlane.ipa** and keep the build logs, checksum and generated Podfile.lock. Review and retain the native lock after the first successful build. The initial native resolution is still untested.
3. On Windows, connect and trust the iPhone, open [Sideloadly](https://sideloadly.io/), select the device and IPA and sign locally with your free Apple Account. Keep the bundle ID if available. Trust the developer under Settings → General → VPN & Device Management and enable Developer Mode if prompted. An unsigned IPA alone cannot run. [Apple Personal Team provisioning](https://developer.apple.com/help/account/basics/about-your-developer-account/) expires after seven days. Refresh using the same Apple account and effective ID. Avoid uninstalling to refresh.
4. Verify Keychain read/write and relaunch on a disposable test profile before relying on PINs or recording keys. Re-signing with another ID or team can separate both the app container and Keychain data. Preserve the existing single app-specific keychain group `$(AppIdentifierPrefix)$(PRODUCT_BUNDLE_IDENTIFIER)` when signing. The prefix must come from the actual provisioning profile. Do not hardcode a team or use an unauthorized shared group. A mismatch can cause installation or secure-storage errors. No push, associated domains, app groups, iCloud, network extension or additional shared Keychain capability is configured. No paid services are required by this workflow.

[Codemagic workflow reference](https://docs.codemagic.io/yaml-basic-configuration/yaml-getting-started/) and [Xcode image](https://docs.codemagic.io/specs-macos/xcode-26-4/). The [official schema](https://docs.codemagic.io/knowledge-base/validate-yaml/) validates syntax and structure. Account access, machine availability and the Flutter selector require a real run.

### Exact SDK fallback

The [Flutter macOS catalog](https://storage.googleapis.com/flutter_infra_release/releases/releases_macos.json) publishes 3.47.6 for Apple silicon at the same revision as this checkout. If Codemagic rejects the selector, remove just the workflow's `flutter` environment field and insert this first script step. Keep the existing verification step. This installs the exact SDK without using a moving channel.

```yaml
- name: Install exact Flutter SDK
  script: |
    set -euo pipefail
    [ "$CM_BRANCH" = ios-development ] || exit 1
    sdk="$(mktemp -d)"
    cd "$sdk"
    curl -fLSs --retry 3 https://storage.googleapis.com/flutter_infra_release/releases/stable/macos/flutter_macos_arm64_3.47.6-stable.zip -o sdk.zip
    echo 'a1946d3b6b3de15ce247dc89649df9035ce29e6b4e7ebe91919a25890ea2e79a  sdk.zip' | shasum -a 256 -c -
    unzip -q sdk.zip
    echo "PATH=$sdk/flutter/bin:$PATH" >> "$CM_ENV"
```

## Project assessment

The shared Runner scheme prepares Flutter frameworks. Runner.xcworkspace references Runner.xcodeproj. The iOS 15.0 deployment target, iPhone and iPad families, Streamlane display name, `com.iptv.iptvFlutter` bundle ID and orientations are unchanged. AppDelegate registers generated plugins through the implicit engine delegate. SceneDelegate inherits FlutterSceneDelegate. No custom iOS method handlers are registered. Generated files stay ignored. The 15 app icon PNGs fit their asset slots. The white launch storyboard uses the existing 1-pixel placeholder launch image. Branding was left intact.

The existing project references FlutterGeneratedPluginSwiftPackage. [Flutter uses SwiftPM with CocoaPods fallback](https://docs.flutter.dev/packages-and-plugins/swift-package-manager/for-app-developers). Windows-generated plugin flags do not describe macOS resolution. The pinned SDK enables SwiftPM by default. Its pod helper skips SwiftPM-capable plugins when enabled. The Podfile follows this SDK's template with the project minimum explicitly set. Optional Debug and Release Pods includes precede Generated.xcconfig. No manual plugin registration, second engine, dependency upgrades or regeneration were needed.

### Dependency audit

Checked pubspec.yaml, all 161 lock entries and their installed package manifests, including 39 platform plugin declarations. The following table groups the iOS native dependencies by the selected integration. Declared minimums do not exceed iOS 15. Verify actual embedded binary slices and linkage on macOS.

| Integration | Resolved dependencies and notes |
| --- | --- |
| SwiftPM | connectivity_plus 7.3.2 and package_info_plus 10.2.2 require iOS 13. flutter_secure_storage_darwin 0.3.2 and sqflite_darwin 2.4.4+1 require 12. url_launcher_ios 6.4.2 and wakelock_plus 1.8.1 require 13. |
| SwiftPM binaries | ffmpeg_kit_flutter_new_https 2.6.7 declares iOS 14 and checksummed FFmpeg 8.1.2 HTTPS XCFrameworks. |
| CocoaPods | flutter_inappwebview_ios 1.1.2 declares iOS 12 and OrderedSet. media_kit_video 2.0.1 and media_kit_libs_ios_video 1.1.4 declare 9. The latter downloads and checks a libmpv v0.6.0 binary during pod setup. Check both media stacks for overlapping frameworks or link errors on the first build. |
| Dart and FFI | path_provider_foundation 2.6.0 uses Dart FFI. media_kit, media_kit_libs_video, path_provider, flutter_secure_storage, flutter_inappwebview and url_launcher use their platform implementations. HTTP, caching, crypto, UUID, QR and SVG libraries use Dart, Flutter or the listed plugins. |
| Platform-specific | Android WebView, JNI bridge, Android media libraries, Android paths, SQLite and URL launcher stay on Android. Windows WebView, secure storage, media libraries, paths and URL launcher stay on Windows. All three overrides have tracked relative paths. Other desktop and web implementations are outside the iOS build. |
| Development | integration_test declares iOS 15 in SwiftPM. flutter_test, test and flutter_lints are development tooling. RunnerTests contains a placeholder. |

The FFmpegKit and libmpv download endpoints responded to HEAD requests. Native libraries were not downloaded or linked locally. The release uses no local config.dev.json, TV credentials or Windows OAuth file. Optional integrations requiring API defines, including TMDB and YouTube, need their own authorized configuration for iOS. Keep confidential keys out of the repository, logs and distributed client. Dart defines are extractable from a binary.

## Runtime checks

- **Presentation.** iOS selects touch. The existing mobile layout adapts to the window, with breakpoints at 600, 840 and 1200 logical pixels. Heights under 500 retain compact phone controls. Split-view iPads can use compact layout. Android TV and Fire TV rely on Android TV capability, Windows selects desktop. The Android TV query now guards direct calls too. Android PiP, brightness, low-end detection, free-space reporting, multiview focus and radio channels have platform guards. iOS radio uses the media backend.
- **Player.** Existing media_kit and libmpv serve live, movies and episodes. Test clear HLS, MPEG-TS, HTTP and HTTPS with H.264 and AAC first. Check HEVC, alternate audio, external text, embedded text and bitmap tracks, playback rate, seeking, aspect ratio, rotation, full screen and resume on device. Hardware acceleration is requested. Decoder selection, HDR, unusual codecs, subtitles and deinterlacing depend on the bundled libraries and hardware. No Apple FairPlay or Widevine license path exists. The Android and Windows custom caption decoders do not ship on iOS. Verify in-band captions independently. No codec matrix can be guaranteed from the manifests. Multiview depends on memory, available decoders and subscription limits. Native PiP currently has only an Android bridge. Test embedded trailers with WKWebView for autoplay and provider restrictions.
- **Network.** User-entered servers, redirects, playlist entries, artwork, APIs and EPG hosts can use arbitrary HTTP origins. A fixed domain list or media-only exception would exclude supported requests. The existing [ATS exception](https://developer.apple.com/documentation/bundleresources/information-propertylist/nsapptransportsecurity/nsallowsarbitraryloads) stays in place. HTTP can expose credentials and content. Prefer HTTPS. No certificate validation bypass was added. [Local network access](https://developer.apple.com/documentation/bundleresources/information-property-list/nslocalnetworkusagedescription) explains LAN connections and direct pairing. No Bonjour discovery is configured.
- **Permissions.** No Photo Library access, microphone capture, biometric prompts, notification registration, file sharing or background modes were added. Source recording remuxes stream bytes. The iOS build has no native file picker bridge. No general storage permission is needed for the app sandbox. Background audio, continued recording after suspension and scheduled background sync are not promised.
- **Recordings.** The application support directory holds per-profile authenticated AES-GCM files, metadata and previews. Library load migrates older files. Keys use Flutter Secure Storage backed by Keychain. Playback and previews read through a temporary tokenized loopback endpoint, and capture streams directly to encryption. Verify native FFmpeg POST, range seeks, restart, PIN gating, available space and interruption on device. Public storage is not used for decrypted recordings. Keep the signed identity stable.

## Google Drive

Drive remains unavailable on iOS. The existing availability gate permits Android and Windows. The mobile authorization channel is Android-specific. There is no iOS Google client, registered Google URL scheme, callback handler or iOS token refresh implementation. No other platform credentials were reused. This does not block building the app.

1. Decide the final bundle ID first. In Google Cloud select the existing Drive project, enable Google Drive API and configure Google Auth Platform branding, audience and test users if in testing. Under Data Access request the [Drive app-data scope](https://developers.google.com/workspace/drive/api/guides/appdata) `https://www.googleapis.com/auth/drive.appdata`.
2. Open Google Auth Platform → Clients → Create Client → iOS. Use the exact installed bundle ID, normally `com.iptv.iptvFlutter`. If Sideloadly rewrites it, register the rewritten ID. Leave optional App Store information blank. Keep the downloaded configuration outside Git.
3. A future [Google Sign-In iOS integration](https://developers.google.com/identity/sign-in/ios/start-integrating?ver=swift) needs the iOS client ID as GIDClientID, its REVERSED_CLIENT_ID as a CFBundleURLSchemes entry under CFBundleURLTypes and URL forwarding from the scene lifecycle. Use native interactive authorization, token renewal, account verification and disconnect with Keychain storage. Test callbacks under free signing before enabling the iOS availability gate. Creating the client alone does not enable sync.

## Windows verification and handoff

Checked on branch `ios-development` against `988489c` with the local Flutter 3.47.6 stable SDK, Dart 3.13.5, revision `5fc346839b5d0eef006ed8404392afb4dfae428d`.

| Check | Result |
| --- | --- |
| Dependencies | Both normal and enforced-lockfile Flutter resolution passed. No lockfile change. |
| Static checks | Initial analysis found a stale fixture signature and a braces lint. After correcting both, Flutter analysis of lib, test, integration_test, tool and the two native media overrides passed. |
| Build configuration | Official Codemagic JSON schema, Bash syntax for every workflow step, Apple XML parsing, icon dimensions and Git diff whitespace checks passed. Ruby, CocoaPods, SwiftPM, Xcode, IPA creation and signing still need macOS or the manual signing step. |
| Focused regressions | 26 passed covering device classification, phone, tablet, Fire TV navigation updates, encrypted storage and Drive options. These overlap the full run. |
| Full Flutter suite | 129 test files. 699 passed, 23 failed and 11 were incomplete after six unresponsive workers were stopped. Five blocked cases then passed separately. Combined results are 704 passed, 23 failed and six unresolved hangs. |
| Baseline check | 21 failures reproduced unchanged in an isolated copy of the same branch commit. They cover card views, movie and series details, remote focus and search, live player focus, M3U account setup, My List, autoplay styling, back and drawer controls and zoom. Two additional Live TV widget tests failed to locate controls after the mock signature fix allowed that suite to compile. The six hangs concern account navigation, editing, profiles and settings. These are unresolved. |
| Device integration | The existing native recording integration test targets a Windows DLL and assumes direct plaintext file playback. It was not used as an iOS validation. Test encrypted playback using the actual signed app. |

New files are `codemagic.yaml`, `ios/Podfile` and this report. Modified files are `.gitignore`, `ios/Flutter/Debug.xcconfig`, `ios/Flutter/Release.xcconfig`, `ios/Runner/Info.plist`, `lib/core/device/device_classifier.dart`, `test/mobile_device_test.dart`, `test/live_tv_test.dart` and `lib/data/person_wikipedia.dart`. The last two changes update the mock transform contract and add braces around an existing continue. No dependencies or presentation widgets changed.

Git inspection found all 41 original iOS files tracked. Include the new Podfile, workflow and report when reviewing the changes for commit. SDK, local properties, build directories, local environment files, signing materials and client downloads are ignored. An existing tracked `releases/Streamora-Android-TV.apk` remains in Git. Ignore rules only prevent new untracked APKs from being added accidentally. Review that existing binary before distributing repository access. No source changes under `lib/presentation`, `lib/playback`, `android` or `windows` were present in the Git diff. No commit, push, merge or remote build was performed.
