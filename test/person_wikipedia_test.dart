import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:iptv_flutter/data/person_wikipedia.dart';
import 'package:iptv_flutter/data/tmdb_cast_service.dart';
import 'package:iptv_flutter/presentation/cinematic_movie_details.dart';
import 'package:iptv_flutter/presentation/cast_wikipedia_dialog.dart';

void main() {
  test('resolves provider cast by name without a TMDB person ID', () async {
    final service = PersonWikipedia(
      fetch: (uri) async {
        expect(uri.queryParameters['titles'], contains('Example (actor)'));
        return {
          'query': {
            'pages': [
              {'title': 'Example', 'description': 'English village'},
              {'title': 'Example (actor)', 'description': 'American actor'},
            ],
          },
        };
      },
    );
    final uri = await service.forCredit(const MovieCredit('Example', 'Cast'));
    expect(uri.toString(), 'https://en.wikipedia.org/wiki/Example_(actor)');
  });
  test('uses person identity and caches the exact English article', () async {
    var calls = 0;
    final service = PersonWikipedia(
      tmdb: TmdbCastService(
        fetch: (uri) async {
          calls++;
          expect(uri.path, '/3/person/123/external_ids');
          return {'wikidata_id': 'Q123'};
        },
      ),
      fetch: (uri) async {
        expect(uri.path, '/wiki/Special:EntityData/Q123.json');
        return {
          'entities': {
            'Q123': {
              'sitelinks': {
                'enwiki': {'title': 'Someone (actor)'},
              },
            },
          },
        };
      },
    );
    expect((await service.lookup(123))!.path, '/wiki/Someone_(actor)');
    await service.lookup(123);
    expect(calls, 1);
    expect(await service.lookup(null), isNull);
  });
  test(
    'does not guess an article when the identity has no Wikidata link',
    () async {
      final service = PersonWikipedia(
        tmdb: TmdbCastService(fetch: (_) async => {}),
      );
      expect(await service.lookup(123), isNull);
    },
  );
  testWidgets(
    'phone shows the entire cast QR and Close without scrolling across rotation',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 568);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showCastWikipedia(
                  context,
                  const MovieCredit(
                    'Alexandra Catherine Example-Smith',
                    'Cast',
                  ),
                  phone: true,
                ),
                child: const Text('Actor'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Actor'));
      await tester.pumpAndSettle();
      for (final size in const [
        Size(320, 568),
        Size(568, 320),
        Size(852, 393),
        Size(393, 852),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(find.byType(Scrollable), findsNothing);
        final qr = find.byType(QrImageView);
        final bounds = Rect.fromPoints(
          tester.getTopLeft(qr),
          tester.getBottomRight(qr),
        );
        expect(bounds.width, closeTo(bounds.height, .01));
        expect(bounds.width, greaterThanOrEqualTo(200));
        final dialog = tester.getRect(
          find.ancestor(of: qr, matching: find.byType(Material)).first,
        );
        expect(dialog.contains(bounds.topLeft), isTrue);
        expect(dialog.contains(bounds.bottomRight), isTrue);
        expect(find.text('Close').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(QrImageView), findsNothing);
    },
  );
  testWidgets('remote OK opens cast dialog and Back restores cast focus', (
    tester,
  ) async {
    final node = FocusNode();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              height: 160,
              child: CastCreditCard(
                credit: const MovieCredit('Actor', 'Role'),
                focusNode: node,
              ),
            ),
          ),
        ),
      ),
    );
    node.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.byType(QrImageView), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(node.hasFocus, true);
    await tester.pumpWidget(const SizedBox());
    node.dispose();
  });
}
