import '../cloud/sync_config.dart';
import 'theme_picker.dart';
import '../application/theme_preferences.dart';
import 'stremora_theme.dart';
import 'cloud_sync_settings.dart';
import '../application/browsing_mode.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../data/video_recordings.dart';
import 'package:flutter/material.dart';
import '../application/appearance.dart';
import '../application/session.dart';
import '../domain/models.dart';
import '../application/watch_history.dart';
import '../application/category_locks.dart';
import 'lock_password_dialog.dart';
import 'category_lock_settings_screen.dart';
import 'title_lock_settings_screen.dart';
import 'smooth_page_route.dart';
import 'profile_avatar.dart';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import '../core/device/device_classifier.dart';
import '../data/artwork_repository.dart';
import '../data/playback_preferences.dart';
import '../data/subtitle_preferences.dart';
import '../playback/video_display.dart';
import '../playback/subtitle_customization.dart';
import 'recordings_library_screen.dart';
import 'settings_controls.dart';
import 'settings_navigation.dart';

import 'mobile/mobile_layout.dart';
part 'mobile/mobile_settings.dart';

class SettingsScreen extends StatefulWidget {
  final Session session;
  final AppAppearance appearance;
  final Future<void> Function() switchUser;
  final Future<void> Function()? addAccount;
  final Future<void> Function()? editAccount;
  final Future<void> Function(AccountProfile)? editProfile;
  const SettingsScreen({
    super.key,
    required this.session,
    required this.appearance,
    required this.switchUser,
    this.addAccount,
    this.editAccount,
    this.editProfile,
  });
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final menuNodes = {
    for (final c in SettingsCategory.values)
      c: FocusNode(debugLabel: 'Settings menu ${c.label}'),
  };
  final content = FocusNode(
    debugLabel: 'Settings panel',
    canRequestFocus: false,
  );
  final lastRow = <SettingsCategory, String>{};
  SettingsCategory selected = SettingsCategory.general;
  bool inContent = false, entering = false, loading = false, tv = false;
  final themeKey = GlobalKey();
  BuildContext get themed => themeKey.currentContext!;
  Session get session => widget.session;
  String get scope => WatchHistory.forProvider(session.provider!).scope;
  bool get kids =>
      session.provider != null &&
      CategoryLocks.forProvider(session.provider!).kidsProfile;
  late final aboutInfo = PackageInfo.fromPlatform().then<PackageInfo?>(
    (v) => v,
    onError: (Object _) => null,
  );
  Map<String, dynamic> playback = {};
  SubtitleAppearance captions = const SubtitleAppearance();
  Map<String, dynamic> liveChoice = {};
  String? failure;
  // Keyboard traversal may focus an unlock prompt without authorizing access.
  String? authorizedProfile;
  int generation = 0;
  @override
  void initState() {
    super.initState();
    if (defaultTargetPlatform == TargetPlatform.android) detectTV();
    FocusManager.instance.addListener(trackFocus);
  }

  Future<void> detectTV() async {
    try {
      final value = await DeviceClassifier.tvCapability();
      if (mounted && value == true) setState(() => tv = true);
    } on PlatformException {
      /* Use viewport size if the platform cannot identify itself. */
    } on MissingPluginException {
      /* Widget tests and desktop builds use viewport size. */
    }
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(trackFocus);
    for (final node in menuNodes.values) {
      node.dispose();
    }
    content.dispose();
    super.dispose();
  }

  List<SettingsCategory> categories(BuildContext context) => [
    for (final category in SettingsCategory.values)
      if (switch (category) {
        SettingsCategory.cloud => supportsDriveSync(Theme.of(context).platform),
        SettingsCategory.appearance => session.activeProfile != null,
        SettingsCategory.parental ||
        SettingsCategory.recordings ||
        SettingsCategory.playback ||
        SettingsCategory.subtitles ||
        SettingsCategory.live => session.provider != null,
        _ => true,
      })
        category,
  ];
  bool guarded(SettingsCategory c) =>
      c == SettingsCategory.parental ||
      kids &&
          {
            SettingsCategory.profiles,
            SettingsCategory.playlists,
            SettingsCategory.cloud,
          }.contains(c);

