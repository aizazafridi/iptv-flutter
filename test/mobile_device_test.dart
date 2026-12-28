import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/core/device/device_classifier.dart';
import 'package:iptv_flutter/presentation/mobile/mobile_layout.dart';

void main() {
  testWidgets('iPhone and iPad use touch without the Android TV bridge', (
    tester,
  ) async {
    const channel = MethodChannel('streamora/drive');
    final messenger = tester.binding.defaultBinaryMessenger;
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (_) async {
      calls++;
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    expect(await DeviceClassifier.initialize(), Presentation.touch);
    expect(await DeviceClassifier.tvCapability(), isNull);
    expect(calls, 0);
    expect(MobileLayout.classify(const Size(393, 852)), TouchWidth.compact);
    expect(MobileLayout.classify(const Size(820, 1180)), TouchWidth.medium);
    expect(MobileLayout.classify(const Size(1180, 820)), TouchWidth.expanded);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  test('logical breakpoints and short windows', () {
    for (final entry in {
      const Size(599, 900): TouchWidth.compact,
      const Size(600, 900): TouchWidth.medium,
      const Size(839, 900): TouchWidth.medium,
      const Size(840, 900): TouchWidth.expanded,
      const Size(1199, 900): TouchWidth.expanded,
      const Size(1200, 900): TouchWidth.large,
      const Size(844, 390): TouchWidth.compact,
    }.entries) {
      expect(MobileLayout.classify(entry.key), entry.value);
    }
  });
  testWidgets('Startup resolves Android TV capability once per session', (
    tester,
  ) async {
    const channel = MethodChannel('streamora/drive');
    final messenger = tester.binding.defaultBinaryMessenger;
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'isTV');
      calls++;
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    expect(await DeviceClassifier.initialize(), Presentation.television);
    expect(await DeviceClassifier.tvCapability(), true);
    expect(calls, 1);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  test(
    'Only native TV capability selects television, independent of viewport and peripherals',
    () {
      for (final tv in [true, false, null]) {
        expect(
          DeviceClassifier.classify(TargetPlatform.android, television: tv),
          tv == true ? Presentation.television : Presentation.touch,
        );
      }
      expect(DeviceClassifier.classify(TargetPlatform.iOS), Presentation.touch);
      expect(
        DeviceClassifier.classify(TargetPlatform.windows),
        Presentation.desktop,
      );
      expect(
        DeviceClassifier.classify(TargetPlatform.android, web: true),
        Presentation.web,
      );
    },
  );
  test('phone and tablet layouts reserve gutters at every width', () {
    for (final w in [320, 360, 390, 412, 480, 600, 768, 1024]) {
      for (final size in [Size(w.toDouble(), 1100), Size(1100, w.toDouble())]) {
        final grid = MobileLayout(MediaQueryData(size: size));
        expect(grid.expanded, w >= 600);
        expect(
          (grid.poster + 10) * grid.columns - 10 + 2 * grid.pad,
          lessThanOrEqualTo(size.width + .01),
        );
      }
    }
  });
}
