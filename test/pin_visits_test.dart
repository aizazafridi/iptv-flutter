import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/application/category_locks.dart';
import 'package:iptv_flutter/data/locked_provider.dart';
import 'package:iptv_flutter/domain/models.dart';
import 'package:iptv_flutter/presentation/details_screen.dart';
import 'package:iptv_flutter/presentation/lock_password_dialog.dart';
import 'package:iptv_flutter/presentation/series_catalog_screen.dart';
import 'live_channel_browser_test.dart' show BrowserProvider, openBrowser;
import 'movie_catalog_screen_test.dart' show MovieProvider;
import 'series_catalog_screen_test.dart' show CatalogProvider;

Future<void> tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> unlock(WidgetTester tester) async {
  expect(find.byType(LockPasswordDialog), findsOneWidget);
  await tester.enterText(find.byType(TextField).last, '123456');
  await tap(tester, find.text('Unlock'));
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  for (final type in [ContentType.movies, ContentType.series]) {
    testWidgets('$type category and title each require a PIN on re-entry', (
      tester,
    ) async {
      final raw = type == ContentType.movies
          ? MovieProvider()
          : CatalogProvider();
      final locks = CategoryLocks('visits-${type.name}');
      final provider = LockedProvider(raw, locks);
      CategoryLocks.attach(provider, locks);
      final category = Category('1', 'Crime', type);
      final item = raw.titles('1').first;
      await locks.setPassword('123456');
      await locks.configureCategory(category, true);
      await locks.configureTitle(item, true);
      Widget catalog(bool active) => MaterialApp(
        home: Scaffold(
          body: SeriesCatalogScreen(
            active: active,
            provider: provider,
            type: type,
            onNavigation: () {},
            onSettings: () {},
          ),
        ),
      );
      await tester.pumpWidget(catalog(true));
      await tester.pumpAndSettle();
      Future<void> selectCrime() async {
        await tap(tester, find.textContaining('Categories:'));
        await tap(tester, find.text('Other Categories'));
        await tap(tester, find.text('Crime'));
        expect(find.byType(LockPasswordDialog), findsOneWidget);
      }

      await selectCrime();
      expect(raw.requested, isNot(contains('1')));
      await unlock(tester);
      expect(locks.visitingCategory(category), isTrue);
      final card = find.byWidgetPredicate(
        (w) => w is SeriesPosterCard && w.item.id == item.id,
      );
      await tap(tester, card);
      await unlock(tester);
      expect(find.byType(DetailsScreen), findsOneWidget);
      expect(locks.visitingItem(item), isTrue);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(locks.visitingItem(item), isFalse);
      await tap(tester, card);
      await tap(tester, find.text('Cancel'));
      expect(find.byType(DetailsScreen), findsNothing);
      if (type == ContentType.movies) {
        await tap(tester, find.text('Catalog'));
      } else {
        await tester.pumpWidget(catalog(false));
        await tester.pumpWidget(catalog(true));
        await tester.pumpAndSettle();
        expect(card, findsNothing);
      }
      expect(locks.visitingCategory(category), isFalse);
      await expectLater(
        provider.getItems(category),
        throwsA(isA<ProviderException>()),
      );
      await selectCrime();
      await tap(tester, find.text('Cancel'));
      expect(locks.visitingCategory(category), isFalse);
      await tester.pumpWidget(const SizedBox());
      provider.dispose();
    });
  }

  testWidgets('Live TV rechecks the PIN after switching categories', (
    tester,
  ) async {
    final provider = BrowserProvider();
    final locks = CategoryLocks.forProvider(provider);
    const sports = Category('sports', 'Sports', ContentType.live);
    await locks.setPassword('123456');
    await locks.configureCategory(sports, true);
    await openBrowser(tester, provider, []);
    Future<void> chooseSports() async {
      await tap(tester, find.byKey(const ValueKey('live-category-selector')));
      // The channel loader animates behind the PIN dialog.
      await tester.tap(find.text('Sports'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byType(LockPasswordDialog), findsOneWidget);
    }

    await chooseSports();
    await unlock(tester);
    expect(find.text('Sports channel'), findsOneWidget);
    await tap(tester, find.text('All Channels'));
    expect(locks.visitingCategory(sports), isFalse);
    await chooseSports();
    await tap(tester, find.text('Cancel'));
    expect(locks.visitingCategory(sports), isFalse);
    await tester.pumpWidget(const SizedBox());
  });
}
