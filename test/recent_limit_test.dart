import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/application/recent_items.dart';
import 'package:iptv_flutter/domain/models.dart';

void main() {
  test('large recent scans yield and retain the newest duplicate', () async {
    final rows = List.generate(
      10000,
      (i) => ContentItem(
        id: '${i % 100}',
        name: 'Title $i',
        type: ContentType.movies,
        addedAt: DateTime.utc(2026).add(Duration(seconds: i)),
      ),
    );
    var yielded = false;
    final input = Future<void>.delayed(Duration.zero, () => yielded = true);
    final result = await prepareRecentTitles(rows);
    expect(yielded, isTrue);
    await input;
    expect(result, rows.reversed.take(25).toList());
  });
  for (final type in [ContentType.movies, ContentType.series]) {
    test('$type categories keep all titles, newest first and undated last', () {
      final order = CategoryOrder();
      final rows = List.generate(
        50,
        (i) => ContentItem(
          id: '$i',
          name: 'Title $i',
          type: type,
          addedAt: i < 2 ? null : DateTime.utc(2026, 1, i ~/ 2),
        ),
      );
      final sorted = order.newestFirst(rows);
      expect(sorted.length, rows.length);
      expect(sorted.take(4).map((item) => item.id), ['48', '49', '46', '47']);
      expect(sorted.skip(48).map((item) => item.id), ['0', '1']);
      expect(rows.first.id, '0');
      expect(order.newestFirst(rows), same(sorted));
      expect(order.newestFirst(rows.sublist(0, 6)).first.id, '4');
    });
  }

  test('recent movies and series contain only the 25 newest titles', () {
    for (final type in [ContentType.movies, ContentType.series]) {
      final rows = recentlyAdded(
        List.generate(
          80,
          (i) => ContentItem(
            id: '$i',
            name: 'Title $i',
            type: type,
            addedAt: DateTime.utc(2026).add(Duration(days: i)),
          ),
        ),
      );
      expect(rows.length, 25);
      expect(rows.first.id, '79');
      expect(rows.last.id, '55');
    }
  });
}
