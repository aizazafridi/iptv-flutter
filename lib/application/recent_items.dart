import '../domain/models.dart';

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
