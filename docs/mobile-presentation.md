# Mobile presentation

## Before implementation

Flutter starts in lib/main.dart. StreamlaneApp owns the session, theme, cloud recovery, connectivity and companion route observer. HomeScreen drives account setup, PIN verification, profile selection and loading. Its only signed-in destination was StreamoraDashboard. This made the same keyboard shortcuts, focus tooltips, clock, navigation rail and IndexedStack of TV panels appear on phones. CatalogLayout resized posters but could not change that navigation model. Android already exposes UI mode, Leanback and Amazon AFT detection on streamora/drive. The manifest permits rotation.

Session, provider registry and LockedProvider mediate Xtream/M3U content, EPG, local caches, access policies and profile-scoped storage. WatchHistory and MyList supply progress and favorites. DetailsScreen resolves ordered episodes and routes to PlayerScreen, which owns playback, lifecycle, tracks, recovery and progress. Recording access runs through RecordingsLibraryScreen and the existing recording storage and playback implementation. ArtworkRepository and the TMDB services supply cached images. StremoraTheme applies AppAppearance preferences. Settings and profile mutations use the same session and cloud services.

## Baseline before shell changes

The 224-test TV regression run in build/mobile-before.log passed 222 checks. Two failures were present before mobile work, specifically the cinematic movie cast enrichment and series watched indicator tests. The suite includes dashboard and sidebar, catalog geometry, hero, navigation, history, player controls, guide, recordings, settings, access checks and themes. Geometry and widget assertions are the baseline, rather than pixel goldens or physical performance measurements.

## Presentation selection and shared changes

* `lib/core/device/device_classifier.dart` is new. `lib/main.dart` resolves Android TV capability once before runApp. TV mode, Leanback, television hardware or an Amazon AFT model select the existing TV shell. Android phones and tablets, including Amazon tablets without TV signals, use touch. Missing Android capability information falls back to touch. iOS uses touch. Desktop and web retain the existing application path. Screen size, input devices and rotation only affect layout. TouchScope wraps the mobile navigator, leaving keyboard shortcuts and focus tooltips on the original path.
* Under `android/app/src/main`, `kotlin/com/iptv/iptv_flutter/DriveAuthorization.kt` adds the television hardware check to the existing platform call. `MainActivity.kt` handles window brightness and explicit picture-in-picture requests on supported devices. `AndroidManifest.xml` declares picture-in-picture support. There is no automatic entry on Home.
* `lib/cloud/google_tv_auth.dart`, `lib/presentation/series_catalog_screen.dart` and `lib/presentation/settings_screen.dart` reuse the capability result. No layout preference is stored.
* In `lib/presentation`, `home_screen.dart` routes signed-in users, enables direct touch form entry, and shares the settings and profile callbacks. `dashboard.dart` extracts the existing history, authorization, companion and destination actions into a common mixin. Mobile owns its own tab state and uses the existing bounded startup tracker.
* `details_screen.dart` selects the loading treatment. `cinematic_movie_details.dart` and `cinematic_series_details.dart` supply the mobile details view with the existing metadata, progress and play actions. `universal_search_screen.dart` supplies the same debounced search controller. `player_screen.dart` chooses the overlay while retaining the player state, lifecycle handlers, video surface, recording and recovery logic.
* `profile_selection_screen.dart`, `settings_screen.dart`, `recordings_library_screen.dart`, `music_videos_screen.dart`, `radio_screen.dart`, `trailers_screen.dart` and `live_multiview_screen.dart` select touch views at the screen boundary. `phone_companion_panel.dart` stacks pairing information vertically for touch. The existing server, trusted-network requirements and expiring pairing codes still apply.

## New mobile files and behavior

All of these files are under `lib/presentation/mobile`. Dart parts share private state and callbacks with their parent libraries.

