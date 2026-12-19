import '../domain/models.dart';

/// Cache each loaded category until its snapshot is replaced on refresh.
/// Keep the original list intact for the provider-order menu option.
class CategoryOrder {
  final _byDate = Expando<List<ContentItem>>();

  List<ContentItem> newestFirst(List<ContentItem> source) =>
      _byDate[source] ??= _sorted(source);

  List<ContentItem> _sorted(List<ContentItem> source) {
    final rows = source.indexed.toList();
    rows.sort((a, b) {
      final left = a.$2.addedAt;
      final right = b.$2.addedAt;
      if (left == null && right != null) return 1;
      if (right == null && left != null) return -1;
      final date = right?.compareTo(left!) ?? 0;
      return date == 0 ? a.$1.compareTo(b.$1) : date;
    });
    return [for (final row in rows) row.$2];
  }
}

/// Recently added spans all categories. Unknown dates cannot establish recency.
List<ContentItem> recentlyAdded(List<ContentItem> catalog) {
  final newest = _RecentTitles();
  for (final item in catalog) {
    newest.add(item);
  }
  return newest.items;
}

/// Keep only the best 25 candidates, even for a very large provider feed.
class _RecentTitles {
  final items = <ContentItem>[];
  final _ids = <String>{};

  int _compare(ContentItem a, ContentItem b) {
    final date = b.addedAt!.compareTo(a.addedAt!);
    return date == 0 ? a.id.compareTo(b.id) : date;
  }

  void add(ContentItem item) {
    if (item.addedAt == null ||
        (items.length == 25 && _compare(item, items.last) >= 0)) {
      return;
    }
    if (_ids.contains(item.id)) {
      final old = items.indexWhere((entry) => entry.id == item.id);
      if (_compare(item, items[old]) >= 0) return;
      items.removeAt(old);
    }
    var low = 0, high = items.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (_compare(item, items[mid]) < 0) {
        high = mid;
      } else {
        low = mid + 1;
      }
    }
    items.insert(low, item);
    _ids.add(item.id);
    if (items.length > 25) _ids.remove(items.removeLast().id);
  }
}

Future<List<ContentItem>> prepareRecentTitles(List<ContentItem> catalog) async {
  final newest = _RecentTitles();
  for (var i = 0; i < catalog.length; i++) {
    if (i > 0 && i % 512 == 0) await Future<void>.delayed(Duration.zero);
    newest.add(catalog[i]);
  }
  return newest.items;
}
