import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/cloud/cloud_sync.dart';
import 'package:iptv_flutter/cloud/sync_categories.dart';
import 'package:iptv_flutter/presentation/cloud_sync_settings.dart';

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  testWidgets(
    'Windows exposes choices before login and confirms video transfers',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.windows),
          home: const Scaffold(
            body: SingleChildScrollView(child: CloudSyncSettings()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Connect to Google Drive'), findsOneWidget);
      await tester.tap(find.text('What to sync'));
      await tester.pumpAndSettle();
      for (final option in SyncCategory.values) {
        expect(find.text(option.label), findsOneWidget);
      }
      await tester.tap(find.text('Recordings'));
      await tester.pumpAndSettle();
      expect(find.text('Sync recordings?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(
        CloudSync.instance.selection.enabled,
        isNot(contains(SyncCategory.recordings)),
      );
      await tester.pumpWidget(const SizedBox());
      CloudSync.instance.dispose();
    },
  );
}
