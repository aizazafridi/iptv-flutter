import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:iptv_flutter/application/appearance.dart';
import 'package:iptv_flutter/application/category_locks.dart';
import 'package:iptv_flutter/domain/models.dart';
import 'package:iptv_flutter/presentation/settings_screen.dart';
import 'package:iptv_flutter/presentation/category_lock_settings_screen.dart';
import 'profiles_locks_test.dart' show CatalogFixture;
import 'settings_fixture.dart';

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  testWidgets('Settings menu stays visible as the active panel changes', (
    tester,
  ) async {
    final session = settingsSession();
    final appearance = AppAppearance();
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          session: session,
          appearance: appearance,
          switchUser: () async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Profiles'), findsOneWidget);
    expect(find.text('Seek interval'), findsNothing);
    await tester.ensureVisible(find.text('About'));
    await tester.tap(find.text('About'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'This product uses the TMDB API but is not endorsed or certified by TMDB.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Playback'));
    await tester.pumpAndSettle();
    expect(find.text('Seek interval'), findsOneWidget);
    expect(find.text('Profiles'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('Profiles'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    session.dispose();
    appearance.dispose();
  });
  testWidgets('remote reaches PIN from Hide and retains focus after saving', (
    tester,
  ) async {
    final provider = CatalogFixture();
    final locks = CategoryLocks('pin-focus');
    CategoryLocks.attach(provider, locks);
    await locks.setPassword('123456');
    await tester.pumpWidget(
      MaterialApp(
        home: CategoryLockSettingsScreen(
          provider: provider,
          type: ContentType.movies,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final hide = tester.widget<Switch>(find.byType(Switch).at(0));
    hide.focusNode!.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    final pin = tester.widget<Switch>(find.byType(Switch).at(1));
    expect(pin.focusNode!.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(
      locks.configured(const Category('7', '', ContentType.movies)),
      isTrue,
    );
    expect(pin.focusNode!.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(hide.focusNode!.hasPrimaryFocus, isTrue);
    await tester.pumpWidget(const SizedBox());
    provider.dispose();
  });
}