| File | Responsibility |
| --- | --- |
| mobile_shell.dart | Safe-area header, retained Home, Live TV, Movies, Series and More tabs, back navigation and compact radio controls |
| mobile_layout.dart | Responsive dimensions, spacing, text scaling and insets |
| mobile_feed.dart | Featured content, history, recent live channels, On Now, shortcuts, recent titles, My List, rating-based recommendations, category sheets and grids |
| mobile_art.dart | Mobile hero, poster cards and Continue Watching artwork |
| mobile_details.dart | Vertical details, expandable descriptions, play, resume, trailer, cast, related items and lazy series episode rows |
| mobile_live.dart | Searchable live channels, favorites, recent channels, daily agenda and synchronized program timeline from 680 logical pixels |
| mobile_player.dart | Tap controls, seek, tracks, display options, episode and channel switching, supported recording, volume, Android brightness and picture-in-picture |
| mobile_search.dart | Search history, filters, results and keyboard handling |
| mobile_profiles.dart | Profile selection, management, addition and restore |
| mobile_settings.dart | Scrollable settings sections and the existing guarded panels |
| mobile_recordings.dart | Recording metadata, tabs, sorting, search, playback and management |
| mobile_trailers.dart | Responsive trailer collections using the existing discovery cards |
| mobile_music.dart | Region, categories, saved channels, search and music video list |
| mobile_radio.dart | Station filters, favorites and player access |
| mobile_multiview.dart | Stacked portrait panels, landscape grid and touch controls using the same multiview controller |

The shortest side switches to expanded sizing at 600 logical pixels. Phones get three portrait columns and four to six in landscape. Expanded layouts use four to five portrait columns and five to seven in landscape. Poster width divides the available width after 12 or 16 pixel side padding and 10 pixel gaps, capped at 240. Posters use 2:3 and Continue Watching uses 16:9. The phone portrait hero starts at 82% of width, bounded to 280–360 pixels with room to grow for accessible text. The theme supplies colors and text scaling.

Inactive tabs retain state with tickers disabled. Catalog rows, grids and episodes build on demand. Repeated category loads share futures within the feed. Favorites and recent channel changes update saved rows without reloading the catalog. Guide work uses two queues and an 80-channel cache. Artwork uses existing TMDB, poster, Continue Watching and image caches. No new database, playback engine or sync service was introduced.

Access still goes through the session, locked provider, category and title checks. Leaving a locked channel category releases the visit. Recordings use the existing library access gate and encrypted playback path. No change was made to recording formats, decryption, profile storage or playback history.

## Verification and limits

New tests live in `test/mobile_device_test.dart`, `test/mobile_shell_test.dart` and `test/mobile_player_test.dart`. Nine checks passed with the snapshot flag. They exercise platform results and caching, responsive sizing, rotation, navigation, details, settings, keyboard insets, 1.5× text, search, guide scrolling, tuning and single-surface video playback. The viewport matrix uses widths 320, 360, 390, 412, 480, 600, 768 and 1024 with transposed landscape cases. Test providers use synthetic data and missing artwork. Run `flutter test --dart-define=MOBILE_SNAPSHOTS=true test/mobile_shell_test.dart` to regenerate [Movies](../build/mobile-movies.png), [Series](../build/mobile-series.png) and [More](../build/mobile-more.png).

The same TV suite in `build/mobile-after.log` passed 222 of 224. The two unchanged failing cases are “TMDB enrichment displays actor photos and character names” and “watched indicators persist per profile without putting completed episodes back in resume”. No additional failures appeared. This comparison preceded the final mobile-only guide, saved-row, startup and mini-player refinements.

These are automated Flutter checks. There is no before-and-after pixel comparison or measured device performance baseline. Physical touch, Fire TV remote operation, OS gesture and three-button modes, hardware decoding, picture-in-picture, real network outages, background restoration, recording and cloud round trips remain unverified. iOS classification does not establish iOS build support. Shared settings panels, playback dialogs, trailer cards and profile editors retain existing components. Guide recording is available through playback where supported. No separate EPG scheduling or reminder service was added.
