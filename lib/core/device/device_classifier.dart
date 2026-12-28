import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';

enum Presentation { television, touch, desktop, web }

class DeviceClassifier {
  static const _platform = MethodChannel('streamora/drive');
  static Future<bool?>? _session;
  static Future<bool?> tvCapability() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return Future<bool?>.value(null);
    }
    return _session ?? _read();
  }
  static Future<bool?> _read() async {
    try {
      return await _platform.invokeMethod<bool>('isTV');
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  static Future<Presentation> initialize() async {
    final tv = !kIsWeb && defaultTargetPlatform == TargetPlatform.android
        ? await (_session ??= _read())
        : null;
    return classify(defaultTargetPlatform, web: kIsWeb, television: tv);
  }

  static Presentation classify(
    TargetPlatform platform, {
    bool web = false,
    bool? television,
  }) {
    if (web) return Presentation.web;
    if (platform == TargetPlatform.android && television == true) {
      return Presentation.television;
    }
    if (platform == TargetPlatform.android || platform == TargetPlatform.iOS) {
      return Presentation.touch;
    }
    return Presentation.desktop;
  }
}

class TouchScope extends InheritedWidget {
  const TouchScope({super.key, required super.child});
  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TouchScope>() != null;
  @override
  bool updateShouldNotify(TouchScope oldWidget) => false;
}
