import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/application/watch_history.dart';
import 'package:iptv_flutter/domain/models.dart';
import 'package:iptv_flutter/presentation/series_catalog_screen.dart';
import 'widget_test.dart' show FakeProvider;

void main() {
  for (final type in [ContentType.movies, ContentType.series]) {
    for (final resume in [false, true]) {
      testWidgets(
        '$type ${resume ? "resume" : "poster"} paints the start of each caption',
        (tester) async {
          final provider = FakeProvider();
          final node = FocusNode();
          final boundary = GlobalKey();
          final item = ContentItem(
            id: '1',
            name: 'The Voyeurs',
            type: type,
            releaseYear: 2021,
          );
          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData.dark(useMaterial3: true),
              home: Scaffold(
                body: Center(
                  child: RepaintBoundary(
                    key: boundary,
                    child: SizedBox(
                      width: resume ? 360 : 220,
                      height: resume ? 350 : 440,
                      child: SeriesPosterCard(
                        item: item,
                        provider: provider,
                        focusNode: node,
                        onOpen: () {},
                        progress: resume
                            ? WatchEntry(
                                item,
                                null,
                                const Duration(minutes: 10),
                                const Duration(minutes: 109),
                                DateTime.utc(2026),
                              )
                            : null,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          for (final focused in [false, true]) {
            if (focused) {
              node.requestFocus();
              await tester.pumpAndSettle();
            }
            if (resume) {
              final art = tester.getRect(find.byType(AspectRatio).first);
              final card = tester.getRect(find.byType(SeriesPosterCard));
              expect(art.width / art.height, closeTo(16 / 9, .001));
              expect(card.intersect(art), art);
              expect(tester.widget<Text>(find.text('The Voyeurs')).maxLines, 1);
              expect(
                tester.getRect(find.textContaining('Resume')).bottom,
                lessThanOrEqualTo(card.bottom),
              );
            }
            final box = tester.renderObject<RenderRepaintBoundary>(
              find.byKey(boundary),
            );
            final origin = box.localToGlobal(Offset.zero);
            // Geometry alone cannot detect a parent clipping the painted glyphs.
            final pixels = await tester.runAsync(() async {
              final image = await box.toImage();
              try {
                return await image.toByteData(
                  format: ui.ImageByteFormat.rawRgba,
                );
              } finally {
                image.dispose();
              }
            });
            expect(find.textContaining('2021'), findsNothing);
            for (final label in ['The Voyeurs', if (resume) 'Resume']) {
              final start =
                  tester.getTopLeft(find.textContaining(label)) - origin;
              final visible = [
                for (var y = 3; y < 18; y++)
                  for (var x = 2; x < 16; x++)
                    pixels!.getUint8(
                      4 *
                          ((start.dy.round() + y) * box.size.width.round() +
                              start.dx.round() +
                              x),
                    ),
              ];
              expect(
                visible.any((red) => red > 120),
                isTrue,
                reason: 'Missing first glyph of $label with focus $focused',
              );
            }
          }
          await tester.pumpWidget(const SizedBox());
          node.dispose();
          provider.dispose();
        },
      );
    }
    testWidgets('$type zooms within its slot without changing layout', (
      tester,
    ) async {
      final node = FocusNode();
      final other = FocusNode();
      final provider = FakeProvider();
      const title =
          'A very long title that should be truncated after two lines';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                TextButton(
                  focusNode: other,
                  autofocus: true,
                  onPressed: () {},
                  child: const Text('Other'),
                ),
                SizedBox(
                  width: 220,
                  height: 380,
                  child: SeriesPosterCard(
                    item: ContentItem(
                      id: '1',
                      name: '$title (2025) (English)(4K)',
                      type: type,
                      releaseYear: 2026,
                      rating: 8.1,
                    ),
                    provider: provider,
                    focusNode: node,
                    onOpen: () {},
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final body = find
          .descendant(
            of: find.byType(SeriesPosterCard),
            matching: find.byType(AnimatedContainer),
          )
          .first;
      final initial = tester.getSize(body);
      final primary = tester.widget<Text>(find.text(title));
      expect(primary.maxLines, 2);
      expect(primary.overflow, TextOverflow.ellipsis);
      final titleBounds = tester.getRect(find.text(title));
      expect(find.textContaining('2026'), findsNothing);
      expect(titleBounds.height, greaterThanOrEqualTo(23 * 1.2 * 2));
      expect(titleBounds.bottom, lessThan(tester.getRect(body).bottom));
      if (type == ContentType.movies) {
        expect(find.textContaining('8.1/10'), findsNothing);
      }
      node.requestFocus();
      await tester.pumpAndSettle();
      final focused = tester.getSize(body);
      if (type == ContentType.movies) {
        expect(find.textContaining('8.1/10'), findsOneWidget);
      }
      expect(focused, initial);
      final box = tester.renderObject<RenderBox>(body);
      final painted = MatrixUtils.transformRect(
        box.getTransformTo(null),
        Offset.zero & box.size,
      );
      final slot = tester.getRect(find.byType(SeriesPosterCard));
      expect(painted.width, closeTo(initial.width * 1.035, .01));
      expect(painted.height, closeTo(initial.height * 1.035, .01));
      expect(slot.intersect(painted), painted);
      other.requestFocus();
      await tester.pumpAndSettle();
      expect(tester.getSize(body), initial);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      node.dispose();
      other.dispose();
      provider.dispose();
    });
  }
}
