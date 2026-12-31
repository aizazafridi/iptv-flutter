import 'package:device_preview/device_preview.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/cloud/cloud_sync.dart';
import 'package:iptv_flutter/core/device/device_classifier.dart';
import 'package:iptv_flutter/core/device/windows_preview.dart';
import 'package:iptv_flutter/main.dart';
import 'package:iptv_flutter/presentation/home_screen.dart';
import 'package:iptv_flutter/presentation/mobile/mobile_layout.dart';

void main() {
  const requested = bool.fromEnvironment('DEVICE_PREVIEW');
  test('disabled by default and in profile, release and web builds', () {
    bool allowed({bool debug = true, bool optIn = false, bool web = false}) =>
        WindowsPreview.allowed(
          debug: debug,
          optIn: optIn,
          web: web,
          host: TargetPlatform.windows,
        );
    expect(allowed(), isFalse);
    expect(allowed(optIn: true), isTrue);
    expect(allowed(optIn: true, debug: false), isFalse);
    expect(allowed(optIn: true, web: true), isFalse);
  });
  testWidgets('only opted-in debug Windows can wrap the app', (tester) async {
    const child = SizedBox();
    final windows = defaultTargetPlatform == TargetPlatform.windows;
    expect(WindowsPreview.enabled, windows && requested && kDebugMode);
    final app = WindowsPreview.wrap(child);
    if (windows && requested && kDebugMode) {
      expect(app, isA<DevicePreview>());
    } else {
      expect(app, same(child));
    }
    expect(
      DeviceClassifier.classify(TargetPlatform.android, television: true),
      Presentation.television,
    );
    expect(
      DeviceClassifier.classify(TargetPlatform.windows),
      Presentation.desktop,
    );
  }, variant: TargetPlatformVariant.all());

  test('Apple models have distinct IDs even with identical screens', () {
    final apple = WindowsPreview.devices.where(
      (d) => d.identifier.platform == TargetPlatform.iOS,
    );
    expect(apple.map((d) => d.identifier).toSet(), hasLength(apple.length));
    final models = {for (final d in apple) d.name: d};
    for (final (name, size) in [
      for (final gen in [4, 5])
        ('iPad Air (${gen}th gen)', const Size(820, 1180)),
      for (final chip in ['M2', 'M3', 'M4']) ...[
        ('iPad Air 11" ($chip)', const Size(820, 1180)),
        ('iPad Air 13" ($chip)', const Size(1024, 1366)),
      ],
      ('iPhone 16', const Size(393, 852)),
      ('iPhone 16 Plus', const Size(430, 932)),
      ('iPhone 16e', const Size(390, 844)),
      ('iPhone 17e', const Size(390, 844)),
      ('iPhone Air', const Size(420, 912)),
      ('iPhone 17', const Size(402, 874)),
      for (final gen in [16, 17, 18]) ...[
        ('iPhone $gen Pro', const Size(402, 874)),
        ('iPhone $gen Pro Max', const Size(440, 956)),
      ],
    ]) {
      expect(models[name]?.screenSize, size, reason: name);
      expect(models[name]?.pixelRatio, name.startsWith('iPad') ? 2 : 3);
      expect(models[name]?.rotatedSafeAreas, isNotNull);
    }
  });

  test('every requested logical viewport is available', () {
    expect(
      WindowsPreview.devices.map((d) => d.screenSize),
      containsAll(const [
        Size(320, 568),
        Size(375, 667),
        Size(393, 852),
        Size(430, 932),
        Size(360, 800),
        Size(744, 1133),
        Size(820, 1180),
        Size(834, 1210),
        Size(1032, 1376),
        Size(600, 960),
        Size(800, 1280),
        Size(1366, 768),
        Size(1920, 1080),
      ]),
    );
  });

  testWidgets(
    'real Windows app keeps the session and host when changing presets',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      tester.view.physicalSize = const Size(1500, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      try {
        final host = await DeviceClassifier.initialize();
        expect(host, Presentation.desktop);
        await tester.pumpWidget(
          WindowsPreview.wrap(StreamlaneApp(presentation: host)),
        );
        await tester.pumpAndSettle();
        final home = find.byType(HomeScreen);
        BuildContext context() => tester.element(home);
        final session = tester.widget<HomeScreen>(home).session;
        final nav = Navigator.of(context());
        expect(TouchScope.of(context()), requested && kDebugMode);
        if (!requested || !kDebugMode) {
          expect(find.byType(DevicePreview), findsNothing);
          return;
        }
        await tester.tap(find.text('iPad Air (4th gen)'));
        await tester.pumpAndSettle();
        for (final name in [
          'iPhone 16',
          'iPhone 17 Pro',
          'iPad Air 13" (M4)',
        ]) {
          final tile = find.text(name);
          expect(find.text('Device model'), findsOneWidget, reason: name);
          final picker = Scrollable.of(
            tester.element(find.byType(ListTile).first),
          );
          await tester.scrollUntilVisible(
            tile,
            220,
            scrollable: find.byWidget(picker.widget),
          );
          await tester.pumpAndSettle();
          await tester.tap(tile);
          await tester.pumpAndSettle();
          expect(
            tester.widget<DeviceFrame>(find.byType(DeviceFrame)).device.name,
            name,
          );
        }
        await tester.tap(find.byType(BackButton).last);
        await tester.pumpAndSettle();
        Future<void> select(Size size, bool touch) async {
          final preset = WindowsPreview.devices.firstWhere(
            (d) => d.screenSize == size,
          );
          DevicePreview.selectDevice(context(), preset.identifier);
          await tester.pumpAndSettle();
          expect(MediaQuery.sizeOf(context()), size);
          expect(TouchScope.of(context()), touch);
          expect(defaultTargetPlatform, TargetPlatform.windows);
          expect(Theme.of(context()).platform, TargetPlatform.windows);
          expect(tester.widget<HomeScreen>(home).session, same(session));
          expect(Navigator.of(context()), same(nav));
        }

        await select(const Size(393, 852), true);
        expect(MediaQuery.paddingOf(context()).top, greaterThan(0));
        expect(MediaQuery.devicePixelRatioOf(context()), 3);
        await tester.tap(find.byKey(const Key('keyboard')));
        await tester.pumpAndSettle();
        expect(MediaQuery.viewInsetsOf(context()).bottom, greaterThan(0));
        await tester.tap(find.byKey(const Key('keyboard')));
        await tester.pumpAndSettle();
        final original = Theme.of(context()).brightness;
        await tester.tap(find.byKey(const Key('theme')));
        await tester.pumpAndSettle();
        expect(Theme.of(context()).brightness, isNot(original));
        await tester.tap(find.byKey(const Key('theme')));
        await tester.pumpAndSettle();
        await select(const Size(360, 800), true);
        await select(const Size(600, 960), true);
        await select(const Size(820, 1180), true);
        expect(
          MobileLayout.classify(MediaQuery.sizeOf(context())),
          TouchWidth.medium,
        );
        await tester.tap(find.text('Orientation'));
        await tester.pumpAndSettle();
        expect(MediaQuery.sizeOf(context()), const Size(1180, 820));
        expect(
          MobileLayout.classify(MediaQuery.sizeOf(context())),
          TouchWidth.expanded,
        );
        await tester.tap(find.text('Orientation'));
        await tester.pumpAndSettle();
        await select(const Size(1032, 1376), true);
        nav.push(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('Probe route')),
          ),
        );
        await tester.pumpAndSettle();
        DevicePreview.selectDevice(
          tester.element(find.text('Probe route')),
          Devices.windows.laptop.identifier,
        );
        await tester.pumpAndSettle();
        expect(find.text('Probe route'), findsOneWidget);
        expect(
          TouchScope.of(tester.element(find.text('Probe route'))),
          isFalse,
        );
        nav.pop();
        await tester.pumpAndSettle();
        await select(const Size(1366, 768), false);
        await select(const Size(1920, 1080), false);
        await select(const Size(320, 568), true);
      } finally {
        await tester.pumpWidget(const SizedBox());
        CloudSync.instance.dispose();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
