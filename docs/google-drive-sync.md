# Streamora Google Drive sync

## Configure Google Cloud

1. Use **one** Google Cloud project for all builds that should share the same private Drive application folder. Enable [Google Drive API v3](https://console.cloud.google.com/apis/library/drive.googleapis.com).
2. In Google Auth Platform, configure Branding, Audience and Data Access. For personal Google accounts choose External and add test users while testing. Request only `https://www.googleapis.com/auth/drive.appdata`. Configure the production audience and complete any Google review before distributing the app.
3. Create an **Android** client for package `com.iptv.iptv_flutter` with the SHA-1 of the signing certificate. Run `.\gradlew.bat signingReport` in `android` to inspect local variants. Register additional certificates separately, including Play App Signing when applicable. This project currently signs the release variant with the debug key. Configure production signing before distribution. Android phones and tablets use [Google Identity authorization](https://developer.android.com/identity/authorization). Google Play services owns grant renewal. No web client, server secret, Firebase setup or additional identity scope is needed.
4. In the same project create a **TVs and Limited Input devices** client. [Google lists drive.appdata for device authorization](https://developers.google.com/identity/protocols/oauth2/limited-input-device#allowedscopes). The TV client ID and TV credential are extractable from an APK. They identify the app and cannot protect user data. Never substitute credentials for a confidential web application.
5. Keep the two TV values in an untracked file outside the checkout, for example `$HOME\streamora-tv.json`. The file contains the following keys.

```json
{
  "GOOGLE_TV_CLIENT_ID": "<TV client ID>",
  "GOOGLE_TV_CLIENT_SECRET": "<TV client credential>"
}
```

From the project root in PowerShell run the following commands, using the Flutter SDK on your PATH.

```powershell
flutter pub get
flutter test --no-pub test/cloud_sync_test.dart
flutter build apk --debug --dart-define-from-file="$HOME\streamora-tv.json"
```

Keep existing app-specific defines for TMDB and other services when building. You can put the TV values into the existing ignored local configuration instead. Never commit that file. The default debug output is `build/app/outputs/flutter-apk/app-debug.apk`. Without TV configuration, local playback remains available and the TV connect screen explains what's missing.

## Windows sign-in

1. In the **same Google Cloud project** used for Android and TV, enable the Drive API and create a **Desktop app** OAuth client in [Google Auth Platform](https://console.cloud.google.com/auth/clients). If the app is in testing, add your Google account to the test users.
2. Download the client JSON. Save it unchanged as `%USERPROFILE%\stremora-google-desktop.json` on the Windows PC. Keep the file for token renewal. No rebuild is needed. A distributor can instead supply `GOOGLE_DESKTOP_CLIENT_ID` and `GOOGLE_DESKTOP_CLIENT_SECRET` through a private build defines file. Never use a web application credential or the TV client for desktop sign-in.
3. Open **Settings > Cloud Sync > What to sync** before connecting. Choose **Connect to Google Drive** and approve access in your default browser. Return to Stremora, enter the same passphrase used on other devices, and review the restore or merge choice.

Windows uses [Google desktop OAuth](https://developers.google.com/identity/protocols/oauth2/native-app) with PKCE, a temporary IPv4 loopback listener, and the private Drive app-data scope. Automatic synchronization runs while Stremora is open. Windows has no scheduled background service after exit.

## Recording copies

**Recordings** is off by default. Enable it separately on each participating device. The first sync may transfer every completed recording for matching profile IDs. Use the same synced profiles and allow enough space on both Drive and the receiving device. The recording files, original titles and capture metadata transfer separately from settings. Device paths, provider artwork URLs, previews, library edits and per-recording playback positions stay local.

Stremora encrypts local recording videos, generated thumbnails, indexes and library preferences using AES-256-GCM. Each installation keeps its own random key in platform secure storage. The player reads authenticated chunks through a temporary loopback connection. The local key stays on the device. Losing that key makes the local files unreadable. Keep a verified Drive backup and your sync passphrase if you need to restore recordings after reinstalling the app.

After upgrading, leave the app open while it converts older recordings. Keep enough free space for an encrypted copy of the largest recording. Stremora reads back each converted video and compares it with the original before removing the original. If the library reports pending encryption, check storage space and restart the app. An incomplete source file may require recovery from a backup. Earlier app versions cannot read the encrypted library.

For Drive, the app encrypts each 3 MiB video part with AES-GCM and binds it to the recording ID, total size and offset. An encrypted manifest is published last. Interrupted uploads reuse verified parts on retry. Downloads are verified before entering the local index. Unfinished recordings are skipped. Transfers may consume significant data and storage. Unpublished parts can remain on Drive after interruptions.

Merge adds missing recordings. A local deletion leaves other copies intact. **Restore from Google Drive** explicitly re-downloads missing videos, including previously deleted local copies. **Replace cloud** uploads completed local recordings and leaves remote-only recordings intact. Recovery snapshots exclude media. Turning off the option stops future transfers and keeps existing copies.

## Connect and restore

Open **Settings → Cloud Sync**, or choose **Restore from Google Drive** from the empty profile picker. On a TV, scan the QR code or visit the displayed Google URL and enter the code. On Android mobile, choose a Google account in the system authorization dialog.

Use a unique synchronization passphrase of at least 12 characters. Save it in a password manager. Every category uses authenticated encryption, even when IPTV credentials are excluded. Losing the passphrase and all connected devices makes the cloud data unrecoverable. The app does not upload the passphrase or derived key.

- New Drive users confirm the first upload. An empty device restores an existing backup. With data on both sides, merge keeps independent changes. Restore replaces selected local data. Replace cloud publishes changes and tombstones that other devices will receive.
- Credentials start disabled. With them disabled, select a restored profile to enter its IPTV connection details. After saving, select it to connect. Recreate any required local profile PIN. Existing PINs stay on the device.
- Use **What to sync** to pause categories. Existing cloud copies remain. Credentials include server and playlist URLs, usernames and passwords. Disabling their sync does not erase past encrypted versions.
- **Recover local snapshot** restores the last pre-restore snapshot and pauses automatic sync. Review it before resuming. **Disconnect Google Account** clears local Google authorization, key material and the sync queue. Local IPTV data and the recovery snapshot remain. Revocation may affect other devices using the same project. Before switching Google accounts, review retained local profiles. Confirming upload or merge permits those profiles to be copied into the new account.
- Reopen a profile to rebuild its provider connection, catalog and guide after a restore. Existing streams and recordings are left running.

## Storage, migration and conflicts

No SQL schema migration is required. Existing Flutter Secure Storage keys remain authoritative. Newly created profiles and favorite groups use UUID v4. Existing IDs remain stable. A SHA-256 alias replaces legacy profile identifiers encoding connection details on the wire. Each profile owns one playlist. Content identities combine the profile namespace with content type, provider ID and episode ID when present. M3U uses the provider's existing stream-derived ID. A provider that changes stream identifiers can break a match.

The local `cloud_sync_*` keys store authorization, passphrase, account-bound baseline, queue, remote cache, change cursor, file versions, preferences, recovery snapshot and rollback journal. A commit marker distinguishes interrupted writes from a completed apply waiting for journal cleanup. Reconciliation compares current repository contents to the persisted baseline at startup, including edits that happened before debounce completed. The settings journal excludes media files, caches, API keys, PINs, recording paths and device display overrides. Recording sync uses a separate encrypted file set.

Drive v3 uses [appDataFolder](https://developers.google.com/workspace/drive/api/guides/appdata). AES-256-GCM uses a fresh 96-bit nonce on each encryption and PBKDF2-HMAC-SHA256 with a random 128-bit salt and 600,000 iterations. The encrypted envelope version is 1. Inside it, schema 2 stores immutable `streamora_sync_part_<category>_<batch>.json` deltas and `streamora_sync_manifest_<batch>.json` manifests. A manifest describes one change set, its minimum reader version, UTC time, encryption parameters, file IDs and category revisions. A published manifest references exact Drive IDs. Multi-file writes are **not atomic**. A missing referenced file stops restore. Unpublished parts are ignored. Concurrent manifests merge on the next pass. Existing schema-1 batches are read and projected into schema 2. Keep old clients offline after upgrading. Incompatible schemas stop sync.

Paths identify individual fields, list memberships and order. Playback actions and provider configurations are atomic records. A logical revision, UTC timestamp and device ID provide deterministic ordering. Equal-revision deletion wins over an ordinary edit. Playback uses action time first to support intentional rewinds. Device clock skew can affect playback conflicts. Keep device clocks synchronized. The Drive [change feed](https://developers.google.com/workspace/drive/api/reference/rest/v3/changes/list) avoids listing files on unchanged polls. Rapid writes are batched for four seconds. While playing, history uploads generally occur every two minutes and on exit. Connectivity, startup and foreground events trigger reconciliation. Android JobScheduler requests periodic background work when the same engine remains alive. Process death and OS restrictions can delay it until next startup.

## Limits and verification

- Fire TV and Android TV use the device flow without requiring Play services. Phones and tablets require Play services. Google's [native OAuth guidance](https://developers.google.com/identity/protocols/oauth2/native-app#redirect-uri_custom-scheme) rules out Android custom schemes and deprecates loopback redirects. Android uses native authorization. Only Windows uses a desktop browser redirect.
- The existing app has no separate EPG source editor, sports match reminder scheduler or standalone audio-language preference. The sync adapter handles existing team and league favorites, trailer reminder events and their in-app notices, subtitle appearance and live caption choice. It does not schedule OS notifications or transfer per-title subtitle files. Radio and music library settings and recents travel with those libraries in Favorites. Some open panels reload on re-entry.
- Existing five-profile limit. A record set is limited to 50,000 paths and encrypted files to 4 MiB each. The immutable journal retains history, including tombstones and orphaned uploads. There is no automatic compaction or cloud purge. Large histories increase restore time and Drive usage.
- Automated tests use simulated Google HTTP and platform responses with actual encryption, storage adapters, queues and merge code. Use test accounts and two physical devices before release. Exercise mobile consent and denial, Fire TV QR expiration and retry, account identity across both client types, initial upload, fresh restore with credentials on and off, independent offline edits, delete versus stale edit, process termination during upload, revoked access, account switching, and playback and recording under sync load. Check that a second device does not upload after an unconfirmed account change and that credentials never appear in logs.


## Implementation verification

The focused Flutter run passed 56 tests, including 13 in `test/cloud_sync_test.dart`. It covered QR display and remote cancellation, authorization polling and refresh, account substitution, encryption and corruption, safe projection, schema upgrade, stale write detection, journal recovery, two-device merges, category pause and re-enable, interrupted publication, offline queue restart and local recovery. The other focused suites covered watch and resume history, favorite groups, subtitle preferences, radio and trailer reminders.

The wider suite did not finish. The original revision reproduced the cast-dialog assertion, all three My List widget failures and the protected-profile test stall. Two movie-layout assertions from the concurrent run passed when run in isolation. Static analysis reported one existing brace-style diagnostic in `lib/data/person_wikipedia.dart`. Live Google consent, cross-device Drive state and playback performance on physical hardware remain unverified.

## Changed files

### Added

- `android/app/src/main/kotlin/com/iptv/iptv_flutter/DriveAuthorization.kt`
- `android/app/src/main/kotlin/com/iptv/iptv_flutter/DriveSyncJob.kt`
- `docs/google-drive-sync.md`
- `lib/cloud/drive_journal.dart`
- `lib/cloud/sync_categories.dart`
- `lib/data/app_storage.dart`
- `lib/presentation/cloud_sync_settings.dart`
- `test/cloud_sync_test.dart`

### Modified

- `android/app/build.gradle.kts`
- `android/app/src/main/AndroidManifest.xml`
- `android/app/src/main/kotlin/com/iptv/iptv_flutter/MainActivity.kt`
- `lib/application/appearance.dart`
- `lib/application/category_locks.dart`
- `lib/application/live_favourite_groups.dart`
- `lib/application/music_library.dart`
- `lib/application/my_list.dart`
- `lib/application/provider_registry.dart`
- `lib/application/radio_library.dart`
- `lib/application/session.dart`
- `lib/application/sports_favorites.dart`
- `lib/application/trailer_reminders.dart`
- `lib/application/watch_history.dart`
- `lib/cloud/cloud_sync.dart`
- `lib/cloud/drive_sync_store.dart`
- `lib/cloud/google_tv_auth.dart`
- `lib/cloud/local_sync_adapter.dart`
- `lib/cloud/sync_crypto.dart`
- `lib/cloud/sync_document.dart`
- `lib/data/credential_store.dart`
- `lib/data/last_live_channel.dart`
- `lib/data/playback_preferences.dart`
- `lib/data/subtitle_preferences.dart`
- `lib/main.dart`
- `lib/presentation/home_screen.dart`
- `lib/presentation/player_screen.dart`
- `lib/presentation/profile_selection_screen.dart`
- `lib/presentation/settings_screen.dart`
- `pubspec.lock`
- `pubspec.yaml`
- `windows/flutter/generated_plugin_registrant.cc`
- `windows/flutter/generated_plugins.cmake`