  void trackFocus() {
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    final node = FocusManager.instance.primaryFocus;
    if (content.hasFocus && node is SettingsRowNode) {
      if (!guarded(selected) || authorizedProfile != null) {
        lastRow[selected] = node.rowId;
      }
      if (!inContent) setState(() => inContent = true);
    }
  }

  List<SettingsRowNode> get rows =>
      content.descendants
          .whereType<SettingsRowNode>()
          .where((n) => n.canRequestFocus && n.context != null)
          .toList()
        ..sort((a, b) => a.offset.dy.compareTo(b.offset.dy));
  void focusContent() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !inContent ||
          loading ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      final options = rows;
      final row =
          options.where((n) => n.rowId == lastRow[selected]).firstOrNull ??
          options.firstOrNull;
      row?.requestFocus();
    });
  }

  void returnToMenu() {
    generation++;
    setState(() {
      inContent = false;
      authorizedProfile = null;
      loading = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !inContent) menuNodes[selected]!.requestFocus();
    });
  }

  KeyEventResult remote(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft) {
      if (event is KeyDownEvent) returnToMenu();
    } else if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown) {
      final choices = rows;
      final i = choices.indexWhere((n) => n.hasPrimaryFocus);
      final next = i + (key == LogicalKeyboardKey.arrowDown ? 1 : -1);
      if (next >= 0 && next < choices.length) {
        choices[next].requestFocus();
      } else {
        final row = FocusManager.instance.primaryFocus?.context;
        final position = row == null ? null : Scrollable.maybeOf(row)?.position;
        if (position != null) {
          final down = key == LogicalKeyboardKey.arrowDown;
          final destination = down
              ? position.maxScrollExtent
              : position.minScrollExtent;
          if (MediaQuery.disableAnimationsOf(context)) {
            position.jumpTo(destination);
          } else {
            position.animateTo(
              destination,
              duration: settingsMotion(context),
              curve: Curves.easeOut,
            );
          }
        }
      }
    } else if (key != LogicalKeyboardKey.arrowRight) {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Future<bool> authorize() async {
    final provider = session.provider;
    if (provider == null) return false;
    final locks = CategoryLocks.forProvider(provider);
    await locks.load();
    if (!mounted) return false;
    final pin = await showDialog<String>(
      context: themed,
      builder: (_) =>
          LockPasswordDialog(locks: locks, setting: !locks.hasPassword),
    );
    if (!mounted || pin == null || !locks.check(pin)) return false;
    if (locks.needsPinUpgrade) {
      final upgraded = await showDialog<String>(
        context: themed,
        builder: (_) => LockPasswordDialog(
          locks: locks,
          setting: true,
          verifiedCurrent: pin,
        ),
      );
      if (!mounted || upgraded == null || locks.needsPinUpgrade) return false;
    }
    return true;
  }

  Future<void> enter(SettingsCategory category) async {
    if (entering) return;
    entering = true;
    try {
      final guardedProfile = guarded(category)
          ? session.activeProfile?.id
          : null;
      if (guarded(category) &&
          (guardedProfile == null ||
              !await authorize() ||
              session.activeProfile?.id != guardedProfile)) {
        return;
      }
      if (!mounted || !categories(context).contains(category)) return;
      final token = ++generation;
      final needsLoad = {
        SettingsCategory.playback,
        SettingsCategory.subtitles,
        SettingsCategory.live,
      }.contains(category);
      setState(() {
        authorizedProfile = guardedProfile;
        selected = category;
        inContent = true;
        loading = needsLoad;
        failure = null;
      });
      if (needsLoad) {
        final id = scope;
        final prefs = SubtitlePreferences(scope: id);
        switch (category) {
          case SettingsCategory.playback:
            playback = await PlaybackPreferences(id).load();
          case SettingsCategory.subtitles:
            captions = await prefs.loadAppearance();
          case SettingsCategory.live:
            liveChoice = await prefs.loadChoice('live-cc:$id') ?? {};
          default:
            break;
        }
        if (!mounted || token != generation) return;
        setState(() => loading = false);
      }
      focusContent();
    } catch (_) {
      if (mounted) {
        setState(() {
          loading = false;
          failure = 'Could not load these settings. Try again.';
        });
      }
    } finally {
      entering = false;
    }
  }

  Future<void> save(Future<void> Function() action) async {
    try {
      await action();
      if (mounted) setState(() => failure = null);
    } catch (_) {
      if (mounted) {
        setState(
          () => failure = 'Could not save this change. Please try again.',
        );
      }
    }
  }

  Future<void> clearHistory() async {
    final provider = session.provider;
    if (provider == null) return;
    final choice = await settingsChoice(themed, 'Which watch history?', const {
      'all': 'All watch history',
      'movies': 'Movies only',
      'series': 'Series only',
    });
    if (!mounted || choice == null) return;
    if (!await confirmSetting(
          themed,
          'Clear watch history?',
          'Clear ${choice == 'all' ? 'all' : choice} watch history for this profile? Resume positions and recordings are preserved.',
          'Clear history',
        ) ||
        !mounted) {
      return;
    }
    await perform(
      () => WatchHistory.forProvider(
        provider,
      ).clear(type: choice == 'all' ? null : ContentType.values.byName(choice)),
      'Watch history cleared for this account.',
    );
  }

  bool busy = false;
  Future<void> perform(Future<void> Function() action, String success) async {
    if (busy) return;
    busy = true;
    try {
      await action();
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(success)));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not complete this action. Please try again.'),
          ),
        );
      }
    } finally {
      busy = false;
    }
  }

  Future<void> manage(AccountProfile profile) async {
    if (busy || session.loading) return;
    final active = session.activeProfile?.id == profile.id;
    final choice = await settingsChoice(
      themed,
      profile.name,
      {
        if (widget.editProfile != null || active && widget.editAccount != null)
          'edit': 'Edit playlist and profile',
        'remove': 'Remove account',
      },
      description: 'The playlist and profile share one saved account.',
      destructive: 'remove',
    );
    if (!mounted) return;
    if (choice == 'edit') {
      if (widget.editProfile != null) {
        await widget.editProfile!(profile);
      } else {
        await widget.editAccount?.call();
      }
    } else if (choice == 'remove') {
      if (!await confirmSetting(
            themed,
            'Remove ${profile.name}?',
            'Remove this profile and its playlist? This change also applies to devices syncing these categories.',
            'Remove',
          ) ||
          !mounted) {
        return;
      }
      busy = true;
      try {
        await session.removeProfile(profile);
      } finally {
        busy = false;
      }
      if (mounted) focusContent();
    }
  }

  Future<void> clearRecordings() async {
    final provider = session.provider;
    if (provider == null ||
        !await RecordingsLibraryScreen.requestAccess(themed, provider) ||
        !mounted ||
        session.provider != provider) {
      return;
    }
    final store = VideoRecordings.forScope(scope);
    if (store.active.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Stop recording before deleting recordings.'),
        ),
      );
      return;
    }
    if (await confirmSetting(
          themed,
          'Delete all recordings?',
          'Permanently delete all video recordings for this profile? Other profiles are unaffected.',
          'Delete all',
        ) &&
        mounted) {
      await perform(store.deleteAll, 'Recordings deleted for this profile.');
    }
  }

  Future<void> open(Widget page) async {
    await Navigator.of(
      context,
    ).push(SmoothPageRoute<void>(builder: (_) => page));
  }

  Future<void> changePin() async {
    final locks = CategoryLocks.forProvider(session.provider!);
    await showDialog<String>(
      context: themed,
      builder: (_) => LockPasswordDialog(locks: locks, setting: true),
    );
  }

  Widget choice<T>(
    String label,
    T value,
    Map<T, String> values,
    Future<void> Function(T) update, {
    String? detail,
    IconData? icon,
    Widget? leading,
  }) {
    return SettingsRow(
      label,
      value: values[value] ?? value.toString(),
      detail: detail,
      icon: icon,
      leading: leading,
      onTap: () async {
        final result = await settingsChoice(
          themed,
          label,
          values,
          selected: value,
          description: detail,
        );
        if (mounted && result != null && result != value) {
          await save(() => update(result));
        }
      },
    );
  }

  Future<void> playerSetting(String key, Object value) async {
    final prefs = PlaybackPreferences(scope);
    final settings = await prefs.load();
    settings[key] = value;
    await prefs.save(settings);
    playback = settings;
  }

  Future<void> subtitle({double? size, String? color, String? position}) async {
    final next = SubtitleAppearance(
      size: size ?? captions.size,
      color: color ?? captions.color,
      position: position ?? captions.position,
    );
    await SubtitlePreferences(scope: scope).saveAppearance(next);
    captions = next;
  }

  Widget playlist(AccountProfile profile) {
    final current =
        profile.id == session.activeProfile?.id && session.account != null;
    final type =
        session.registry.options[profile.config.providerId] ??
        profile.config.providerId;
    final status = current
        ? 'Connected'
        : profile.config.server.isEmpty
        ? 'Setup required'
        : 'Saved';
    return SettingsRow(
      profile.name,
      id: 'playlist-${profile.id}',
      icon: Icons.playlist_play_rounded,
      detail: '$type  \u00b7  $status',
      value: 'Manage',
      onTap: () => manage(profile),
    );
  }

  List<Widget> sections() {
    final profile = session.activeProfile;
    final provider = session.provider;
    final app = widget.appearance;
    final mode = BrowsingModeSettings.instance;
    switch (selected) {
      case SettingsCategory.general:
        final account = session.account;
        final expires = account?.expiresAt?.toLocal();
        return [
          SettingsGroup('Startup', [
            SettingsRow(
              'Show profile selection on startup',
              icon: Icons.people_outline_rounded,
              detail: session.showProfileSelectionOnStartup
                  ? 'Choose who is watching each time Streamora opens.'
                  : 'Open the last profile when its access settings allow it.',
              toggle: session.showProfileSelectionOnStartup,
              onTap: () async {
                if (kids && !await authorize()) return;
                if (mounted) {
                  await save(
                    () => session.setShowProfileSelection(
                      !session.showProfileSelectionOnStartup,
                    ),
                  );
                }
              },
            ),
          ]),
          if (profile != null && account != null)
            SettingsGroup('Current session', [
              SettingsRow(
                'Playlist',
                icon: Icons.playlist_play_rounded,
                value: profile.name,
                detail: session.registry.options[profile.config.providerId],
              ),
              if (account.status.isNotEmpty)
                SettingsRow(
                  'Account status',
                  icon: Icons.verified_outlined,
                  value: account.status,
                ),
              if (expires != null)
                SettingsRow(
                  'Expires',
                  icon: Icons.event_outlined,
                  value: MaterialLocalizations.of(
                    context,
                  ).formatMediumDate(expires),
                ),
            ]),
        ];
      case SettingsCategory.playlists:
        return [
          SettingsGroup('Saved playlists', [
            for (final p in session.profiles) playlist(p),
            if (session.profiles.isEmpty)
              const SettingsRow('No saved playlists'),
            if (widget.addAccount != null)
              SettingsRow(
                'Add playlist',
                icon: Icons.add_circle_outline,
                detail: session.profiles.length >= 5
                    ? 'Five accounts saved. Remove one to add another.'
                    : 'Create a profile for an M3U or Xtream Codes playlist.',
                onTap: session.profiles.length >= 5 || session.loading
                    ? null
                    : widget.addAccount,
              ),
          ]),
        ];
      case SettingsCategory.profiles:
        return [
          SettingsGroup('Current profile', [
            if (profile != null)
              SettingsRow(
                'Edit current account',
                leading: ProfileAvatar(profile.avatar, size: 40),
                detail: profile.name,
                onTap: widget.editAccount,
              ),
            if (profile != null)
              SettingsRow(
                'Switch account',
                icon: Icons.switch_account_outlined,
                onTap: () async {
                  await widget.switchUser();
                  if (mounted) Navigator.of(context).pop();
                },
              ),
            if (widget.addAccount != null)
              SettingsRow(
                'Add account',
                icon: Icons.person_add_alt_1,
                detail: session.profiles.length >= 5
                    ? 'Five accounts saved. Remove one to add another.'
                    : '${session.profiles.length} of 5 accounts saved',
                onTap: session.profiles.length >= 5 || session.loading
                    ? null
                    : widget.addAccount,
              ),
          ]),
          if (session.profiles.isNotEmpty)
            SettingsGroup('Saved accounts', [
              for (final p in session.profiles)
                SettingsRow(
                  p.name,
                  id: 'profile-${p.id}',
                  leading: ProfileAvatar(p.avatar, size: 34),
                  value: 'Manage',
                  onTap: () => manage(p),
                ),
            ]),
        ];
      case SettingsCategory.appearance:
        return [
          ListenableBuilder(
            listenable: mode,
            builder: (_, _) => SettingsGroup('Browsing', [
              choice(
                'Browsing mode',
                mode.mode,
                const {
                  BrowsingMode.premium: 'Premium',
                  BrowsingMode.lite: 'Lite',
                },
                mode.choose,
                icon: Icons.auto_awesome_outlined,
                detail:
                    'Premium shows full artwork and backdrops. Lite reduces artwork on slower devices.',
              ),
              if (mode.error != null) SettingsRow(mode.error!),
            ]),
          ),
          if (app.preferences.classic)
            SettingsGroup('Classic background', [
              choice(
                'Color',
                app.selected,
                {for (final name in AppAppearance.backgrounds.keys) name: name},
                app.choose,
                leading: Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: app.background,
                    border: Border.all(color: context.skin.mutedText),
                  ),
                ),
              ),
            ]),
          SettingsGroup('Themes & Appearance', [
            SettingsRow(
              'App Theme',
              icon: Icons.palette_outlined,
              value: app.preferences.palette.label,
              onTap: () => Navigator.of(
                themed,
              ).push(MaterialPageRoute<void>(builder: (_) => ThemePicker(app))),
            ),
            SettingsRow(
              'Accent Color',
              icon: Icons.color_lens_outlined,
              value: app.preferences.accent.label,
              onTap: () => pickAccent(themed, app),
            ),
            for (final option in const [
              ('focusStyle', 'Focus Style', Icons.filter_center_focus),
              ('cornerStyle', 'Corner Style', Icons.rounded_corner),
              ('backgroundStyle', 'Background Style', Icons.wallpaper),
              ('animationStyle', 'Animation Style', Icons.animation),
              ('fontSize', 'Font Size', Icons.format_size),
            ])
              choice<String>(
                option.$2,
                app.preferences[option.$1],
                ThemePreferences.options[option.$1]!,
                (v) => app.apply(app.preferences.withValue(option.$1, v)),
                icon: option.$3,
              ),
            SettingsRow(
              'Reset Appearance',
              icon: Icons.restore,
              onTap: () async {
                if (await confirmSetting(
                      themed,
                      'Reset Appearance',
                      "Restore Stremora's default theme and appearance settings? Your playlists, recordings, favorites and other settings will not be affected.",
                      'Reset',
                    ) &&
                    mounted) {
                  await app.apply(const ThemePreferences(), reset: true);
                }
              },
            ),
          ]),
        ];
      case SettingsCategory.playback:
        final autoplay = playback['autoplayNext'] == true;
        return [
          SettingsGroup('Movies and series', [
            SettingsRow(
              'Play next episode automatically',
              toggle: autoplay,
              onTap: () => save(() => playerSetting('autoplayNext', !autoplay)),
            ),
            choice<int>('Seek interval', playback['seek'] ?? 30, {
              for (final s in [10, 20, 30, 60, 120, 180]) s: '$s seconds',
            }, (v) => playerSetting('seek', v)),
            choice<double>(
              'Playback speed',
              (playback['rate'] as num?)?.toDouble() ?? 1,
              {
                for (final r in [.5, .75, 1.0, 1.25, 1.5, 2.0, 3.0, 5.0])
                  r: '$r\u00d7',
              },
              (v) => playerSetting('rate', v),
            ),
            choice<String>('Aspect ratio', playback['ratio'] ?? 'Fill', {
              for (final name in VideoDisplay.ratios) name: name,
            }, (v) => playerSetting('ratio', v)),
          ]),
        ];
      case SettingsCategory.subtitles:
        return [
          SettingsGroup('Subtitle appearance', [
            choice<double>('Size', captions.size, {
              18: 'Small',
              24: 'Medium',
              32: 'Large',
              40: 'Extra large',
            }, (v) => subtitle(size: v)),
            choice<String>('Color', captions.color, {
              for (final c in SubtitleAppearance.colors.keys) c: c,
            }, (v) => subtitle(color: v)),
            choice<String>('Position', captions.position, const {
              'Top': 'Top',
              'Middle': 'Middle',
              'Bottom': 'Bottom',
            }, (v) => subtitle(position: v)),
          ]),
        ];
      case SettingsCategory.live:
        return [
          SettingsGroup('Live playback', [
            choice<String>(
              'Closed captions',
              liveChoice['mode'] ?? 'off',
              {
                'off': 'Off',
                'auto': 'Automatic',
                if (liveChoice['mode'] == 'language')
                  'language':
                      liveChoice['label'] ??
                      liveChoice['language'] ??
                      'Selected track',
              },
              (v) async {
                final next = {'mode': v};
                await SubtitlePreferences(
                  scope: scope,
                ).saveChoice('live-cc:$scope', next);
                liveChoice = next;
              },
              detail:
                  'Applies when a channel carries a supported caption track. Choose a specific track in the live player.',
            ),
          ]),
        ];
      case SettingsCategory.recordings:
        final store = VideoRecordings.forScope(scope);
        return [
          SettingsGroup('Library', [
            SettingsRow(
              'Manage recordings',
              icon: Icons.video_library_outlined,
              onTap: () =>
                  RecordingsLibraryScreen.open(themed, provider!, open),
            ),
            RecordingUsage(store: store),
          ]),
          SettingsGroup('This profile', [
            SettingsRow(
              'Delete all recordings',
              icon: Icons.delete_outline,
              destructive: true,
              onTap: clearRecordings,
            ),
          ]),
        ];
      case SettingsCategory.cloud:
        return const [CloudSyncSettings()];
      case SettingsCategory.parental:
        return [
          SettingsGroup('Security', [
            SettingsRow(
              'Set or change parental PIN',
              icon: Icons.pin_outlined,
              onTap: changePin,
            ),
          ]),
          for (final type in [
            ContentType.live,
            ContentType.series,
            ContentType.movies,
          ])
            SettingsGroup(type.label, [
              SettingsRow(
                'Category PIN protection',
                id: 'categories-${type.name}',
                detail: 'Lock or hide categories',
                onTap: () => open(
                  CategoryLockSettingsScreen(provider: provider!, type: type),
                ),
              ),
              SettingsRow(
                'Title PIN protection',
                id: 'titles-${type.name}',
                detail: 'Lock or hide individual titles',
                onTap: () => open(
                  TitleLockSettingsScreen(provider: provider!, type: type),
                ),
              ),
            ]),
          SettingsGroup('Library', [
            SettingsRow(
              'Recordings',
              icon: Icons.lock_outline,
              onTap: () => open(
                CategoryLockSettingsScreen(
                  provider: provider!,
                  recordingsOnly: true,
                ),
              ),
            ),
          ]),
        ];
      case SettingsCategory.storage:
        return [
          SettingsGroup('Artwork', [
            SettingsRow(
              'Clear image cache',
              icon: Icons.image_outlined,
              destructive: true,
              detail: 'Artwork will download again as you browse.',
              onTap: () async {
                if (await confirmSetting(
                      themed,
                      'Clear image cache?',
                      'Remove cached artwork on this device for all profiles?',
                      'Clear cache',
                    ) &&
                    mounted) {
                  await perform(() async {
                    await ArtworkRepository.instance.emptyCache();
                    PaintingBinding.instance.imageCache.clear();
                  }, 'Image cache cleared.');
                }
              },
            ),
          ]),
          if (provider != null)
            SettingsGroup('This profile', [
              SettingsRow(
                'Clear watch history',
                icon: Icons.history_rounded,
                detail: 'Resume positions and recordings are preserved.',
                destructive: true,
                onTap: clearHistory,
              ),
            ]),
        ];
      case SettingsCategory.about:
        return [
          SettingsGroup('Streamora', [
            FutureBuilder<PackageInfo?>(
              future: aboutInfo,
              builder: (context, state) {
                final info = state.data;
                return SettingsRow(
                  'Streamora',
                  leading: Text(
                    'S',
                    style: TextStyle(
                      color: context.skin.accent,
                      fontSize: 30,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  detail: Platform.operatingSystemVersion,
                  value: info == null
                      ? null
                      : '${info.version}  \u00b7  Build ${info.buildNumber}',
                );
              },
            ),
            SettingsRow(
              'Open-source licenses',
              icon: Icons.description_outlined,
              onTap: () => showLicensePage(
                context: themed,
                applicationName: 'Streamora',
              ),
            ),
          ]),
          SettingsGroup('Credits', [
            SettingsRow(
              'The Movie Database',
              leading: SvgPicture.asset(
                'assets/branding/tmdb.svg',
                width: 60,
                height: 46,
              ),
              detail:
                  'This product uses the TMDB API but is not endorsed or certified by TMDB.',
            ),
            const SettingsRow(
              'TMDB',
              detail:
                  'Movie cast information and photos provided by The Movie Database.\nhttps://www.themoviedb.org',
            ),
            const SettingsRow(
              'OMDb',
              detail:
                  'IMDb and Rotten Tomatoes scores supplied by OMDb when available.\nhttps://www.omdbapi.com\nOMDb data: CC BY-NC 4.0. Streamora is not affiliated with IMDb or Rotten Tomatoes.',
            ),
          ]),
        ];
    }
  }

  Widget panel(bool dual, double scale) {
    final locked =
        guarded(selected) &&
        (!inContent ||
            authorizedProfile == null ||
            authorizedProfile != session.activeProfile?.id);
    return Focus(
      focusNode: content,
      canRequestFocus: false,
      onKeyEvent: remote,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (dual)
            Padding(
              padding: EdgeInsets.only(bottom: 20 * scale),
              child: Text(
                selected.label,
                style: TextStyle(
                  fontSize: 26 * scale,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -.5,
                ),
              ),
            ),
          Expanded(
            child: SingleChildScrollView(
              key: ValueKey(selected),
              primary: false,
              padding: const EdgeInsets.only(bottom: 26),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (loading)
                    const LinearProgressIndicator()
                  else if (locked)
                    SettingsRow(
                      'Unlock ${selected.label}',
                      icon: Icons.lock_outline,
                      onTap: () => enter(selected),
                    )
                  else
                    ...sections(),
                  for (final message in [
                    failure,
                    session.error,
                    widget.appearance.error,
                  ])
                    if (message != null)
                      Padding(
                        padding: const EdgeInsets.all(10),
                        child: Text(
                          message,
                          style: TextStyle(
                            color: context.skin.base(
                              const Color(0xffff999f),
                              context.skin.error,
                            ),
                          ),
                        ),
                      ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: settingsTheme(Theme.of(context)),
    child: ListenableBuilder(
      key: themeKey,
      listenable: Listenable.merge([session, widget.appearance]),
      builder: (context, _) {
        final available = categories(context);
        if (!available.contains(selected)) {
          selected = SettingsCategory.general;
          inContent = false;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) menuNodes[selected]!.requestFocus();
          });
        }
        if (TouchScope.of(context)) return touchSettings(available);
        final scale = settingsScale(context);
        return PopScope(
          canPop: !inContent,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && inContent) returnToMenu();
          },
          child: Scaffold(
            body: SafeArea(
              child: LayoutBuilder(
                builder: (context, box) {
                  final mobile =
                      Theme.of(context).platform == TargetPlatform.android ||
                      Theme.of(context).platform == TargetPlatform.iOS;
                  final dual =
                      box.maxWidth >= 680 &&
                      (!mobile ||
                          tv ||
                          box.maxHeight >= 600 ||
                          (box.maxWidth >= 960 && box.maxHeight >= 520));
                  final padding = dual
                      ? (box.maxWidth * .031).clamp(20.0, 64.0)
                      : 16.0;
                  final gap = dual ? box.maxWidth * .024 : 0.0;
                  final nav = SettingsNavigation(
                    categories: available,
                    selected: selected,
                    nodes: menuNodes,
                    dual: dual,
                    activate: enter,
                  );
                  return Padding(
                    padding: EdgeInsets.fromLTRB(
                      padding,
                      dual ? 10 * scale : 6,
                      padding,
                      dual ? 14 * scale : 6,
                    ),
                    child: Column(
                      children: [
                        SizedBox(
                          height: dual ? 56 * scale : 56,
                          child: Row(
                            children: [
                              ExcludeFocus(
                                child: BackButton(
                                  onPressed: () {
                                    if (inContent) {
                                      returnToMenu();
                                    } else {
                                      Navigator.maybePop(context);
                                    }
                                  },
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  !dual && inContent
                                      ? selected.label
                                      : 'Settings',
                                  style: TextStyle(
                                    fontSize: dual ? 30 * scale : 24,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -.7,
                                  ),
                                ),
                              ),
                              if (session.activeProfile != null && dual) ...[
                                ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxWidth: box.maxWidth * .4,
                                  ),
                                  child: Text(
                                    session.activeProfile!.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: context.skin.dim(0xffaebdd0),
                                      fontSize: 16 * scale,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                ProfileAvatar(
                                  session.activeProfile!.avatar,
                                  size: 32 * scale,
                                ),
                              ],
                            ],
                          ),
                        ),
                        Divider(
                          height: 1,
                          color: context.skin.ink(Colors.white12),
                        ),
                        SizedBox(height: dual ? 16 * scale : 10),
                        Expanded(
                          child: dual
                              ? Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    SizedBox(
                                      width: (box.maxWidth * .235).clamp(
                                        194.0,
                                        340.0,
                                      ),
                                      child: nav,
                                    ),
                                    SizedBox(width: gap * .5),
                                    VerticalDivider(
                                      width: 1,
                                      color: context.skin.ink(Colors.white12),
                                    ),
                                    SizedBox(width: gap * .65),
                                    Expanded(child: panel(true, scale)),
                                  ],
                                )
                              : inContent
                              ? panel(false, scale)
                              : nav,
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        );
      },
    ),
  );
}

class RecordingUsage extends StatefulWidget {
  final VideoRecordings store;
  const RecordingUsage({super.key, required this.store});
  @override
  State<RecordingUsage> createState() => _RecordingUsageState();
}

class _RecordingUsageState extends State<RecordingUsage> {
  late final load = widget.store.load();
  @override
  Widget build(BuildContext context) => FutureBuilder<void>(
    future: load,
    builder: (_, state) {
      if (state.hasError) {
        return const SettingsRow('Recording storage', value: 'Unavailable');
      }
      if (state.connectionState != ConnectionState.done) {
        return const SettingsRow(
          'Recording storage',
          value: 'Calculating\u2026',
        );
      }
      return ListenableBuilder(
        listenable: widget.store,
        builder: (_, _) {
          final items = widget.store.entries;
          final bytes = items.fold<int>(0, (n, item) => n + item.bytes);
          return SettingsRow(
            'Recording storage',
            detail: '${items.length} saved',
            value: bytes >= 1073741824
                ? '${(bytes / 1073741824).toStringAsFixed(2)} GB'
                : '${(bytes / 1048576).toStringAsFixed(1)} MB',
          );
        },
      );
    },
  );
}
