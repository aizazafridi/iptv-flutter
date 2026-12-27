import 'package:iptv_flutter/data/subtitle_preferences.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/application/appearance.dart';
import 'package:iptv_flutter/application/category_locks.dart';
import 'package:iptv_flutter/application/session.dart';
import 'package:iptv_flutter/data/playback_preferences.dart';
import 'package:iptv_flutter/presentation/settings_screen.dart';
import 'package:iptv_flutter/presentation/settings_navigation.dart';
import 'settings_fixture.dart';

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  Future<Session> show(
    WidgetTester t,
    Size size, {
    TargetPlatform platform = TargetPlatform.android,
  }) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final session = settingsSession();
    final appearance = AppAppearance();
    await appearance.activate('settings');
    await t.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: platform),
        home: SettingsScreen(
          session: session,
          appearance: appearance,
          switchUser: () async {},
          editAccount: () async {},
          addAccount: () async {},
        ),
      ),
    );
    await t.pumpAndSettle();
    addTearDown(session.dispose);
    addTearDown(appearance.dispose);
    return session;
  }

  Future<void> key(WidgetTester t, LogicalKeyboardKey key) async {
    await t.sendKeyEvent(key);
    await t.pumpAndSettle();
  }

  String? focused() => FocusManager.instance.primaryFocus?.debugLabel;
  testWidgets(
    'TV focus moves explicitly, remembers rows and preserves other playback values',
    (t) async {
      const prefs = PlaybackPreferences('settings');
      await prefs.save({'seek': 30, 'zoom': 1.5});
      await show(t, const Size(960, 540));
      expect(focused(), 'Settings menu General');
      expect(find.text('Cloud Sync'), findsOneWidget);
      final top = t.getTopLeft(find.byType(SettingsNavigation));
      for (var i = 0; i < 4; i++) {
        await key(t, LogicalKeyboardKey.arrowDown);
      }
      expect(focused(), 'Settings menu Playback');
      expect(find.text('Seek interval'), findsNothing);
      await key(t, LogicalKeyboardKey.arrowRight);
      expect(focused(), 'Play next episode automatically');
      await key(t, LogicalKeyboardKey.arrowDown);
      expect(focused(), 'Seek interval');
      expect(await prefs.load(), {'seek': 30, 'zoom': 1.5});
      await key(t, LogicalKeyboardKey.select);
      expect(focused(), '30 seconds');
      await key(t, LogicalKeyboardKey.arrowDown);
      await key(t, LogicalKeyboardKey.enter);
      expect(focused(), 'Seek interval');
      expect(await prefs.load(), {'seek': 60, 'zoom': 1.5});
      await key(t, LogicalKeyboardKey.arrowLeft);
      expect(focused(), 'Settings menu Playback');
      await key(t, LogicalKeyboardKey.select);
      expect(focused(), 'Seek interval');
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(focused(), 'Settings menu Playback');
      expect(t.getTopLeft(find.byType(SettingsNavigation)), top);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets('mobile opens a single category and restores menu after Back', (
    t,
  ) async {
    final session = await show(t, const Size(360, 740));
    expect(find.text('Show profile selection on startup'), findsNothing);
    await t.tap(find.text('General'));
    await t.pumpAndSettle();
    expect(find.byType(SettingsNavigation), findsNothing);
    await t.tap(find.text('Show profile selection on startup'));
    await t.pumpAndSettle();
    expect(session.showProfileSelectionOnStartup, isFalse);
    expect(
      await session.store.storage.read(key: 'show_profile_selection'),
      'false',
    );
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(focused(), 'Settings menu General');
    await t.tap(find.text('Playlists'));
    await t.pumpAndSettle();
    expect(find.text('Manage'), findsOneWidget);
    expect(find.textContaining('do-not-show'), findsNothing);
    await t.tap(find.text('Manage'));
    await t.pumpAndSettle();
    await t.tap(find.text('Remove account'));
    await t.pumpAndSettle();
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(session.profiles, hasLength(1));
    expect(focused(), 'playlist-settings');
    expect(t.takeException(), isNull);
  });
  testWidgets(
    'TV PIN gate, scrolling, and Back protect parental settings on re-entry',
    (t) async {
      final session = await show(t, const Size(960, 540));
      await CategoryLocks.forProvider(session.provider!).setPassword('123456');
      final menu = find.byType(SettingsNavigation);
      final top = t.getTopLeft(menu);
      await t.tap(find.text('Parental Controls'));
      await t.pumpAndSettle();
      expect(find.text('Set or change parental PIN'), findsNothing);
      await t.enterText(find.byType(TextField), '123456');
      await t.tap(find.text('Unlock'));
      await t.pumpAndSettle();
      for (var i = 0; i < 7; i++) {
        await key(t, LogicalKeyboardKey.arrowDown);
      }
      expect(focused(), 'Recordings');
      expect(
        t.getBottomRight(find.text('Recordings').last).dy,
        lessThanOrEqualTo(540),
      );
      expect(t.getTopLeft(menu), top);
      await key(t, LogicalKeyboardKey.arrowLeft);
      expect(focused(), 'Settings menu Parental Controls');
      expect(find.text('Set or change parental PIN'), findsNothing);
      await key(t, LogicalKeyboardKey.arrowRight);
      expect(find.text('Enter parental PIN'), findsOneWidget);
    },
  );
  testWidgets(
    'Windows uses supported categories and selections are cancelable',
    (t) async {
      await show(t, const Size(1280, 720), platform: TargetPlatform.windows);
      expect(find.text('Cloud Sync'), findsOneWidget);
      await t.tap(find.text('Themes & Appearance'));
      await t.pumpAndSettle();
      await t.tap(find.text('Color'));
      await t.pumpAndSettle();
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(focused(), 'Color');
      expect(
        await const FlutterSecureStorage().read(key: 'app_background:settings'),
        isNull,
      );
    },
  );

  testWidgets(
    'all TV sections have a reachable first action and return to the correct menu item',
    (t) async {
      final session = await show(t, const Size(1920, 1080));
      await CategoryLocks.forProvider(session.provider!).setPassword('123456');
      for (final category in SettingsCategory.values) {
        expect(focused(), 'Settings menu ${category.label}');
        await key(t, LogicalKeyboardKey.arrowRight);
        if (category == SettingsCategory.parental) {
          await t.enterText(find.byType(TextField), '123456');
          await t.tap(find.text('Unlock'));
          await t.pumpAndSettle();
        }
        expect(focused(), isNotNull, reason: category.label);
        expect(
          focused(),
          isNot(startsWith('Settings menu')),
          reason: category.label,
        );
        if (category == SettingsCategory.cloud) {
          expect(find.text('Not connected'), findsOneWidget);
          expect(find.text('Connect to Google Drive'), findsOneWidget);
        }
        await key(t, LogicalKeyboardKey.arrowLeft);
        expect(focused(), 'Settings menu ${category.label}');
        expect(t.takeException(), isNull);
        await key(t, LogicalKeyboardKey.arrowDown);
      }
      expect(focused(), 'Settings menu About');
    },
  );
  testWidgets(
    'subtitle and live caption settings persist through existing repositories',
    (t) async {
      await show(t, const Size(800, 600));
      const prefs = SubtitlePreferences(scope: 'settings');
      await t.tap(find.text('Audio & Subtitles'));
      await t.pumpAndSettle();
      await t.tap(find.text('Size'));
      await t.pumpAndSettle();
      await t.tap(find.text('Large'));
      await t.pumpAndSettle();
      expect((await prefs.loadAppearance()).size, 32);
      await t.tap(find.text('Live TV & EPG'));
      await t.pumpAndSettle();
      await t.tap(find.text('Closed captions'));
      await t.pumpAndSettle();
      await t.tap(find.text('Automatic'));
      await t.pumpAndSettle();
      expect(await prefs.loadChoice('live-cc:settings'), {'mode': 'auto'});
    },
  );
  testWidgets(
    'kids profiles cannot open account or Drive controls without their PIN',
    (t) async {
      final session = await show(t, const Size(960, 540));
      await CategoryLocks.forProvider(session.provider!).setProfilePolicy(
        kids: true,
        requirePin: true,
        allowed: {},
        pin: '123456',
      );
      for (final name in ['Playlists', 'Profiles', 'Cloud Sync']) {
        await t.tap(find.text(name));
        await t.pumpAndSettle();
        expect(find.text('Enter parental PIN'), findsOneWidget);
        expect(find.text('Manage'), findsNothing);
        expect(find.text('Connect to Google Drive'), findsNothing);
        await t.tap(find.text('Cancel'));
        await t.pumpAndSettle();
      }
    },
  );
}
