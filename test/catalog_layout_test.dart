import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/domain/models.dart';
import 'package:iptv_flutter/presentation/catalog_layout.dart';
import 'package:iptv_flutter/presentation/series_catalog_screen.dart';
import 'movie_catalog_screen_test.dart' show MovieProvider;
import 'series_catalog_screen_test.dart' show CatalogProvider, focused, press;

Rect painted(RenderBox box) =>
    MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  test('labels keep provider names and prefer structured years', () {
    CatalogLabel label(String name, [int? year]) => CatalogLabel.from(
      ContentItem(
        id: '1',
        type: ContentType.movies,
        name: name,
        releaseYear: year,
      ),
    );
    final movie = label('Weapons (2025) (English)(4K)');
    expect(movie.title, 'Weapons');
    expect(movie.metadata, '2025 · English · 4K');
    expect(
      label('Film - Part Two (2025) [1080p]', 2024).metadata,
      '2024 · 1080p',
    );
    for (final title in [
      '1984',
      'Blade Runner 2049',
      'The Office (US)',
      'Film - Part Two',
    ]) {
      expect(label(title).title, title);
      expect(label(title).metadata, isEmpty);
    }
  });

  for (final type in [ContentType.movies, ContentType.series]) {
    for (final (height, density) in [
      (720.0, 1.0),
      (1080.0, 1.0),
      (2160.0, 1.0),
      (2160.0, 3.0),
    ]) {
      testWidgets(
        '$type at ${height}p density $density fits complete focused cards',
        (tester) async {
          tester.view.physicalSize = Size(height * 16 / 9, height);
          tester.view.devicePixelRatio = density;
          final inset = density == 1 ? 0.0 : 30.0;
          tester.view.padding = FakeViewPadding(
            top: inset,
            bottom: inset,
            left: inset,
            right: inset,
          );
          addTearDown(tester.view.resetPadding);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final provider = type == ContentType.movies
              ? MovieProvider()
              : CatalogProvider();
          final key = GlobalKey<SeriesCatalogScreenState>();
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: Row(
                  children: [
                    const SizedBox(width: 72),
                    Expanded(
                      child: SeriesCatalogScreen(
                        key: key,
                        type: type,
                        provider: provider,
                        onNavigation: () {},
                        onSettings: () {},
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          unawaited(key.currentState!.focusRow(0));
          await tester.pumpAndSettle();
          final hero = find.byKey(const ValueKey('series-featured-hero'));
          final before = tester.getRect(hero);
          expect(
            before.height,
            closeTo((height - 2 * inset) / density * .335, 1),
          );
          final viewport = tester.getRect(
            find.byKey(PageStorageKey('${type.name}-catalog-scroll')),
          );
          final cards = find.descendant(
            of: find.byKey(const ValueKey('series-section:recent')),
            matching: find.byType(SeriesPosterCard),
          );
          final slots = tester
              .renderObjectList<RenderBox>(cards)
              .map(painted)
              .where(
                (r) =>
                    viewport.inflate(.01).contains(r.centerLeft) &&
                    viewport.inflate(.01).contains(r.centerRight),
              )
              .toList();
          expect(slots.length, inInclusiveRange(7, 8));
          expect(slots.map((r) => r.height.round()).toSet(), hasLength(1));
          void verifyFocus() {
            final card = find.byWidget(focused(tester));
            Rect bounds(Type kind) => painted(
              tester.renderObject<RenderBox>(
                find.descendant(of: card, matching: find.byType(kind)).first,
              ),
            );
            final section = find.ancestor(
              of: card,
              matching: find.byWidgetPredicate(
                (w) =>
                    w.key is ValueKey<String> &&
                    (w.key! as ValueKey<String>).value.startsWith(
                      'series-section:',
                    ),
              ),
            );
            final row = tester.getRect(section);
            expect(row.top, closeTo(viewport.top, .01));
            expect(row.bottom, closeTo(viewport.bottom, .01));
            final border = bounds(AnimatedContainer);
            expect(viewport.intersect(border), border);
            final poster = bounds(AspectRatio);
            expect(poster.width / poster.height, closeTo(2 / 3, .001));
            expect(tester.getRect(hero), before);
            expect(tester.takeException(), isNull);
          }

          verifyFocus();
          for (var i = 0; i < 8; i++) {
            await press(tester, LogicalKeyboardKey.arrowRight);
            verifyFocus();
          }
          final id = focused(tester).item.id;
          await press(tester, LogicalKeyboardKey.arrowDown);
          verifyFocus();
          await press(tester, LogicalKeyboardKey.arrowUp);
          expect(focused(tester).item.id, id);
          verifyFocus();
          await tester.pumpWidget(const SizedBox());
          provider.dispose();
        },
      );
    }
  }
}
