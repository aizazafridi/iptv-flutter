# Music Videos

Configuration uses the existing --dart-define-from-file=config.dev.json build flow.
Add YOUTUBE_API_KEY locally, enable YouTube Data API v3 for that key, and never commit credentials.
An API key shipped in an APK can be extracted. For production, configure YOUTUBE_API_BASE_URL to an HTTPS proxy implementing the search and videos endpoints; leave the client key empty when the proxy owns credentials. No proxy is deployed by this change.

Discovery uses search.list with music category 10 and batches IDs into videos.list. Regional charts use videos.list/mostPopular. Region choices: CA, US, PK, IN, GB. Channel names and video titles are retained verbatim; discovery keywords are hints, not verification of official artist ownership or language.

Search is submitted explicitly to avoid requests per keystroke. Pagination is explicit. Bounded memory caches expire after 30 minutes for search, 6 hours for latest, 2 hours for charts/channels, and 24 hours for video metadata; stale results can be returned up to one day after failure. Cache settings are currently code constants, not user settings. YouTube quotas apply; inspect the project's current console allocation. No background downloading, stream extraction, or audio-only playback is added.

Playback calls openInAppTrailer and uses the existing embedded YouTube screen and lifecycle. No second player is created. It retains the trailer wording in player dialogs. Favorites, followed channels and recent selections use FlutterSecureStorage keyed by the existing WatchHistory profile scope. Recent entries are recorded from PLAYING events. History is capped at 50.

Implementation update:
- Music home displays collections in horizontal rows, instantiated by a lazy vertical list.
- Music appears within the dashboard sidebar; Back returns Home.
- Play All uses the existing YouTube iframe playlist parameter and visible YouTube controls. The queue consists of the currently loaded collection; video failures use the shared player error screen.
- Recently Played updates from actual PLAYING events; repeated state events are deduplicated.
- API results also use the existing metadata disk-cache directory. TTL values remain source-level settings.
- Premium uses thumbnail rows; Lite uses text. Channel browsing uses stable channel IDs, without claiming every channel is one artist.

Hardware verification is pending. There is no custom skip-unavailable policy or separate Play Next button; playlist navigation is provided by the official embedded player. Storage failure reports an error but does not yet roll back an in-memory edit. Favorite snapshots are retained until changed; a periodic metadata refresh is not implemented. These remain limitations against the full specification.

Manual checks after configuring discovery:
1. Open Music Videos from Home; browse each category and change region.
2. Submit a query, select Load more, and open a video.
3. Save a favorite, follow its channel, restart, then switch profiles to confirm isolation.
4. Play, pause with OK, exit with Back and verify restored focus.
5. Repeat in Lite mode and with unavailable/embedding-disabled videos.
6. Verify slow network, exhausted quota, and failed storage behavior.

New files: lib/data/music_repository.dart, lib/application/music_library.dart, lib/presentation/music_videos_screen.dart, test/music_repository_test.dart. Sidebar integration: lib/presentation/dashboard.dart.
