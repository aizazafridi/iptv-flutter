import 'dart:async';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Only local storage work enters this queue. Drive and encryption run outside it.
abstract final class LocalStorageGate {
  static Future<void> _tail = Future.value();
  static int revision = 0;
  static void Function(String)? onWrite;
  static Future<T> access<T>(Future<T> Function() action) =>
      onWrite == null ? action() : exclusive(action);
  static Future<T> exclusive<T>(Future<T> Function() action) {
    final result = _tail.then((_) => action());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }
}

class AppStorage extends FlutterSecureStorage {
  const AppStorage();
  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) => LocalStorageGate.access(
    () => super.read(
      key: key,
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    ),
  );
  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) => LocalStorageGate.access(() async {
    await super.write(
      key: key,
      value: value,
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    );
    LocalStorageGate.revision++;
    LocalStorageGate.onWrite?.call(key);
  });
  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) => LocalStorageGate.access(() async {
    await super.delete(
      key: key,
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    );
    LocalStorageGate.revision++;
    LocalStorageGate.onWrite?.call(key);
  });
}
