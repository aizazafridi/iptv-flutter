import 'cloud/sync_config.dart';
import 'presentation/mobile/mobile_layout.dart';
import 'core/device/device_classifier.dart';
import 'presentation/stremora_theme.dart';
import 'cloud/cloud_sync.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'presentation/companion_route_observer.dart';
import 'data/artwork_repository.dart';
import 'application/browsing_mode.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'application/provider_registry.dart';
import 'application/session.dart';
import 'application/appearance.dart';
import 'data/credential_store.dart';
import 'data/video_recordings.dart';
import 'presentation/home_screen.dart';
import 'presentation/focus_tooltips.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final presentation = await DeviceClassifier.initialize();
  MediaKit.ensureInitialized();
  ArtworkMetrics.install();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'Roboto',
    ], await rootBundle.loadString('assets/fonts/OFL.txt'));
  });
  FocusManager.instance.highlightStrategy = presentation == Presentation.touch
      ? FocusHighlightStrategy.automatic
      : FocusHighlightStrategy.alwaysTraditional;
  if (supportsDriveSync(defaultTargetPlatform)) {
    try {
      await CloudSync.instance.local.recover();
    } catch (_) {
      /* Initialization reports recovery errors. */
    }
  }
  await BrowsingModeSettings.instance.load();
  final appearance = AppAppearance();
  await appearance.restoreStartup();
  runApp(StreamlaneApp(initial: appearance, presentation: presentation));
}

class StreamlaneApp extends StatefulWidget {
  final AppAppearance? initial;
  final Presentation presentation;
  const StreamlaneApp({
    super.key,
    this.initial,
    this.presentation = Presentation.desktop,
  });
  @override
  State<StreamlaneApp> createState() => _StreamlaneAppState();
}

class _StreamlaneAppState extends State<StreamlaneApp> {
  final companionRoutes = CompanionRouteObserver();
  late final appearance = widget.initial ?? AppAppearance();
  late final Session session = Session(
    ProviderRegistry(),
    const CredentialStore(),
    appearance: appearance,
  );
  @override
  void initState() {
    super.initState();
    session.initialize().then((_) {
      if (!mounted || !supportsDriveSync(defaultTargetPlatform)) return;
      VideoRecordings.migrateLibraries().catchError((Object _) {
        // Opening the library will retry if storage is temporarily unavailable.
      });
      final sync = CloudSync.instance;
      if (defaultTargetPlatform == TargetPlatform.android) sync.enableJobs();
      sync.onApplied = () async {
        final wasActive = session.activeProfile != null;
        await session.reloadSyncedData(sync.local.changedKeys);
        if (mounted && wasActive && session.activeProfile == null) {
          companionRoutes.navigator?.popUntil((route) => route.isFirst);
        }
      };
      sync.observeNetwork(
        Connectivity().onConnectivityChanged.map(
          (networks) => networks.any((n) => n != ConnectivityResult.none),
        ),
      );
      sync.initialize();
    });
  }

  @override
  void dispose() {
    session.dispose();
    appearance.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: appearance,
    builder: (context, _) {
      final prefs = appearance.preferences;
      final skin = StremoraTheme(
        prefs,
        reduced:
            MediaQuery.maybeOf(context)?.disableAnimations ??
            WidgetsBinding
                .instance
                .platformDispatcher
                .accessibilityFeatures
                .disableAnimations,
      );
      return MaterialApp(
        themeAnimationDuration: Duration.zero,
        title: 'Streamora',
        navigatorObservers: [companionRoutes],
        builder: (context, child) {
          final media = MediaQuery.of(context);
          return MediaQuery(
            data: media.copyWith(
              disableAnimations: media.disableAnimations || prefs.off,
              textScaler: prefs.fontScale == 1
                  ? media.textScaler
                  : AppTextScaler(media.textScaler, prefs.fontScale),
            ),
            child: widget.presentation == Presentation.touch
                ? TouchScope(
                    child: TouchOverlays(
                      child: child ?? const SizedBox.shrink(),
                    ),
                  )
                : FocusTooltips(child: child ?? const SizedBox.shrink()),
          );
        },
        shortcuts: widget.presentation == Presentation.touch
            ? null
            : <ShortcutActivator, Intent>{
                ...WidgetsApp.defaultShortcuts,
                const SingleActivator(LogicalKeyboardKey.select):
                    const ActivateIntent(),
                const SingleActivator(LogicalKeyboardKey.enter):
                    const ActivateIntent(),
              },
        debugShowCheckedModeBanner: false,
        theme: skin.apply(
          ThemeData(
            fontFamily: 'Roboto',
            useMaterial3: true,
            brightness: appearance.brightness,
            scaffoldBackgroundColor: appearance.background,
            colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xff9970ed),
              brightness: appearance.brightness,
            ),
            appBarTheme: AppBarTheme(
              backgroundColor: appearance.background,
              centerTitle: false,
            ),
            inputDecorationTheme: InputDecorationTheme(
              filled: true,
              fillColor: appearance.brightness == Brightness.dark
                  ? const Color(0xff1b1a2b)
                  : const Color(0xffe6e3ef),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            iconButtonTheme: IconButtonThemeData(
              style: ButtonStyle(
                backgroundColor: WidgetStateProperty.resolveWith(
                  (states) => states.contains(WidgetState.focused)
                      ? const Color(0xff7959bd)
                      : null,
                ),
                foregroundColor: WidgetStateProperty.resolveWith(
                  (states) => states.contains(WidgetState.focused)
                      ? Colors.white
                      : null,
                ),
                side: WidgetStateProperty.resolveWith(
                  (states) => states.contains(WidgetState.focused)
                      ? const BorderSide(color: Colors.white, width: 2)
                      : BorderSide.none,
                ),
              ),
            ),
            filledButtonTheme: FilledButtonThemeData(
              style:
                  FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 16,
                    ),
                    side: const BorderSide(color: Colors.white54),
                  ).copyWith(
                    animationDuration: const Duration(milliseconds: 240),
                    backgroundColor: WidgetStateProperty.resolveWith(
                      (states) => states.contains(WidgetState.focused)
                          ? const Color(0xff7959bd)
                          : null,
                    ),
                    side: WidgetStateProperty.resolveWith(
                      (states) => states.contains(WidgetState.focused)
                          ? const BorderSide(color: Colors.white, width: 3)
                          : const BorderSide(color: Colors.white24),
                    ),
                  ),
            ),
          ),
        ),
        home: HomeScreen(session: session, appearance: appearance),
      );
    },
  );
}
