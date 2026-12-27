import 'dart:io';
import 'package:iptv_flutter/presentation/recordings_library_screen.dart';
import 'parental_recording_controls_test.dart' show MemoryRecordings;
import 'package:iptv_flutter/application/watch_history.dart';
import 'package:iptv_flutter/data/video_recordings.dart';
import 'package:iptv_flutter/domain/models.dart';
import 'package:iptv_flutter/presentation/player_screen.dart';
import 'recordings_test.dart' show UiRecordingStore, FileEngine;
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/application/appearance.dart';
import 'package:iptv_flutter/application/theme_preferences.dart';
import 'package:iptv_flutter/core/device/device_classifier.dart';
import 'package:iptv_flutter/presentation/mobile/mobile_live.dart';
import 'package:iptv_flutter/presentation/mobile/mobile_layout.dart';
import 'package:iptv_flutter/presentation/settings_screen.dart';
import 'package:iptv_flutter/presentation/stremora_theme.dart';
import 'settings_fixture.dart';
import 'tv_guide_screen_test.dart' show GuideProvider;

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  void tablet(WidgetTester tester) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets(
    'Recording stays active with one player during tablet rotation and split screen',
    (tester) async {
      tablet(tester);
      final root = Directory.systemTemp.createTempSync('tablet-recording-');
      addTearDown(() => root.deleteSync(recursive: true));
      final store = UiRecordingStore(root);
      VideoRecordings.attach(store.scope, store);
      var instances = 0;
      final provider = GuideProvider();
      await tester.pumpWidget(
        MaterialApp(
          home: TouchScope(
            child: PlayerScreen(
              source: PlaybackSource(
                uri: Uri.parse('https://example.com/live'),
                title: 'News',
                isLive: true,
              ),
              item: const ContentItem(
                id: '1',
                name: 'News',
                type: ContentType.live,
              ),
              history: WatchHistory(store.scope),
              provider: provider,
              liveTvMode: true,
              engineFactory: () {
                instances++;
                return FileEngine();
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Beta');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byTooltip('Record'));
      await tester.pumpAndSettle();
      for (final size in const [
        Size(800, 1280),
        Size(480, 800),
        Size(1280, 800),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(find.byTooltip('Stop recording'), findsOneWidget);
        if (size.width >= 600) {
          expect(find.text('Beta'), findsOneWidget);
          expect(find.text('Channel Beta'), findsOneWidget);
        }
        expect(instances, 1);
        expect(store.active, isNotEmpty);
      }
      await tester.tap(find.byTooltip('Stop recording'));
      await tester.pumpAndSettle();
      expect(store.entries.single.title, 'News');
      await tester.pumpWidget(const SizedBox());
      provider.dispose();
    },
  );
  testWidgets(
    'Touch recording library keeps its filter through resize with a missing preview',
    (tester) async {
      tablet(tester);
      final provider = GuideProvider();
      final store = MemoryRecordings(WatchHistory.forProvider(provider).scope);
      VideoRecordings.attach(store.scope, store);
      const name =
          'A long recording title without artwork from the international channel';
      store.entries = [
        VideoRecording(
          id: '1',
          item: const ContentItem(
            id: 'stream',
            name: name,
            type: ContentType.live,
          ),
          title: name,
          created: DateTime(2026, 12, 1),
          durationMs: 60000,
          bytes: 1024,
        ),
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: TouchScope(child: RecordingsLibraryScreen(provider: provider)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'international');
      await tester.pump(const Duration(milliseconds: 400));
      for (final size in const [
        Size(600, 960),
        Size(390, 844),
        Size(1366, 1024),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(find.text('international'), findsOneWidget);
        expect(find.byTooltip('Recording options'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox());
      provider.dispose();
    },
  );
  testWidgets(
    'Touch settings retain the selected pane across split screen',
    (tester) async {
      tablet(tester);
      final session = settingsSession();
      final appearance = AppAppearance();
      await appearance.activate('settings');
      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) =>
              TouchScope(child: TouchOverlays(child: child!)),
          home: SettingsScreen(
            session: session,
            appearance: appearance,
            switchUser: () async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Playback'));
      await tester.pumpAndSettle();
      for (final size in const [
        Size(1024, 1366),
        Size(480, 800),
        Size(840, 720),
        Size(1366, 1024),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(find.text('Seek interval'), findsOneWidget);
        expect(
          find.text('General'),
          size.width >= 840 ? findsOneWidget : findsNothing,
        );
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox());
      session.dispose();
      appearance.dispose();
    },
    variant: TargetPlatformVariant(<TargetPlatform>{
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );
  testWidgets(
    'Tablet guide timeline stays synced across themes and scale changes',
    (tester) async {
      tablet(tester);
      final provider = GuideProvider();
      final guide = MobileLive(
        provider: provider,
        guide: true,
        tune: (_) async {},
      );
      for (final palette in AppPalette.values) {
        await tester.pumpWidget(
          MaterialApp(
            theme: StremoraTheme(
              ThemePreferences(palette: palette),
            ).apply(ThemeData.dark()),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(1.6)),
              child: TouchOverlays(child: child!),
            ),
            home: Scaffold(body: guide),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Channels'), findsOneWidget);
        expect(tester.takeException(), isNull, reason: palette.name);
      }
      final tracks = find.byWidgetPredicate(
        (w) =>
            w is SingleChildScrollView &&
            w.scrollDirection == Axis.horizontal &&
            w.controller != null,
      );
      expect(tracks, findsNWidgets(3));
      await tester.drag(tracks.first, const Offset(-200, 0));
      await tester.pumpAndSettle();
      final offsets = tester
          .widgetList<SingleChildScrollView>(tracks)
          .map((w) => w.controller!.offset);
      expect(offsets.last, closeTo(offsets.first, 1));
      await tester.pumpWidget(const SizedBox());
      provider.dispose();
    },
  );
}
