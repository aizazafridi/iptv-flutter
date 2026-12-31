import 'dart:ui' show PointerDeviceKind;

// Used exclusively by the opt-in Windows debug wrapper.
// ignore: depend_on_referenced_packages
import 'package:device_preview/device_preview.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../application/theme_preferences.dart';
import 'device_classifier.dart';

abstract final class WindowsPreview {
  static const requested = bool.fromEnvironment('DEVICE_PREVIEW');
  static bool get enabled => allowed(
    debug: kDebugMode,
    optIn: requested,
    web: kIsWeb,
    host: defaultTargetPlatform,
  );

  @visibleForTesting
  static bool allowed({
    required bool debug,
    required bool optIn,
    required bool web,
    required TargetPlatform host,
  }) => debug && optIn && !web && host == TargetPlatform.windows;

  static DeviceInfo _desktop(int width, int height) {
    // Device Frame subtracts a Windows title bar from the requested window.
    const bar = GenericDesktopMonitorFramePainter(
      platform: TargetPlatform.windows,
      windowPosition: Rect.zero,
    );
    final size = Size(width.toDouble(), height + bar.barHeight);
    return buildGenericDesktopMonitorDevice(
      platform: TargetPlatform.windows,
      id: 'streamlane-$width-$height',
      name: 'Desktop $width × $height',
      pixelRatio: 1,
      screenSize: size,
      windowPosition: Offset.zero & size,
    );
  }

  // Keep a distinct picker entry even when models share a display and frame.
  static DeviceInfo _model(DeviceInfo frame, String id, String name) =>
      frame.copyWith(
        identifier: DeviceIdentifier(
          TargetPlatform.iOS,
          frame.identifier.type,
          id,
        ),
        name: name,
      );

  static final _air4 = Devices.ios.iPadAir4.copyWith(
    name: 'iPad Air (4th gen)',
    pixelRatio: 2,
    safeAreas: const EdgeInsets.only(top: 24, bottom: 20),
    rotatedSafeAreas: const EdgeInsets.only(top: 24, bottom: 20),
  );

  static Iterable<DeviceInfo> _appleModels() sync* {
    const ios = Devices.ios;
    yield _model(_air4, 'ipad-air-5', 'iPad Air (5th gen)');
    final largeAir = ios.iPad12InchesGen4.copyWith(
      pixelRatio: 2,
      safeAreas: _air4.safeAreas,
      rotatedSafeAreas: _air4.rotatedSafeAreas,
    );
    for (final chip in ['M2', 'M3', 'M4']) {
      yield _model(_air4, 'ipad-air-11-$chip', 'iPad Air 11" ($chip)');
      yield _model(largeAir, 'ipad-air-13-$chip', 'iPad Air 13" ($chip)');
    }
    yield _model(_air4, 'ipad-10', 'iPad (10th gen)');
    yield _model(_air4, 'ipad-a16', 'iPad (A16)');
    yield _model(ios.iPadPro11InchesM4, 'ipad-pro-11-m5', 'iPad Pro 11" (M5)');
    yield _model(ios.iPadPro13InchesM4, 'ipad-pro-13-m5', 'iPad Pro 13" (M5)');

    for (final year in [16, 17]) {
      yield _model(ios.iPhone13, 'iphone-${year}e', 'iPhone ${year}e');
    }
    final pro = ios.iPhone16Pro.copyWith(
      rotatedSafeAreas: const EdgeInsets.symmetric(
        horizontal: 62,
        vertical: 20,
      ),
    );
    final max = ios.iPhone16ProMax.copyWith(
      rotatedSafeAreas: pro.rotatedSafeAreas,
    );
    yield _model(pro, 'iphone-17', 'iPhone 17');
    for (final generation in [17, 18]) {
      yield _model(pro, 'iphone-$generation-pro', 'iPhone $generation Pro');
      yield _model(
        max,
        'iphone-$generation-pro-max',
        'iPhone $generation Pro Max',
      );
    }
    yield buildGenericPhoneDevice(
      platform: TargetPlatform.iOS,
      id: 'iphone-air',
      name: 'iPhone Air',
      screenSize: const Size(420, 912),
      pixelRatio: 3,
      safeAreas: const EdgeInsets.only(top: 68, bottom: 34),
      rotatedSafeAreas: const EdgeInsets.fromLTRB(68, 20, 68, 29),
    );
    // Static viewports only. The preview package cannot simulate folding.
    for (final (display, size) in const [
      ('Cover', Size(466, 678)),
      ('Inner', Size(626, 890)),
    ]) {
      yield buildGenericPhoneDevice(
        platform: TargetPlatform.iOS,
        id: 'iphone-duo-$display',
        name: 'iPhone Duo ($display)',
        screenSize: size,
        pixelRatio: 3,
        safeAreas: pro.safeAreas,
        rotatedSafeAreas: pro.rotatedSafeAreas!,
      );
    }
  }

