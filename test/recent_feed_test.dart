import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/application/category_locks.dart';
import 'package:iptv_flutter/application/recent_catalog_cache.dart';
import 'package:iptv_flutter/data/locked_provider.dart';
import 'package:iptv_flutter/data/xtream/configured_xtream_provider.dart';
import 'package:iptv_flutter/data/xtream/xtream_client.dart';
import 'package:iptv_flutter/domain/models.dart';
import 'package:iptv_flutter/presentation/series_catalog_screen.dart';
import 'widget_test.dart' show FakeProvider;

class PendingFeed extends FakeProvider {
  final feed = Completer<List<ContentItem>>();
  @override
  Future<List<ContentItem>> getAllItems(ContentType type) => feed.future;
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  test('nested JSON and escapes survive every chunk boundary', () async {
    final rows = List.generate(
      387,
      (i) => {
        'id': i,
        'text': r'[,]"\\',
        'nested': [
          {},
          [1, 2],
        ],
      },
    );
    final batches = await catalogBatches(
      Stream.fromIterable(jsonEncode(rows).split('')),
    ).toList();
    expect(batches.map((v) => v.length), [128, 128, 128, 3]);
    expect(batches.expand((v) => v), rows);
    await expectLater(
      catalogBatches(Stream.value('[{"id":1}')).toList(),
      throwsFormatException,
    );
  });
  test(
    'profile feed keeps only 25 permitted titles, handles late added dates and shares results',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var requests = 0;
      server.listen((req) async {
        requests++;
        req.response.write(
          jsonEncode([
            for (var i = 1; i <= 512; i++)
              {
                'series_id': i,
                'name': 'Series $i',
                'category_id': i == 511 ? 'hidden' : 'ok',
                'last_modified': 1900000000 + i,
                if (i > 400) 'added': 1700000000 + i,
              },
            {
              'series_id': 503,
              'category_id': 'ok',
              'added': 1700001200,
              'name': 'new duplicate',
            },
          ]),
        );
        await req.response.close();
      });
      final raw = ConfiguredXtreamProvider(
        ProviderConfig(
          providerId: 'xtream',
          server: 'http://127.0.0.1:${server.port}',
          username: 'demo',
          password: 'test',
        ),
      );
      final locks = CategoryLocks('recent-feed');
      final provider = LockedProvider(raw, locks);
      try {
        await locks.setTitleHidden(
          const ContentItem(
            id: '512',
            name: 'Series',
            type: ContentType.series,
          ),
          true,
        );
        await locks.setHidden(
          const Category('hidden', 'hidden', ContentType.series),
          true,
        );
        final rows = await RecentCatalogCache.load(
          provider,
          ContentType.series,
          startupBudget: const Duration(seconds: 5),
        );
        expect(rows, hasLength(25));
        expect(rows.first.name, 'new duplicate');
        expect(rows[1].id, '510');
        expect(rows.last.id, '486');
        expect(
          RecentCatalogCache.peekAll(provider, ContentType.series),
          isNull,
        );
        expect(
          await RecentCatalogCache.load(provider, ContentType.series),
          same(rows),
        );
        expect(requests, 1);
      } finally {
        provider.dispose();
        await server.close(force: true);
      }
    },
  );
  for (final type in [ContentType.movies, ContentType.series]) {
    testWidgets(
      '$type can leave pending Recently Added and late results cannot steal focus',
      (tester) async {
        final provider = PendingFeed();
        final key = GlobalKey<SeriesCatalogScreenState>();
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SeriesCatalogScreen(
                key: key,
                type: type,
                provider: provider,
                onNavigation: () {},
                onSettings: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        unawaited(key.currentState!.focusRow(0));
        await tester.pumpAndSettle();
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'catalog pending row',
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'series featured details',
        );
        provider.feed.complete([
          ContentItem(
            id: '4',
            name: 'Newest',
            type: type,
            addedAt: DateTime.utc(2026),
          ),
        ]);
        await tester.pumpAndSettle();
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'series featured details',
        );
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
