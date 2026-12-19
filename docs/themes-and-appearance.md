# Themes & Appearance

Open **Settings → Themes & Appearance → App Theme** while signed into a profile. Move the focus to preview a theme. Select a tile to move to **Apply Theme**. Press Up to go back to the grid. Applying changes the active theme immediately and leaves the picker open. Back or Cancel discards any additional preview. The checkmark identifies the active theme.

The nine palettes are Stremora Classic, Midnight Black, Cinema Red, Royal Purple, Ocean Blue, Emerald Dark, Graphite, Arctic Light and Golden Cinema. Classic retains the legacy background color control. The separate Browsing mode control remains available. Reset Appearance resets the seven theme options and the Classic background. Browsing mode and card-view preferences are independent.

## Implementation

- `lib/application/theme_preferences.dart` defines stable theme and accent IDs, style choices, defaults and validation. Unknown schemas and theme IDs use Classic. Invalid individual options use their own default.
- `lib/application/appearance.dart` manages the active profile through the existing change notifier and secure storage. The key is `appearance:<profileId>`. The schema version is 1. Startup reads the last selected profile before rendering. The legacy background and card-view keys remain separate.
- `lib/presentation/stremora_theme.dart` exposes semantic colors, focus styling, radii, transition timing and a text scaler. It extends Flutter's Material theme. Classic-specific tint and surface arguments retain the old variations between screens. The displayed accent adjusts for contrast against the palette. The original preference is retained. The player surface receives the system text scaler to preserve subtitle sizing.
- `lib/main.dart` binds the preferences to the existing Material app. The navigator and session remain in place.
- `lib/presentation/theme_picker.dart` uses the same tokens in the large and miniature previews. Moving focus does not write to storage.
- `lib/presentation/catalog_background.dart` samples the rendered catalog backdrop, downsizes it to 48 pixels wide and blurs that small copy once. A generation counter discards stale results. The normal theme background is the fallback. Live TV, the guide and Settings do not sample media.
- `lib/cloud/local_sync_adapter.dart` and `lib/application/session.dart` integrate with the existing Drive Application settings category, merge rules and active-profile refresh. The adapter exports only validated preference fields. No images, generated previews or authentication data are added. Local appearance works without Drive.

## File inventory

New files include the preference model, theme extension, picker and catalog background described above, this report and `test/theme_appearance_test.dart`. Modified files outside the presentation directory are `lib/main.dart`, `lib/application/appearance.dart`, `lib/application/session.dart`, `lib/cloud/local_sync_adapter.dart`, `test/lite_mode_test.dart`, `test/settings_cleanup_test.dart` and `test/settings_workspace_test.dart`.

The following presentation files were updated under `lib/presentation/`.

- Settings and profiles include `settings_controls.dart`, `settings_navigation.dart`, `settings_screen.dart`, `profile_loading.dart`, `profile_selection_screen.dart`, `lock_password_dialog.dart`, `protection_row.dart` and `phone_companion_panel.dart`.
- Home and shared components include `dashboard.dart`, `home_category_card.dart`, `category_sidebar_item.dart`, `my_list_button.dart`, `on_now_panel.dart`, `shared_artwork_image.dart`, `universal_search_screen.dart`, `weather_panel.dart` and `widgets.dart`.
- Movies and series include `catalog_categories_drawer.dart`, `catalog_poster_artwork.dart`, `cinematic_movie_details.dart`, `cinematic_series_details.dart`, `continue_watching_artwork.dart`, `details_title.dart`, `episode_artwork.dart`, `episode_picker.dart`, `lite_details.dart`, `lite_media_list.dart`, `poster_focus_preview.dart`, `series_catalog_screen.dart` and `source_rating_badge.dart`.
- Live TV and guide include `catch_up_panel.dart`, `channel_picker.dart`, `epg_panel.dart`, `live_channel_browser.dart`, `live_favourite_dialogs.dart`, `live_group_manager.dart`, `live_health_indicator.dart`, `live_multiview_screen.dart`, `live_now_playing.dart`, `live_tv_controls.dart` and `tv_guide_screen.dart`.
- Playback and recordings include `compact_player_panel_theme.dart`, `next_episode_countdown.dart`, `player_drawer.dart`, `player_episode_drawer.dart`, `player_screen.dart`, `player_settings_drawer.dart`, `recording_card.dart`, `recordings_library_screen.dart`, `recordings_panel.dart`, `subtitle_appearance_dialog.dart`, `subtitle_dialog.dart` and `vod_player_controls.dart`.
- Other media include `music_videos_screen.dart`, `radio_screen.dart`, `reminder_controls.dart`, `sports_event_details_layout.dart`, `sports_hub_screen.dart`, `sports_match_graphics.dart`, `trailer_notifications.dart`, `trailer_screen.dart` and `trailers_screen.dart`.

## Verification

The final targeted run passed 191 tests in 24 files. It included the nine palettes with all twelve accent choices, profile separation, startup restoration, invalid preferences, sync export and restore, remote preview and reset at 720p, 1080p and 4K, small-image sampling and fallback, and tests for the catalog, player, guide, recordings and search. Switching palettes in the test player kept one engine opening and one video surface. The catalog test retained one category fetch and one full catalog fetch.

Dart analysis found no errors or warnings. It reported one existing braces lint in `lib/data/person_wikipedia.dart`. The earlier full-suite run was not green. Some account and profile tests stalled and their workers were stopped. Other failures included history, card browsing, player and remote expectations, and a mismatched test fixture in `test/live_tv_test.dart`. Artwork, sports compilation, preview layout and recording ink issues found during development were fixed and retested. The separate `live_player_initial_focus_test.dart` fullscreen assertion also failed with the previous player screen. The targeted count excludes this test. Other full-suite failures have not all been isolated or rerun.

## Coverage limits

Classic shades, some per-screen focus treatments, alpha values, compact control radii, media scrims, brand colors, QR backgrounds, rating colors and status colors remain explicit. Gradient and ambient backgrounds are limited to suitable surfaces. Some navigation timing and custom animations are independent of the decorative motion setting. The tests use Flutter's simulated display sizes, mocked secure storage, test providers and playback engines. Physical TV performance, real Drive transfers, ongoing recordings, visual parity on every screen and ambient artwork performance need device verification.
