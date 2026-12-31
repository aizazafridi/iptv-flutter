import 'dart:async';
import 'dart:io';
import 'package:device_preview/device_preview.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:iptv_flutter/application/watch_history.dart';
import 'package:iptv_flutter/application/my_list.dart';
import 'package:iptv_flutter/application/appearance.dart';
import 'package:iptv_flutter/application/session.dart';
import 'package:iptv_flutter/application/provider_registry.dart';
import 'package:iptv_flutter/data/credential_store.dart';
import 'package:iptv_flutter/presentation/home_screen.dart';
import 'package:iptv_flutter/core/device/device_classifier.dart';
import 'package:iptv_flutter/core/device/windows_preview.dart';
import 'package:iptv_flutter/data/video_recordings.dart';
import 'package:iptv_flutter/domain/models.dart';
import 'package:iptv_flutter/presentation/mobile/mobile_live.dart';
import 'package:iptv_flutter/presentation/player_screen.dart';
import 'recordings_test.dart' show FileEngine, UiRecordingStore;
import 'tv_guide_screen_test.dart' show CategoryGuideProvider;

class _Provider extends CategoryGuideProvider {
  @override
  Set<ContentType> get supportedTypes => {ContentType.live};
  bool fail = false, empty = false, offline = false;
  int calls = 0, count = 2;
  Completer<List<EpgProgramme>>? pending;
  static const long =
      'International News Network • Canada (English) 4K HD Channel East';
  @override
  Future<List<ContentItem>> getAllItems(ContentType type) async => [
    ...await super.getAllItems(type),
    for (int i = 2; i < count; i++)
      ContentItem(id: 'extra$i', name: '$long $i', type: type),
  ];
  @override
  Future<List<ContentItem>> getItems(Category category) async =>
      (await getAllItems(
        category.type,
      )).where((c) => c.categoryId == category.id).toList();
  @override
  Future<List<EpgProgramme>> getEpg(ContentItem channel) async {
    calls++;
    if (offline) throw StateError('offline');
    if (pending != null) return pending!.future;
    if (empty || channel.id != '1') return [];
    return super.getEpg(channel);
  }

  @override
  Future<PlaybackSource> resolvePlayback(
    ContentItem item, {
    Episode? episode,
  }) async {
    if (fail) throw StateError('offline');
    return PlaybackSource(
      uri: Uri.parse('https://example.com/${item.id}'),
      title: item.name,
      isLive: true,
    );
  }
}

class _Engine extends FileEngine {
  int opens = 0;
  final events = StreamController<bool>();
  @override
  Stream<bool> get playing => events.stream;
  @override
  Future<void> dispose() async {
    await events.close();
  }

