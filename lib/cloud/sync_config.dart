import 'package:flutter/foundation.dart';

bool supportsDriveSync(TargetPlatform platform) =>
    !kIsWeb &&
    (platform == TargetPlatform.android || platform == TargetPlatform.windows);

/// TV application credentials are public application configuration, not secrets.
/// Never use a Web client or service account here.
abstract final class GoogleTvConfig {
  static const clientId = String.fromEnvironment('GOOGLE_TV_CLIENT_ID');
  static const clientSecret = String.fromEnvironment('GOOGLE_TV_CLIENT_SECRET');
  static const scope = 'https://www.googleapis.com/auth/drive.appdata';
  static bool get configured => clientId.isNotEmpty && clientSecret.isNotEmpty;
}

class SyncException implements Exception {
  final String message;
  final bool reconnect, retryable;
  final int? retryAfterSeconds;
  const SyncException(
    this.message, {
    this.reconnect = false,
    this.retryable = false,
    this.retryAfterSeconds,
  });
  @override
  String toString() => message;
}
