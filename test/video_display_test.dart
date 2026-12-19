import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:iptv_flutter/application/watch_history.dart';
import 'package:iptv_flutter/data/playback_preferences.dart';
import 'package:iptv_flutter/domain/models.dart';
import 'package:iptv_flutter/presentation/player_screen.dart';
import 'player_back_control_test.dart' show DisplayPlayer;
import 'widget_test.dart' show FakeProvider;
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/playback/video_display.dart';
import 'package:iptv_flutter/presentation/video_display_dialog.dart';

class DisplayEngine implements VideoDisplayEngine {
  @override
  VideoDisplay videoDisplay = const VideoDisplay();
  @override
  void setVideoDisplay(VideoDisplay display) {
    videoDisplay = display;
  }
}

void main() {
  testWidgets('viewport resizes in one frame and keeps the video mounted', (
    tester,
  ) async {
    const key = ValueKey('texture');
    const texture = SizedBox.expand(key: key);
    Future<void> show(String ratio) => tester.pumpWidget(
      VideoViewport(
        display: VideoDisplay(ratio: ratio),
        videoSize: const Size(1920, 1080),
        child: texture,
      ),
    );
    Size painted() {
      final box = tester.renderObject<RenderBox>(find.byKey(key));
      return MatrixUtils.transformRect(
        box.getTransformTo(null),
        Offset.zero & box.size,
      ).size;
    }

    await show('Original');
    final element = tester.element(find.byKey(key));
    expect(painted(), const Size(800, 450));
    await show('4:3');
    expect(painted(), const Size(800, 600));
    await show('21:9');
    expect(painted().height, closeTo(800 * 9 / 21, .01));
    await show('Stretch');
    expect(painted(), const Size(800, 600));
    await show('Fill');
    expect(painted().width, greaterThan(800));
    await show('16:9');
    expect(painted(), const Size(800, 450));
    expect(tester.element(find.byKey(key)), same(element));
  });

  testWidgets('live defaults to widescreen and saves independently of movies', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    final provider = FakeProvider();
    final prefs = PlaybackPreferences(WatchHistory.forProvider(provider).scope);
    await prefs.save({'ratio': '21:9', 'rate': 1.5});
    Future<DisplayPlayer> open(bool live) async {
      final engine = DisplayPlayer();
      await tester.pumpWidget(
        MaterialApp(
          home: PlayerScreen(
            key: UniqueKey(),
            source: PlaybackSource(
              uri: Uri.parse('https://example.com/video'),
              title: 'Title',
              isLive: live,
            ),
            liveTvMode: live,
            provider: provider,
            engineFactory: () => engine,
          ),
        ),
      );
      await tester.pumpAndSettle();
      return engine;
    }

    final live = await open(true);
    expect(live.videoDisplay.ratio, '16:9');
    await tester.tapAt(const Offset(400, 300));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.picture_in_picture_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.text('4:3'));
    await tester.pumpAndSettle();
    expect(live.videoDisplay.ratio, '4:3');
    expect((await prefs.load())['rate'], 1.5);
    expect((await open(false)).videoDisplay.ratio, '21:9');
    expect((await open(true)).videoDisplay.ratio, '4:3');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('aspect ratio applies selected dimensions', (tester) async {
    final engine = DisplayEngine();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: VideoDisplayDialog(engine: engine)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('16:9'));
    await tester.pumpAndSettle();
    expect(engine.videoDisplay.aspectRatio, 16 / 9);
  });
  testWidgets('zoom in, out and reset apply to video', (tester) async {
    final engine = DisplayEngine();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: VideoDisplayDialog(engine: engine, zoom: true)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Zoom in'));
    await tester.pumpAndSettle();
    expect(engine.videoDisplay.zoom, closeTo(1.1, 0.001));
    await tester.tap(find.byTooltip('Move right'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Move up'));
    await tester.pumpAndSettle();
    expect(engine.videoDisplay.pan, const Offset(-0.05, 0.05));
    expect(engine.videoDisplay.zoom, closeTo(1.1, 0.001));
    await tester.tap(find.byTooltip('Center video'));
    await tester.pumpAndSettle();
    expect(engine.videoDisplay.pan, Offset.zero);
    await tester.tap(find.byTooltip('Zoom out'));
    await tester.pumpAndSettle();
    expect(engine.videoDisplay.zoom, closeTo(1, 0.001));
    await tester.tap(find.byTooltip('Zoom in'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reset zoom'));
    await tester.pumpAndSettle();
    expect(engine.videoDisplay.zoom, 1);
  });
}
