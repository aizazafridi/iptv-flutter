import 'package:flutter/services.dart';
import 'package:iptv_flutter/playback/video_recording_engine.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:iptv_flutter/core/device/device_classifier.dart';
import 'package:iptv_flutter/presentation/mobile/mobile_live.dart';
import 'package:iptv_flutter/presentation/player_screen.dart';
import 'package:iptv_flutter/domain/models.dart';
import 'vod_player_controls_test.dart' show VodEngine;
import 'tv_guide_screen_test.dart' show GuideProvider;

class RecordingEngine extends VodEngine implements VideoRecordingEngine {
  @override
  Future<void> startVideoRecording(String path) async {}
  @override
  Future<void> stopVideoRecording() async {}
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  for (final live in [true, false]) {
    testWidgets('touch player preserves surface when rotating, live=$live', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final engine = RecordingEngine();
      const platform = MethodChannel('streamora/touch');
      final messenger = tester.binding.defaultBinaryMessenger;
      var pip = false;
      messenger.setMockMethodCallHandler(platform, (call) async {
        if (call.method == 'pip') pip = true;
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(platform, null));
      void checkTimeline() {
        final bar = tester.getRect(find.byType(Slider));
        expect(
          bar.top,
          greaterThan(tester.getRect(find.byIcon(Icons.fast_forward)).bottom),
        );
        expect(bar.height, lessThanOrEqualTo(56));
      }

      await tester.pumpWidget(
        MaterialApp(
          home: TouchScope(
            child: PlayerScreen(
              source: PlaybackSource(
                uri: Uri.parse('https://example.com/test'),
                title: 'Testing',
                isLive: live,
              ),
              liveTvMode: live,
              provider: live ? GuideProvider() : null,
              item: live
                  ? const ContentItem(
                      id: '1',
                      name: 'Channel Alpha',
                      type: ContentType.live,
                    )
                  : null,
              engineFactory: () => engine,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('More'), findsOneWidget);
      expect(
        find.byTooltip('Picture in picture').hitTestable(),
        findsOneWidget,
      );
      if (live) {
        for (final action in ['Record', 'TV Guide']) {
          expect(find.byTooltip(action).hitTestable(), findsOneWidget);
        }
        await tester.tap(find.byTooltip('TV Guide'));
        await tester.pumpAndSettle();
        expect(
          tester.widget<MobileLive>(find.byType(MobileLive)).guide,
          isTrue,
        );
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      } else {
        checkTimeline();
        tester.view.physicalSize = const Size(360, 780);
        tester.view.padding = const FakeViewPadding(top: 32, bottom: 24);
        addTearDown(tester.view.resetPadding);
        await tester.pumpAndSettle();
        checkTimeline();
        expect(
          tester.getBottomLeft(find.byType(Slider)).dy,
          lessThanOrEqualTo(756),
        );
        tester.view.resetPadding();
      }
      await tester.tapAt(const Offset(30, 180));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.byTooltip('More'), findsNothing);
      await tester.tapAt(const Offset(30, 180));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(640, 320);
      await tester.pumpAndSettle();
      for (final size in const [
        Size(800, 1280),
        Size(1280, 800),
        Size(600, 960),
        Size(1366, 1024),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        if (live) {
          expect(find.byType(MobileLive), findsOneWidget);
          await tester.tap(find.byTooltip('Fullscreen'));
          await tester.pumpAndSettle();
          expect(find.byType(MobileLive), findsNothing);
          await tester.tap(find.byTooltip('Fullscreen'));
          await tester.pumpAndSettle();
        } else {
          checkTimeline();
        }
        expect(tester.takeException(), isNull, reason: '$size');
      }
      tester.view.physicalSize = const Size(640, 320);
      await tester.pumpAndSettle();
      expect(engine.surfaces, 1);
      expect(engine.opens, 1);
      expect(find.byType(NavigationBar), findsNothing);
      if (!live) checkTimeline();
      await tester.tap(find.byTooltip('Picture in picture'));
      await tester.pumpAndSettle();
      expect(pip, isTrue);
      await tester.tapAt(const Offset(35, 100));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      expect(find.text('Subtitles'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }
  testWidgets('touch channels filter by name', (tester) async {
    final provider = GuideProvider();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MobileLive(provider: provider, tune: (_) async {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'beta');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('Channel Beta'), findsOneWidget);
    expect(find.text('Channel Alpha'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    provider.dispose();
  });
}