  static final devices = <DeviceInfo>[
    for (final device in Devices.all)
      if (device.identifier == _air4.identifier) _air4 else device,
    ..._appleModels(),
    buildGenericPhoneDevice(
      platform: TargetPlatform.android,
      id: 'streamlane-large-android',
      name: 'Android phone 412 × 915',
      screenSize: const Size(412, 915),
      safeAreas: const EdgeInsets.only(top: 28, bottom: 24),
      rotatedSafeAreas: const EdgeInsets.only(left: 28, bottom: 24),
    ),
    buildGenericPhoneDevice(
      platform: TargetPlatform.iOS,
      id: 'streamlane-small',
      name: 'Small phone 320 × 568',
      screenSize: const Size(320, 568),
      safeAreas: const EdgeInsets.only(top: 20),
    ),
    buildGenericTabletDevice(
      platform: TargetPlatform.iOS,
      id: 'streamlane-mini',
      name: 'iPad mini 744 × 1133',
      screenSize: const Size(744, 1133),
      safeAreas: const EdgeInsets.only(top: 24, bottom: 20),
      rotatedSafeAreas: const EdgeInsets.only(top: 24, bottom: 20),
    ),
    buildGenericTabletDevice(
      platform: TargetPlatform.android,
      id: 'streamlane-tablet',
      name: 'Tablet 600 × 960',
      screenSize: const Size(600, 960),
      safeAreas: const EdgeInsets.only(top: 24, bottom: 24),
      rotatedSafeAreas: const EdgeInsets.only(top: 24, bottom: 24),
    ),
    _desktop(1366, 768),
    _desktop(1920, 1080),
  ];

  static Widget wrap(Widget child, {bool dark = true}) => !enabled
      ? child
      : DevicePreview(
          storage: _MemoryStorage(dark),
          devices: devices,
          defaultDevice: _air4,
          builder: (_) => child,
        );

  static bool active(BuildContext context) => DevicePreview.isEnabled(context);

  static bool tablet(BuildContext context) =>
      DevicePreview.selectedDevice(context).identifier.type ==
      DeviceType.tablet;

  static Presentation presentation(BuildContext context) {
    final id = DevicePreview.selectedDevice(context).identifier;
    return switch (id.type) {
      DeviceType.phone || DeviceType.tablet => Presentation.touch,
      DeviceType.desktop || DeviceType.laptop => Presentation.desktop,
      _ => DeviceClassifier.classify(id.platform),
    };
  }

  static Locale? locale(BuildContext context) => DevicePreview.locale(context);

  static ThemePreferences palette(
    BuildContext context,
    ThemePreferences prefs,
  ) {
    final light = MediaQuery.platformBrightnessOf(context) == Brightness.light;
    if (light == (prefs.palette == AppPalette.arctic)) return prefs;
    return prefs.withValue(
      'themeId',
      (light ? AppPalette.arctic : AppPalette.classic).id,
    );
  }

  static Widget compose(BuildContext context, Widget child) {
    final behavior = ScrollConfiguration.of(context);
    // The package's appBuilder sets Theme.platform to the simulated OS.
    // Restore the real app theme inside it: Drive uses that value for OAuth.
    return DevicePreview.appBuilder(
      context,
      Theme(
        data: Theme.of(context).copyWith(platform: defaultTargetPlatform),
        child: ScrollConfiguration(
          behavior: presentation(context) == Presentation.touch
              ? behavior.copyWith(
                  dragDevices: {
                    ...behavior.dragDevices,
                    PointerDeviceKind.mouse,
                  },
                )
              : behavior,
          child: child,
        ),
      ),
    );
  }
}

class _MemoryStorage extends NoDevicePreviewStorage {
  final bool dark;
  const _MemoryStorage(this.dark);

  @override
  Future<DevicePreviewData> load() async => DevicePreviewData(
    isDarkMode: dark,
    locale: WidgetsBinding.instance.platformDispatcher.locale.toString(),
  );
}
