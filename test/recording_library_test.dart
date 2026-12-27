import 'dart:io';
import 'dart:convert';
import 'package:iptv_flutter/data/recording_vault.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/application/watch_history.dart';
import 'package:iptv_flutter/data/recording_library.dart';
import 'package:iptv_flutter/data/recording_preview.dart';
import 'package:iptv_flutter/data/video_recordings.dart';
import 'package:iptv_flutter/domain/models.dart';
import 'package:iptv_flutter/presentation/player_screen.dart';
import 'package:iptv_flutter/presentation/recording_card.dart';
import 'package:iptv_flutter/presentation/recordings_library_screen.dart';
import 'parental_recording_controls_test.dart' show MemoryRecordings;
import 'profiles_locks_test.dart' show CatalogFixture;
import 'recordings_test.dart' show SegmentEngine;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  const item = ContentItem(
    id: '20',
    name: 'Series name',
    type: ContentType.series,
  );
  test(
    'two segments keep distinct files, names, cached metadata and progress across reload',
    () async {
      final root = await Directory.systemTemp.createTemp('library-test-');
      addTearDown(() => root.delete(recursive: true));
      final store = VideoRecordings('library', rootOverride: root);
      for (final n in [1, 2]) {
        final id = await store.reserve();
        final file = await store.file(id);
        final vault = await RecordingVault.open(file, create: true);
        await vault.write(file, Stream.value(List.filled(n * 1024, n)));
        await store.finish(
          id,
          item,
          'Series name S2 E4 - Pilot',
          Duration(seconds: n * 10),
        );
        await RecordingVault.saveSmall(
          File('${file.path}.preview.json.enc'),
          utf8.encode('{"Video codec":"h264","ms":"10000"}'),
        );
        await RecordingVault.saveSmall(File('${file.path}.jpg.enc'), [1, 2]);
      }
      final a = store.entries.last, b = store.entries.first;
      final lib = RecordingLibrary(store);
      await lib.load();
      lib.tab = ContentType.series;
      lib.sort = RecordingSort.watched;
      await lib.rename(a.id, 'My scene');
      await lib.progress(
        a.id,
        const Duration(seconds: 3),
        const Duration(seconds: 10),
        false,
      );
      expect(lib.state(b.id).position, 0);
      await lib.mark(b.id, true);
      expect(lib.state(a.id).watched, isFalse);
      final reload = RecordingLibrary(
        VideoRecordings('library', rootOverride: root),
      );
      await reload.load();
      expect(reload.tab, ContentType.series);
      expect(reload.sort, RecordingSort.watched);
      expect(reload.state(b.id).watched, isTrue);
      expect(reload.state(a.id).position, 3000);
      expect(reload.ordered(store.entries, 'scene').single.id, a.id);
      expect(reload.ordered(store.entries, 'pilot').first.id, a.id);
      expect(a.episodeCode, 'S02 E04');
      for (final sort in [RecordingSort.duration, RecordingSort.size]) {
        reload.sort = sort;
        expect(reload.ordered(store.entries, '').first.id, b.id);
      }
      final cache = RecordingPreviews(store);
      final preview = await cache.load(a);
      expect(preview.info['Video codec'], 'h264');
      expect(await cache.load(a), same(preview));
      final file = await store.file(b.id);
      await store.delete(a);
      await lib.forget(a.id);
      expect((preview.image as MemoryImage).bytes, [1, 2]);
      expect(
        await File('${(await store.file(a.id)).path}.jpg.enc').exists(),
        isFalse,
      );
      expect(await file.exists(), isTrue);
      expect(await File('${file.path}.jpg.enc').exists(), isTrue);
      await file.delete();
      expect((await cache.load(b)).missing, isTrue);
      expect(store.entries.single.id, b.id);
    },
  );

  testWidgets(
    'file playback reports recording progress and resumes within the local file',
    (tester) async {
      final engine = SegmentEngine();
      final reports = <Duration>[];
      await tester.pumpWidget(
        MaterialApp(
          home: PlayerScreen(
            source: PlaybackSource(
              uri: Uri.file('/recordings/one.mkv'),
              title: 'Local recording',
            ),
            resumeAt: const Duration(seconds: 45),
            engineFactory: () => engine,
            onRecordingProgress: (position, length, done) async {
              reports.add(position);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(engine.seeks, contains(const Duration(seconds: 45)));
      engine.positions.add(const Duration(seconds: 80));
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(reports.last, const Duration(seconds: 80));
    },
  );

  for (final width in [360.0, 960.0, 1280.0]) {
    testWidgets(
      'library tabs, search, grouping and unavailable files at $width',
      (tester) async {
        tester.view.physicalSize = Size(width, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final provider = CatalogFixture();
        final store = MemoryRecordings(
          WatchHistory.forProvider(provider).scope,
        );
        VideoRecordings.attach(store.scope, store);
        store.entries = [
          for (var i = 0; i < 14; i++)
            VideoRecording(
              id: '$i',
              title: 'Series name S02 E04 - Pilot',
              item: item,
              created: DateTime(2026, 12, i + 1),
              durationMs: 10000 + i * 1000,
              bytes: 1024,
            ),
        ];
        store.active.add('13');
        await tester.pumpWidget(
          MaterialApp(home: RecordingsLibraryScreen(provider: provider)),
        );
        await tester.pumpAndSettle();
        expect(find.text('Movie Recordings'), findsNothing);
        expect(find.text('Series Recordings'), findsOneWidget);
        expect(find.text('Recently Recorded'), findsOneWidget);
        expect(
          tester.widget<RecordingCard>(find.byType(RecordingCard).first).row.id,
          '12',
        );
        Future<void> tap(Finder finder) async {
          await tester.tap(finder);
          await tester.pumpAndSettle();
        }

        await tap(find.text('Live TV'));
        expect(find.byType(RecordingCard), findsNothing);
        await tap(find.text('Movies'));
        expect(find.byType(RecordingCard), findsNothing);
        await tap(find.text('Series'));
        await tap(find.byType(RecordingCard).first);
        expect(find.byType(PlayerScreen), findsNothing);
        expect(store.entries, hasLength(14));
        await tap(find.byTooltip('Sort'));
        await tap(find.text('Oldest recorded'));
        expect(
          tester.widget<RecordingCard>(find.byType(RecordingCard).first).row.id,
          '0',
        );
        await tap(find.byTooltip('More Options'));
        await tap(find.textContaining('Group by'));
        await tap(find.text('Movie or series title'));
        expect(find.text('13 recordings'), findsOneWidget);
        await tap(find.text('Series name'));
        expect(find.byType(RecordingCard), findsWidgets);
        await tap(find.byTooltip('Search recordings'));
        await tap(find.byType(TextField));
        await tester.enterText(find.byType(TextField), 'no results');
        await tester.pumpAndSettle();
        expect(find.text('No matching recordings.'), findsOneWidget);
        await tester.enterText(find.byType(TextField), 'pilot');
        await tester.pumpAndSettle();
        expect(find.byType(RecordingCard), findsWidgets);
        await tester.longPress(find.byType(RecordingCard).first);
        await tester.pumpAndSettle();
        await tap(find.text('Rename Recording'));
        await tester.enterText(find.byType(TextField).last, 'New segment name');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(find.textContaining('New segment name'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        provider.dispose();
      },
    );
  }
}
