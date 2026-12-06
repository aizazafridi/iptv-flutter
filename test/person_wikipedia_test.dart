import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:iptv_flutter/data/person_wikipedia.dart';
import 'package:iptv_flutter/data/tmdb_cast_service.dart';
import 'package:iptv_flutter/presentation/cinematic_movie_details.dart';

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