  @override
  Future<void> open(PlaybackSource source) async {
    opens++;
    events.add(true);
  }
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  void size(WidgetTester t, Size s) {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = s;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
  }

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.tap(f.first);
    await t.pumpAndSettle();
  }

  Widget app(
    _Provider provider, {
    double scale = 1,
    _Engine? engine,
    bool guide = false,
  }) => MaterialApp(
    builder: (context, child) => TouchScope(
      child: MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
    ),
    home: TabletLive(
      provider: provider,
      guide: guide,
      engineFactory: () => engine ?? _Engine(),
    ),
  );
  testWidgets('Dashboard opens the tablet workspace only at tablet sizes', (
    t,
  ) async {
    size(t, const Size(820, 1180));
    final session = Session(ProviderRegistry(), const CredentialStore())
      ..provider = _Provider()
      ..account = const Account('demo', 'Active', null)
      ..loading = false;
    await t.pumpWidget(
      MaterialApp(
        builder: (_, child) => TouchScope(child: child!),
        home: HomeScreen(session: session, appearance: AppAppearance()),
      ),
    );
    await t.pumpAndSettle();
    await tap(t, find.byTooltip('Live TV'));
    expect(find.byType(TabletLive), findsOneWidget);
    expect(find.text('Watch TV'), findsOneWidget);
    await tap(t, find.byType(BackButton));
    t.view.physicalSize = const Size(390, 844);
    await t.pumpAndSettle();
    await tap(t, find.text('Live TV'));
    expect(find.byType(MobileLive), findsOneWidget);
    expect(find.byType(TabletLive), findsNothing);
    await t.pumpWidget(const SizedBox());
    session.dispose();
  });

  testWidgets(
    'Guide time and vertical positions survive tab changes and Now restores the clock',
    (t) async {
      size(t, const Size(1000, 700));
      final p = _Provider()..count = 100;
      await t.pumpWidget(app(p, guide: true));
      await t.pumpAndSettle();
      final axis = find.byWidgetPredicate(
        (w) =>
            w is SingleChildScrollView &&
            w.controller != null &&
            w.scrollDirection == Axis.horizontal,
      );
      double offset() =>
          t.widget<SingleChildScrollView>(axis.first).controller!.offset;
      final original = offset();
      await t.drag(axis.first, Offset(original > 400 ? 180 : -180, 0));
      await t.pumpAndSettle();
      final moved = offset();
      expect(moved, isNot(closeTo(original, 1)));
      expect(
        t.widget<SingleChildScrollView>(axis.last).controller!.offset,
        closeTo(moved, 1),
      );
      await t.drag(find.byType(ListView).last, const Offset(0, -600));
      await t.pumpAndSettle();
      expect(find.text('Channel Alpha'), findsNothing);
      await tap(t, find.text('Watch TV'));
      await tap(t, find.text('TV Guide'));
      expect(offset(), closeTo(moved, 1));
      expect(find.text('Channel Alpha'), findsNothing);
      await tap(t, find.text('Now'));
      expect(offset(), closeTo(original, 4));
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Watch TV keeps selection, filters and one player through rotation, guide and fullscreen',
    (t) async {
      size(t, const Size(1280, 800));
      final p = _Provider();
      final dir = Directory.systemTemp.createTempSync('tablet-live');
      addTearDown(() => dir.deleteSync(recursive: true));
      final store = UiRecordingStore(dir);
      VideoRecordings.attach(WatchHistory.forProvider(p).scope, store);
      final engine = _Engine();
      await t.pumpWidget(app(p, engine: engine));
      await t.pumpAndSettle();
      expect(find.text('Select a channel to start watching.'), findsOneWidget);
      expect(find.byType(PlayerScreen), findsNothing);
      await tap(t, find.text('News'));
      expect(find.text('Channel Beta'), findsNothing);
      await tap(t, find.byTooltip('Search channels'));
      await t.enterText(find.byType(TextField), 'ALpHa');
      await t.pump(const Duration(milliseconds: 300));
      await tap(t, find.text('Channel Alpha'));
      expect(find.byIcon(Icons.equalizer), findsOneWidget);
      expect(engine.opens, 1);
      final state = t.state(find.byType(PlayerScreen));
      await tap(t, find.byTooltip('Record'));
      await tap(t, find.text('TV Guide'));
      expect(find.text('Channels'), findsOneWidget);
      expect(find.bySemanticsLabel('Recording'), findsOneWidget);
      await tap(t, find.byTooltip('Next day'));
      await tap(t, find.text('Watch TV'));
      t.view.physicalSize = const Size(744, 1133);
      await t.pumpAndSettle();
      expect(find.text('ALpHa'), findsOneWidget);
      expect(find.text('News'), findsOneWidget);
      t.view.viewInsets = const FakeViewPadding(bottom: 450);
      addTearDown(t.view.resetViewInsets);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      t.view.resetViewInsets();
      await t.pumpAndSettle();
      await tap(t, find.byTooltip('Fullscreen'));
      expect(find.text('Watch TV'), findsNothing);
      await tap(t, find.byTooltip('Exit fullscreen'));
      expect(t.state(find.byType(PlayerScreen)), same(state));
      expect(engine.opens, 1);
      await tap(t, find.byTooltip('Stop recording'));
      expect(store.entries.single.title, 'Channel Alpha');
      await tap(t, find.byTooltip('Clear search'));
      await tap(t, find.text('All'));
      await tap(t, find.text('Channel Beta'));
      expect(t.state(find.byType(PlayerScreen)), same(state));
      expect(engine.opens, 2);
      expect(p.calls, 2);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'Add a channel, create and browse My List groups across tablet views',
    (t) async {
      size(t, const Size(744, 1133));
      final p = _Provider();
      await t.pumpWidget(app(p));
      await t.pumpAndSettle();
      await tap(t, find.text('Add to My List'));
      expect(find.text('General Favorites'), findsNothing);
      await tap(t, find.text('Create New Group'));
      await t.enterText(find.byType(TextField), 'World News');
      await tap(t, find.text('Save'));
      await tap(t, find.text('Save to My List'));
      expect(find.text('Manage My List'), findsOneWidget);
      await tap(t, find.text('My List'));
      await tap(t, find.text('World News'));
      expect(find.text('Channel Alpha'), findsOneWidget);
      expect(find.text('Channel Beta'), findsNothing);
      await tap(t, find.byTooltip('Manage Groups'));
      expect(find.text('Create Group'), findsOneWidget);
      await tap(t, find.text('Done'));
      t.view.physicalSize = const Size(1280, 800);
      await t.pumpAndSettle();
      expect(find.text('World News'), findsOneWidget);
      await tap(t, find.text('TV Guide'));
      expect(find.text('Channel Alpha'), findsOneWidget);
      expect(find.text('Channel Beta'), findsNothing);
      await tap(t, find.text('Ungrouped'));
      expect(find.text('No channels in this group.'), findsOneWidget);
      await tap(t, find.text('All saved'));
      expect(find.text('Channel Alpha'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'Provider categories remain reachable from My List with matching group names',
    (t) async {
      size(t, const Size(380, 740));
      final p = _Provider();
      final list = MyList.forProvider(p);
      await list.load();
      final group = await list.groups.create('News');
      for (var i = 0; i < 10; i++) {
        await list.groups.create('Saved $i');
      }
      final channels = await p.getAllItems(ContentType.live);
      await list.saveLiveMembership(channels.last, {group}, general: false);
      await t.pumpWidget(app(p));
      await t.pumpAndSettle();
      await tap(t, find.text('My List'));
      await tap(t, find.text('News'));
      expect(find.text('Channel Beta'), findsOneWidget);
      expect(find.text('Channel Alpha'), findsNothing);
      await tap(t, find.text('Categories'));
      final sheet = find.byType(BottomSheet);
      final news = find.descendant(of: sheet, matching: find.text('News'));
      expect(news, findsOneWidget);
      await tap(t, news);
      expect(find.text('All saved'), findsNothing);
      expect(find.text('Channel Alpha'), findsOneWidget);
      expect(find.text('Channel Beta'), findsNothing);
      t.view.physicalSize = const Size(1280, 800);
      await t.pumpAndSettle();
      await tap(t, find.text('My List'));
      await tap(t, find.widgetWithText(ListTile, 'News'));
      expect(find.text('Channel Alpha'), findsOneWidget);
      expect(find.text('Channel Beta'), findsNothing);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'Search, My List, provider sheet, missing logos, empty schedule and retries',
    (t) async {
      size(t, const Size(600, 960));
      final p = _Provider()
        ..fail = true
        ..empty = true;
      await t.pumpWidget(app(p));
      await t.pumpAndSettle();
      expect(find.byIcon(Icons.live_tv_outlined), findsWidgets);
      await tap(t, find.text('My List'));
      expect(find.textContaining('My List is empty'), findsOneWidget);
      await tap(t, find.text('Categories'));
      await tap(t, find.text('News'));
      await tap(t, find.byTooltip('Search channels'));
      await t.enterText(find.byType(TextField), 'xyz');
      await t.pump(const Duration(milliseconds: 300));
      await t.pumpAndSettle();
      expect(find.textContaining('No channels match'), findsOneWidget);
      await tap(t, find.byTooltip('Clear search'));
      await tap(t, find.text('Channel Alpha'));
      expect(find.text('Retry playback'), findsOneWidget);
      await tap(t, find.text('TV Guide'));
      expect(find.text('Schedule unavailable'), findsNothing);
      expect(find.text('No program information'), findsWidgets);
      expect(find.byTooltip('Play Channel Alpha'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'Guide retries failed schedules and keeps channels playable during slow requests',
    (t) async {
      size(t, const Size(1000, 720));
      final p = _Provider()..offline = true;
      await t.pumpWidget(app(p, guide: true));
      await t.pumpAndSettle();
      expect(find.text('Guide request failed'), findsNWidgets(2));
      p.offline = false;
      p.pending = Completer();
      await t.tap(find.byTooltip('Retry schedule').first);
      await t.pump();
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(find.text('Channel Alpha'), findsOneWidget);
      p.pending!.complete([]);
      await t.pumpAndSettle();
      expect(find.byTooltip('Play Channel Alpha'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'Empty category message survives guide cache eviction without eager fetching',
    (t) async {
      size(t, const Size(1100, 900));
      final p = _Provider()
        ..empty = true
        ..count = 90;
      await t.pumpWidget(app(p, guide: true));
      await t.pumpAndSettle();
      expect(p.calls, lessThan(20));
      expect(find.text('Watch TV'), findsOneWidget);
      final list = find.byType(ListView).last;
      final position = t
          .state<ScrollableState>(
            find.descendant(of: list, matching: find.byType(Scrollable)).first,
          )
          .position;
      for (int i = 0; i < 20 && position.extentAfter > 0; i++) {
        position.jumpTo(
          (position.pixels + 500).clamp(0, position.maxScrollExtent),
        );
        await t.pumpAndSettle();
      }
      expect(p.calls, 90);
      expect(find.text('Watch TV'), findsNWidgets(2));
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Large channel list is lazy at large text and narrow split widths',
    (t) async {
      size(t, const Size(1120, 740));
      final p = _Provider()..count = 4000;
      await t.pumpWidget(app(p, scale: 1.8));
      for (final s in const [
        Size(1120, 740),
        Size(600, 960),
        Size(380, 690),
        Size(840, 600),
      ]) {
        t.view.physicalSize = s;
        await t.pumpAndSettle();
        await tap(t, find.text('TV Guide'));
        expect(find.textContaining(_Provider.long), findsWidgets);
        expect(t.takeException(), isNull);
        await tap(t, find.text('Watch TV'));
      }
      expect(p.calls, lessThan(40));
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'Windows Device Preview exercises all tablet presets on both tabs in both orientations',
    (t) async {
      size(t, const Size(1560, 1120));
      final p = _Provider()..count = 30;
      await t.pumpWidget(
        WindowsPreview.wrap(
          MaterialApp(
            // Device Preview checks this compatibility flag even on current Flutter.
            // ignore: deprecated_member_use
            useInheritedMediaQuery: true,
            builder: (context, child) => WindowsPreview.active(context)
                ? WindowsPreview.compose(context, TouchScope(child: child!))
                : child!,
            home: TabletLive(provider: p),
          ),
        ),
      );
      await t.pumpAndSettle();
      BuildContext context() => t.element(find.byType(TabletLive));
      for (final s in const [
        Size(600, 960),
        Size(744, 1133),
        Size(800, 1280),
        Size(820, 1180),
        Size(834, 1210),
        Size(1032, 1376),
      ]) {
        DevicePreview.selectDevice(
          context(),
          WindowsPreview.devices
              .firstWhere((d) => d.screenSize == s)
              .identifier,
        );
        await t.pumpAndSettle();
        for (final target in [s, s.flipped]) {
          if (MediaQuery.sizeOf(context()) != target) {
            await tap(t, find.text('Orientation'));
          }
          expect(MediaQuery.sizeOf(context()), target);
          expect(
            find.text('All Channels'),
            target.width > target.height ? findsOneWidget : findsNothing,
          );
          await tap(t, find.text('TV Guide'));
          expect(find.text('Channels'), findsOneWidget);
          await tap(t, find.text('Watch TV'));
          expect(t.takeException(), isNull);
        }
      }
      await t.pumpWidget(const SizedBox());
    },
    skip: !const bool.fromEnvironment('DEVICE_PREVIEW'),
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
