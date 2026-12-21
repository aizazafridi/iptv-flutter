import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/application/appearance.dart';
import 'package:iptv_flutter/application/theme_preferences.dart';
import 'package:iptv_flutter/cloud/local_sync_adapter.dart';
import 'package:iptv_flutter/cloud/sync_categories.dart';
import 'package:iptv_flutter/domain/models.dart';
import 'package:iptv_flutter/presentation/catalog_background.dart';
import 'package:iptv_flutter/presentation/player_screen.dart';
import 'package:iptv_flutter/presentation/series_catalog_screen.dart';
import 'package:iptv_flutter/presentation/settings_screen.dart';
import 'package:iptv_flutter/presentation/stremora_theme.dart';
import 'package:iptv_flutter/presentation/theme_picker.dart';
import 'settings_fixture.dart';
import 'cloud_sync_test.dart' show profile, first;
import 'guide_player_stability_test.dart' show StableEngine;
import 'series_catalog_screen_test.dart' show CatalogProvider;

void main() {
  testWidgets(
    'ambient samples only the painted image and clears it on fallback',
    (tester) async {
      final boundary = GlobalKey();
      final ambient = AmbientArtwork();
      final prefs = const ThemePreferences().withValue(
        'backgroundStyle',
        'ambient',
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: StremoraTheme(prefs).apply(ThemeData.dark()),
          home: CatalogBackground(
            ambient: ambient,
            child: Center(
              child: SizedBox(
                width: 480,
                height: 270,
                child: RepaintBoundary(
                  key: boundary,
                  child: const ColoredBox(color: Colors.blue),
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.byType(RawImage), findsNothing);
      final box = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(boundary),
      );
      await tester.runAsync(() => ambient.sample(box));
      await tester.pumpAndSettle();
      // The 48px capture is resampled to 64px by blurredThumbnail.
      expect(ambient.value?.width, 64);
      expect(ambient.value?.height, 36);
      expect(find.byType(RawImage), findsOneWidget);
      ambient.clear();
      await tester.pumpAndSettle();
      expect(find.byType(RawImage), findsNothing);
      await tester.pumpWidget(const SizedBox());
      ambient.dispose();
    },
  );
  for (final player in [true, false]) {
    testWidgets(
      'switch all themes without reopening ${player ? 'player' : 'catalog'}',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final provider = CatalogProvider();
        final engine = StableEngine();
        final screen = player
            ? PlayerScreen(
                source: PlaybackSource(
                  uri: Uri.parse('https://example.com/film'),
                  title: 'Movie',
                  isLive: false,
                ),
                engineFactory: () => engine,
              )
            : SeriesCatalogScreen(
                provider: provider,
                onNavigation: () {},
                onSettings: () {},
              );
        for (final palette in AppPalette.values) {
          final style = ThemePreferences.options['focusStyle']!.keys.elementAt(
            palette.index % 5,
          );
          final prefs = ThemePreferences(palette: palette)
              .withValue('focusStyle', style)
              .withValue('cornerStyle', 'rounded')
              .withValue('animationStyle', 'off');
          await tester.pumpWidget(
            MaterialApp(
              theme: StremoraTheme(prefs).apply(ThemeData.dark()),
              themeAnimationDuration: Duration.zero,
              home: screen,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const AppTextScaler(TextScaler.noScaling, 1.1),
                  disableAnimations: true,
                ),
                child: child!,
              ),
            ),
          );
          await tester.pumpAndSettle();
          if (player) {
            expect(engine.surfaces, 1);
            expect(engine.opens, 1);
          } else {
            expect(provider.allCalls, 1);
            expect(provider.categoryCalls, 1);
            final poster = tester.widget<SeriesPosterCard>(
              find.byType(SeriesPosterCard).first,
            );
            expect(poster.layout?.columns, 6);
            expect(poster.layout?.posterRatio, 2 / 3);
          }
          expect(tester.takeException(), isNull);
        }
        await tester.pumpWidget(const SizedBox());
        provider.dispose();
      },
    );
  }

  const storage = FlutterSecureStorage();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  test('nine themes and all accent combinations have contrasting controls', () {
    expect(AppPalette.values.length, 9);
    expect(Accent.values.length, 12);
    for (final palette in AppPalette.values) {
      for (final accent in Accent.values) {
        final t = StremoraTheme(
          ThemePreferences(palette: palette, accent: accent),
        );
        expect(contrast(t.text, t.background), greaterThanOrEqualTo(4.5));
        expect(contrast(t.secondary, t.surface), greaterThanOrEqualTo(4.5));
        expect(contrast(t.onAccent, t.accent), greaterThanOrEqualTo(4.5));
        expect(contrast(t.label, t.surface), greaterThanOrEqualTo(4.5));
        expect(contrast(t.focusBorder, t.background), greaterThanOrEqualTo(3));
        expect(contrast(t.focusBorder, t.surface), greaterThanOrEqualTo(3));
        expect(
          t.apply(ThemeData.dark()).brightness,
          t.light ? Brightness.light : Brightness.dark,
        );
      }
    }
  });
  test('unknown themes and invalid styles fall back safely', () {
    for (final raw in [
      null,
      42,
      {},
      {'schemaVersion': 1, 'themeId': 'future'},
      {'schemaVersion': 2, 'themeId': 'arctic_light'},
    ]) {
      expect(ThemePreferences.decode(raw).palette, AppPalette.classic);
    }
    expect(
      ThemePreferences.decode({
        'schemaVersion': 1,
        'themeId': 'ocean_blue',
        'cornerStyle': 'weird',
        'fontSize': 5,
      })['fontSize'],
      'standard',
    );
  });
  test(
    'appearance is profile scoped, portable and resets independently',
    () async {
      final app = AppAppearance();
      await storage.write(
        key: 'iptv_profiles',
        value: jsonEncode([profile(first)]),
      );
      await storage.write(key: 'last_selected_profile', value: first);
      await app.activate(first);
      await app.setCards(ContentType.movies, true);
      final prefs =
          const ThemePreferences(palette: AppPalette.royal, accent: Accent.gold)
              .withValue('focusStyle', 'glow')
              .withValue('cornerStyle', 'sharp')
              .withValue('backgroundStyle', 'ambient')
              .withValue('animationStyle', 'off')
              .withValue('fontSize', 'large');
      await app.apply(prefs);
      final restored = AppAppearance();
      await restored.restoreStartup();
      expect(restored.preferences.toJson(), prefs.toJson());
      final adapter = LocalSyncAdapter(storage);
      final values = await adapter.read();
      expect(
        SyncSelection().export(values)['appearance:$first'],
        prefs.toJson(),
      );
      expect(
        SyncSelection({
          SyncCategory.history,
        }).export(values).containsKey('appearance:$first'),
        isFalse,
      );
      await adapter.apply({
        ...values,
        'appearance:$first': {
          ...prefs.toJson(),
          'themeId': 'arctic_light',
          'fontSize': 'bad',
        },
      }, values);
      await restored.activate(first);
      expect(restored.preferences.palette, AppPalette.arctic);
      expect(restored.preferences['fontSize'], 'standard');
      await restored.activate('other');
      expect(restored.preferences.palette, AppPalette.classic);
      await restored.activate(first);
      await restored.apply(const ThemePreferences(), reset: true);
      await app.activate(first);
      expect(app.preferences.toJson(), const ThemePreferences().toJson());
      expect(app.usesCards(ContentType.movies), isTrue);
      expect(StremoraTheme(prefs).motion(145), Duration.zero);
      expect(StremoraTheme(prefs).radius(14), 1);
      app.dispose();
      restored.dispose();
    },
  );
  for (final height in [720.0, 1080.0, 2160.0]) {
    testWidgets(
      'remote preview, cancel, apply, accent and reset at ${height}p',
      (t) async {
        t.view.physicalSize = Size(height * 16 / 9, height);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final session = settingsSession(), app = AppAppearance();
        await app.activate('settings');
        final settings = SettingsScreen(
          session: session,
          appearance: app,
          switchUser: () async {},
          editAccount: () async {},
          addAccount: () async {},
        );
        await t.pumpWidget(
          ListenableBuilder(
            listenable: app,
            builder: (context, _) => MaterialApp(
              theme: StremoraTheme(app.preferences).apply(
                ThemeData.dark().copyWith(platform: TargetPlatform.android),
              ),
              themeAnimationDuration: Duration.zero,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(1.1)),
                child: child!,
              ),
              home: settings,
            ),
          ),
        );
        await t.pumpAndSettle();
        Future<void> tap(String text) async {
          final target = find.text(text).last;
          await t.ensureVisible(target);
          await t.pumpAndSettle();
          await t.tap(target);
          await t.pumpAndSettle();
        }

        Future<void> key(LogicalKeyboardKey key) async {
          await t.sendKeyEvent(key);
          await t.pumpAndSettle();
        }

        await tap('Themes & Appearance');
        await tap('App Theme');
        expect(find.byType(ThemePicker), findsOneWidget);
        await key(LogicalKeyboardKey.arrowRight);
        expect(find.text('Midnight Black'), findsNWidgets(2));
        expect(await storage.read(key: 'appearance:settings'), isNull);
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
        expect(app.preferences.palette, AppPalette.classic);
        await tap('App Theme');
        for (var i = 1; i < 9; i++) {
          await key(LogicalKeyboardKey.arrowRight);
          expect(
            FocusManager.instance.primaryFocus?.debugLabel,
            AppPalette.values[i].label,
          );
        }
        await key(LogicalKeyboardKey.arrowLeft);
        await key(LogicalKeyboardKey.enter);
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'Apply Theme');
        await key(LogicalKeyboardKey.enter);
        expect(app.preferences.palette, AppPalette.arctic);
        expect(
          find.textContaining('Current theme · Arctic Light'),
          findsOneWidget,
        );
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
        await tap('Accent Color');
        await tap('White');
        expect(app.preferences.accent, Accent.white);
        await tap('Focus Style');
        await tap('Glow');
        expect(app.preferences['focusStyle'], 'glow');
        await tap('Reset Appearance');
        await tap('Cancel');
        expect(app.preferences.palette, AppPalette.arctic);
        await tap('Reset Appearance');
        await tap('Reset');
        expect(app.preferences.toJson(), const ThemePreferences().toJson());
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
        session.dispose();
        app.dispose();
      },
    );
  }
}
