import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/cloud/google_tv_auth.dart';
import 'package:iptv_flutter/domain/models.dart';
import 'package:iptv_flutter/data/artwork_repository.dart';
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

  test(
    'poster resolution tracks display pixels and leaves other variants alone',
    () {
      const url = 'https://image.tmdb.org/t/p/original/film.jpg';
      for (final (width, variant) in [
        (140, 'w185'),
        (244, 'w342'),
        (420, 'w500'),
        (900, 'w500'),
      ]) {
        expect(
          ArtworkRepository.variant(
            url,
            ArtworkKind.poster,
            posterPixels: width,
          ),
          contains('/$variant/'),
        );
      }
      expect(
        ArtworkRepository.variant(url, ArtworkKind.backdrop, posterPixels: 420),
        contains('/w1280/'),
      );
      const signed = 'https://provider/film.jpg?key=test';
      expect(
        ArtworkRepository.variant(
          signed,
          ArtworkKind.poster,
          posterPixels: 420,
        ),
        signed,
      );
    },
  );
  test('invalid ratings leave neither a star nor an extra separator', () {
    String label(String rating, {String genre = 'Drama'}) =>
        catalogHeroMetadata(
          SeriesDetails(
            MediaDetails(
              item: const ContentItem(
                id: '1',
                name: 'Movie',
                type: ContentType.movies,
              ),
              synopsis: '',
              genre: genre,
              rating: rating,
            ),
            const [],
          ),
        );
    for (final value in [
      '',
      '0',
      '0.0',
      '-1',
      'N/A',
      'NaN',
      'Infinity',
      '11',
      '0.01',
    ]) {
      expect(label(value), 'Drama');
      expect(label(value, genre: ''), '');
    }
    expect(label('7.5'), 'Drama \u00b7 \u2605 7.5');
  });
  test('Full HD posters widen while landscape and hero retain their size', () {
    final layout = CatalogLayout(
      const Size(1848, 1080),
      TextScaler.noScaling,
      television: true,
    );
    expect(layout.columns, 6);
    expect(layout.poster, closeTo(279.33, .01));
    expect(layout.poster / 236.29, inInclusiveRange(1.18, 1.20));
    expect(layout.poster / layout.posterRatio, closeTo(419, .01));
    expect(layout.landscape, closeTo(204 * 1.7, .001));
    expect(layout.hero, closeTo(361.8, .001));
    expect(layout.cardHeight(layout.poster), 518);
  });

  test(
    'responsive widths allow for title lines and zoom at larger text scales',
    () {
      for (final (size, tv, desktop, count) in [
        (const Size(888, 540), true, false, 6),
        (const Size(1208, 720), true, false, 6),
        (const Size(318, 844), false, false, 3),
        (const Size(672, 390), false, false, 5),
        (const Size(812, 412), false, false, 6),
        (const Size(720, 1024), false, false, 5),
        (const Size(1070, 820), false, false, 6),
        (const Size(1360, 860), false, true, 7),
        (const Size(2160, 1080), false, true, 8),
        (const Size(2520, 1080), false, true, 9),
      ]) {
        final layout = CatalogLayout(
          size,
          TextScaler.linear(1.3),
          television: tv,
          desktop: desktop,
        );
        expect(layout.columns, count, reason: '$size');
        expect(layout.posterRatio, tv ? 2 / 3 : 3 / 4);
        expect(
          (layout.poster + 2 * layout.inset) * CatalogLayout.zoom,
          lessThan(layout.posterSlot),
        );
        expect(
          layout.cardHeight(layout.poster),
          lessThanOrEqualTo(layout.rowRoom + .001),
        );
      }
    },
  );

  for (final type in [ContentType.movies, ContentType.series]) {
    for (final (width, height, density, count, tv) in [
      (960.0, 540.0, 1.0, 6, true),
      (1280.0, 720.0, 1.0, 6, true),
      (1920.0, 1080.0, 1.0, 6, true),
      (3840.0, 2160.0, 1.0, 6, true),
      (3840.0, 2160.0, 3.0, 6, true),
      (390.0, 844.0, 1.0, 3, false),
      (780.0, 390.0, 1.0, 5, false),
      (860.0, 420.0, 1.0, 6, false),
      (800.0, 1024.0, 1.0, 5, false),
      (1024.0, 768.0, 1.0, 6, false),
      (1280.0, 800.0, 1.0, 6, false),
    ]) {
      testWidgets(
        '$type at ${height}p density $density fits complete focused cards',
        (tester) async {
          final messenger = tester.binding.defaultBinaryMessenger;
          messenger.setMockMethodCallHandler(
            GoogleTvAuth.channel,
            (call) async => call.method == 'isTV' ? tv : null,
          );
          addTearDown(
            () =>
                messenger.setMockMethodCallHandler(GoogleTvAuth.channel, null),
          );
          tester.view.physicalSize = Size(width, height);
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
            closeTo(
              height == 390
                  ? 105.6
                  : height == 420
                  ? 135.6
                  : (height - 2 * inset) / density * .335,
              1,
            ),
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
          expect(slots.length, count);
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
            final slot = painted(tester.renderObject<RenderBox>(card));
            expect(slot.inflate(.001).intersect(border), border);
            final poster = bounds(AspectRatio);
            expect(
              poster.width / poster.height,
              closeTo(tv ? 2 / 3 : 3 / 4, .001),
            );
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
