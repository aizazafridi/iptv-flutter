import 'package:flutter/material.dart';
import '../application/category_locks.dart';
import '../domain/iptv_provider.dart';
import '../domain/models.dart';
import 'lock_password_dialog.dart';

void _unrestricted() {}

Future<VoidCallback?> requestCategoryAccess(
  BuildContext context,
  IptvProvider provider,
  Category category,
) async {
  final locks = CategoryLocks.forProvider(provider);
  await locks.load();
  if (!context.mounted ||
      locks.hidden(category) ||
      !locks.allowsCategory(category)) {
    return null;
  }
  if (!locks.configured(category)) return _unrestricted;
  final pin = await showDialog<String>(
    context: context,
    builder: (_) => LockPasswordDialog(locks: locks),
  );
  if (!context.mounted ||
      pin == null ||
      locks.hidden(category) ||
      !locks.allowsCategory(category)) {
    return null;
  }
  return locks.beginVisit(pin, category: category);
}

Future<VoidCallback?> requestTitleAccess(
  BuildContext context,
  IptvProvider provider,
  ContentItem item,
) async {
  final locks = CategoryLocks.forProvider(provider);
  await locks.load();
  final category = item.categoryId == null
      ? null
      : Category(item.categoryId!, '', item.type);
  bool allowed() =>
      context.mounted &&
      locks.allowsItem(item) &&
      !locks.titleHidden(item) &&
      (category == null || !locks.hidden(category));
  if (!context.mounted || !allowed()) return null;
  final protectedCategory =
      category != null &&
      locks.configured(category) &&
      !locks.visitingCategory(category);
  if (!locks.titleConfigured(item) && !protectedCategory) return _unrestricted;
  final pin = await showDialog<String>(
    context: context,
    builder: (_) => LockPasswordDialog(locks: locks),
  );
  if (pin == null || !allowed()) return null;
  return locks.beginVisit(pin, item: item);
}

Future<void> withTitleAccess(
  BuildContext context,
  IptvProvider provider,
  ContentItem item,
  Future<void> Function() open,
) async {
  final endVisit = await requestTitleAccess(context, provider, item);
  if (endVisit == null) return;
  try {
    if (context.mounted) await open();
  } finally {
    endVisit();
  }
}
