import 'package:flutter/material.dart';
import 'package:iptv_flutter/presentation/settings_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/application/appearance.dart';
import 'package:iptv_flutter/application/watch_history.dart';
import 'package:iptv_flutter/data/video_recordings.dart';
import 'package:iptv_flutter/presentation/dashboard.dart';
import 'package:iptv_flutter/presentation/lock_password_dialog.dart';
import 'package:iptv_flutter/presentation/recordings_library_screen.dart';
import 'parental_recording_controls_test.dart' show MemoryRecordings;
import 'settings_fixture.dart' show settingsSession;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:iptv_flutter/application/category_locks.dart';
import 'package:iptv_flutter/domain/models.dart';

void main() {
  testWidgets('settings cannot bypass hidden or locked recordings', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    final session = settingsSession();
    final provider = session.provider!;
    final locks = CategoryLocks.forProvider(provider);
    final category = CategoryLocks.recordingsCategory(ContentType.live);
    final scope = WatchHistory.forProvider(provider).scope;
    VideoRecordings.attach(scope, MemoryRecordings(scope));
    await locks.setPassword('123456');
    await locks.configureCategory(category, true);
    await locks.setHidden(category, true);
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          session: session,
          appearance: AppAppearance(),
          switchUser: () async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Recordings'));
    await tester.tap(find.text('Recordings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Manage recordings'));
    await tester.pumpAndSettle();
    expect(find.text('This category is hidden.'), findsOneWidget);
    expect(find.byType(RecordingsLibraryScreen), findsNothing);
    await locks.setHidden(category, false);
    for (final label in ['Manage recordings', 'Delete all recordings']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(find.byType(LockPasswordDialog), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(RecordingsLibraryScreen), findsNothing);
      expect(find.text('Delete all recordings?'), findsNothing);
    }
    await tester.pumpWidget(const SizedBox());
    session.dispose();
  });

  testWidgets('dashboard requires a fresh PIN for each Recordings visit', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    final session = settingsSession();
    final provider = session.provider!;
    final locks = CategoryLocks.forProvider(provider);
    final category = CategoryLocks.recordingsCategory(ContentType.live);
    final scope = WatchHistory.forProvider(provider).scope;
    VideoRecordings.attach(scope, MemoryRecordings(scope));
    await locks.setPassword('123456');
    await locks.configureCategory(category, true);
    // An unlock elsewhere in this profile must not authorize a dashboard visit.
    expect(locks.unlock(category, '123456'), isTrue);
    final appearance = AppAppearance();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StreamoraDashboard(
            session: session,
            appearance: appearance,
            onSettings: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final shortcut = find.byIcon(Icons.fiber_manual_record_outlined);
    Future<void> selectRecordings() async {
      final button = tester.widget<TextButton>(
        find.ancestor(of: shortcut, matching: find.byType(TextButton)),
      );
      button.focusNode!.requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(LockPasswordDialog), findsOneWidget);
      expect(find.byType(RecordingsLibraryScreen), findsNothing);
    }

    await selectRecordings();
    await tester.enterText(find.byType(TextField), '000000');
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    expect(find.text('Incorrect lock password.'), findsOneWidget);
    expect(find.byType(RecordingsLibraryScreen), findsNothing);
    await tester.enterText(find.byType(TextField), '123456');
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    expect(find.text('No saved recordings for this account.'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await selectRecordings();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(RecordingsLibraryScreen), findsNothing);
    await locks.setHidden(category, true);
    await tester.pumpAndSettle();
    expect(shortcut, findsNothing);
    await tester.pumpWidget(const SizedBox());
    appearance.dispose();
    session.dispose();
  });

  test(
    'recordings protection is shared by media types and isolated by profile',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final locks = CategoryLocks('recordings-user');
      await locks.load();
      await locks.setPassword('123456');
      final movies = CategoryLocks.recordingsCategory(ContentType.movies);
      final series = CategoryLocks.recordingsCategory(ContentType.series);
      final live = CategoryLocks.recordingsCategory(ContentType.live);
      await locks.configureCategory(movies, true);
      await locks.setHidden(live, true);
      final restored = CategoryLocks('recordings-user');
      await restored.load();
      expect(restored.hasLocks(ContentType.live), isFalse);
      expect(restored.hasHidden(ContentType.live), isFalse);
      const channel = ContentItem(
        id: 'legacy',
        name: 'News',
        type: ContentType.live,
      );
      expect(await restored.visibleItems([channel]), [channel]);
      expect(restored.isLocked(movies), isTrue);
      expect(restored.isLocked(series), isTrue);
      expect(restored.hidden(live), isTrue);
      expect(restored.unlock(movies, '000000'), isFalse);
      expect(restored.unlock(movies, '123456'), isTrue);
      expect(restored.isLocked(live), isFalse);
      expect(restored.hidden(movies), isTrue);
      await restored.setHidden(series, false);
      expect(restored.hidden(live), isFalse);
      final other = CategoryLocks('other-recordings-user');
      await other.load();
      expect(other.configured(movies), isFalse);
      expect(other.hidden(live), isFalse);
    },
  );
}
