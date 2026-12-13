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
  final items = catalog.where((item) => item.addedAt != null).toList();
  items.sort((a, b) {
    final date = b.addedAt!.compareTo(a.addedAt!);
    return date == 0 ? a.id.compareTo(b.id) : date;
  });
  final seen = <String>{};
  return items.where((item) => seen.add(item.id)).take(25).toList();
}
