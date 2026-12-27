import '../core/device/device_classifier.dart';
import 'dart:async';
import 'package:flutter/services.dart';
import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'sync_config.dart';
import 'google_desktop.dart';

class DeviceAuthorization {
  final String deviceCode, userCode, verificationUrl;
  final DateTime expires;
  final int interval;
  DeviceAuthorization(
    this.deviceCode,
    this.userCode,
    this.verificationUrl,
    this.expires,
    this.interval,
  );
  String? completeUrl;
  bool cancelled = false;
  void cancel() => cancelled = true;
}

class GoogleTvAuth {
  http.Client client;
  final FlutterSecureStorage storage;
  final String clientId, clientSecret;
  final GoogleDesktop? desktopClient;
  final DateTime Function() now;
  final Future<void> Function(Duration) sleep;
  static const tokenKey = 'cloud_sync_tokens_v1';
  Map<String, dynamic>? _tokens;
  int _generation = 0;
  Future<String>? _refreshing;
  Future<void> _tokenWrites = Future.value();
  GoogleTvAuth(
    this.client,
    this.storage, {
    this.desktopClient,
    this.clientId = GoogleTvConfig.clientId,
    this.clientSecret = GoogleTvConfig.clientSecret,
    DateTime Function()? now,
    Future<void> Function(Duration)? sleep,
  }) : now = now ?? DateTime.now,
       sleep = sleep ?? Future<void>.delayed;
  bool get connected => _tokens != null;
  Future<void> load() async {
    final raw = await storage.read(key: tokenKey);
    if (raw == null) {
      _tokens = null;
      return;
    }
    try {
      final tokens = Map<String, dynamic>.from(jsonDecode(raw));
      if (tokens['access_token'] is! String ||
          (tokens['access_token'] as String).isEmpty ||
          (tokens['mobile'] != true &&
              (tokens['refresh_token'] is! String ||
                  (tokens['refresh_token'] as String).isEmpty)) ||
          tokens['expires'] is! String ||
          DateTime.tryParse(tokens['expires']) == null) {
        throw const FormatException();
      }
      _tokens = tokens;
    } catch (_) {
      // Corrupt authentication is recoverable by connecting again; never clear
      // IPTV configuration or cloud files as a consequence.
      await storage.delete(key: tokenKey);
      _tokens = null;
    }
  }

  Future<Map<String, dynamic>> _post(
    String path,
    Map<String, String> body,
  ) async {
    try {
      final response = await client
          .post(Uri.https('oauth2.googleapis.com', path), body: body)
          .timeout(const Duration(seconds: 25));
      if (response.bodyBytes.length > 65536) throw const FormatException();
      if (response.statusCode == 429 || response.statusCode >= 500) {
        return {
          'error': 'temporarily_unavailable',
          'retry_after': int.tryParse(response.headers['retry-after'] ?? ''),
        };
      }
      final data = Map<String, dynamic>.from(jsonDecode(response.body));
      return data;
    } on SyncException {
      rethrow;
    } catch (_) {
      throw const SyncException(
        'Google is unreachable. Your data is still saved on this device.',
        retryable: true,
      );
    }
  }

  Future<DeviceAuthorization> begin() async {
    if (clientId.isEmpty || clientSecret.isEmpty) {
      throw const SyncException(
        'This build needs GOOGLE_TV_CLIENT_ID and GOOGLE_TV_CLIENT_SECRET configured.',
      );
    }
    final data = await _post('/device/code', {
      'client_id': clientId,
      'scope': GoogleTvConfig.scope,
    });
    if (data['error'] != null || data['error_code'] != null) {
      throw const SyncException(
        'Google could not start authorization. Check the TV OAuth client and try again.',
      );
    }
    final url = Uri.tryParse(
      (data['verification_url'] ?? data['verification_uri']) as String? ?? '',
    );
    final duration = data['expires_in'];
    final interval = data['interval'];
    if (url == null ||
        url.scheme != 'https' ||
        !(url.host == 'google.com' || url.host.endsWith('.google.com')) ||
        duration is! int ||
        duration <= 0 ||
        duration > 3600 ||
        interval is! int ||
        interval <= 0 ||
        interval > 300 ||
        data['device_code'] is! String ||
        data['user_code'] is! String) {
      throw const SyncException(
        'Google returned an invalid authorization response.',
      );
    }
    final complete = Uri.tryParse(
      data['verification_url_complete'] ??
          data['verification_uri_complete'] ??
          '',
    );
    return DeviceAuthorization(
        data['device_code'],
        data['user_code'],
        url.toString(),
        now().add(Duration(seconds: duration)),
        interval,
      )
      ..completeUrl =
          complete?.scheme == 'https' &&
              (complete!.host == 'google.com' ||
                  complete.host.endsWith('.google.com'))
          ? complete.toString()
          : null;
  }

  Future<bool> authorize(DeviceAuthorization request) async {
    final generation = _generation;
    var interval = request.interval;
    var failures = 0;
    while (!request.cancelled &&
        generation == _generation &&
        now().isBefore(request.expires)) {
      await sleep(Duration(seconds: interval));
      if (request.cancelled || generation != _generation) return false;
      if (!now().isBefore(request.expires)) break;
      Map<String, dynamic> data;
      try {
        data = await _post('/token', {
          'client_id': clientId,
          'client_secret': clientSecret,
          'device_code': request.deviceCode,
          'grant_type': 'urn:ietf:params:oauth:grant-type:device_code',
        });
      } on SyncException {
        if (++failures > 4) rethrow;
        interval = (interval * 2).clamp(request.interval, 300);
        continue;
      }
      if (request.cancelled || generation != _generation) return false;
      switch (data['error']) {
        case 'authorization_pending':
          continue;
        case 'slow_down':
          interval += 5;
          continue;
        case 'temporarily_unavailable':
          if (++failures > 4) {
            throw const SyncException(
              'Google is busy. Please try connecting later.',
              retryable: true,
            );
          }
          interval = (interval * 2).clamp(request.interval, 300);
          final retryAfter = data['retry_after'];
          if (retryAfter is int && retryAfter > interval) interval = retryAfter;
          continue;
        case 'access_denied':
          throw const SyncException('Google authorization was declined.');
        case 'expired_token':
          throw const SyncException(
            'The authorization code expired. Connect again.',
          );
        case null:
          if (data['refresh_token'] is! String ||
              !(data['scope'] as String? ?? '')
                  .split(' ')
                  .contains(GoogleTvConfig.scope)) {
            throw const SyncException(
              'Google did not grant private Drive access. Connect again.',
            );
          }
          if (data['access_token'] is! String) {
            throw const SyncException('Missing Google grant.');
          }
          final identity = await _identity(data['access_token']);
          if (request.cancelled) return false;
          await _save({...data, ...identity}, generation);
          if (request.cancelled) {
            await disconnect();
            return false;
          }
          return true;
        default:
          throw const SyncException(
            'Google authorization failed. Check the TV OAuth configuration.',
          );
      }
    }
    if (request.cancelled || generation != _generation) return false;
    throw const SyncException('The authorization code expired. Connect again.');
  }

  Future<void> _save(Map<String, dynamic> data, int generation) {
    final write = _tokenWrites.then((_) async {
      if (generation != _generation) {
        throw const SyncException('Google Drive disconnected.');
      }
      if (data['access_token'] is! String ||
          (data['access_token'] as String).isEmpty ||
          data['expires_in'] is! int ||
          data['expires_in'] <= 0) {
        throw const SyncException(
          'Google returned invalid credentials. Reconnect.',
          reconnect: true,
        );
      }
      final next = <String, dynamic>{
        ...?_tokens,
        'account': data['account'] ?? _tokens?['account'],
        'email': data['email'] ?? _tokens?['email'],
        'mobile': data['mobile'] == true,
        'desktop': data['desktop'] ?? _tokens?['desktop'] ?? false,
        'access_token': data['access_token'],
        'refresh_token': data['refresh_token'] ?? _tokens?['refresh_token'],
        'expires': now()
            .add(Duration(seconds: data['expires_in'] as int))
            .toIso8601String(),
      };
      await storage.write(key: tokenKey, value: jsonEncode(next));
      if (generation == _generation) _tokens = next;
    });
    _tokenWrites = write.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return write;
  }

  Future<String> accessToken({bool force = false}) async {
    final tokens = _tokens;
    if (tokens == null) {
      throw const SyncException(
        'Reconnect Google Drive to continue.',
        reconnect: true,
      );
    }
    if (!force &&
        DateTime.parse(
          tokens['expires'],
        ).isAfter(now().add(const Duration(minutes: 1)))) {
      return tokens['access_token'] as String;
    }
    return _refreshing ??= _refresh().whenComplete(() => _refreshing = null);
  }

  static const channel = MethodChannel('streamora/drive');
  String? get account => _tokens?['email'] ?? _tokens?['account'];
  Future<bool> isTV() async => await DeviceClassifier.tvCapability() ?? false;

  Future<Map<String, dynamic>> _identity(String token) async {
    try {
      final response = await client
          .get(
            Uri.https('www.googleapis.com', '/drive/v3/about', {
              'fields': 'user(permissionId,emailAddress)',
            }),
            headers: {'Authorization': 'Bearer $token'},
          )
          .timeout(const Duration(seconds: 20));
      if (response.statusCode == 403) {
        throw const SyncException(
          'Enable the Google Drive API in the OAuth project and retry.',
        );
      }
      final user = jsonDecode(response.body)['user'];
      if (user['permissionId'] is! String || user['permissionId'].isEmpty) {
        throw const FormatException();
      }
      if (_tokens?['account'] != null &&
          user['permissionId'] != _tokens!['account']) {
        throw const SyncException(
          'The selected Google account changed. Disconnect and confirm a new connection.',
          reconnect: true,
        );
      }
      return {'account': user['permissionId'], 'email': user['emailAddress']};
    } on SyncException {
      rethrow;
    } catch (_) {
      throw const SyncException(
        'Cannot verify Google Drive account. Retry when online.',
        retryable: true,
      );
    }
  }

  Future<void> authorizeDesktop(
    Future<void> cancel, {
    Future<bool> Function(Uri)? open,
    void Function(Uri?)? onBrowserLink,
  }) async {
    final generation = _generation;
    final config = desktopClient ?? await GoogleDesktop.load();
    final fields = await config.signIn(
      cancel: cancel,
      open: open,
      onBrowserLink: onBrowserLink,
    );
    final data = await _post('/token', fields);
    if (data['access_token'] is! String ||
        data['refresh_token'] is! String ||
        (data['refresh_token'] as String).isEmpty ||
        !(data['scope'] as String? ?? '')
            .split(' ')
            .contains(GoogleTvConfig.scope)) {
      throw const SyncException(
        'Google did not grant offline Drive access. Check the Desktop OAuth client and consent, then reconnect.',
      );
    }
    final identity = await _identity(data['access_token']);
    await _save({...data, ...identity, 'desktop': true}, generation);
  }

  Future<void> authorizeMobile({bool interactive = true}) async {
    final generation = _generation;
    String? token;
    try {
      token = await channel.invokeMethod<String>('authorize', {
        'interactive': interactive,
        if (!interactive) 'clear': _tokens?['access_token'],
      });
    } catch (_) {
      throw SyncException(
        'Google authorization cancelled or unavailable. Phones and tablets require Google Play services and a registered signing certificate.',
        reconnect: !interactive,
      );
    }
    if (token == null || token.isEmpty) {
      throw const SyncException(
        'Google authorization expired.',
        reconnect: true,
      );
    }
    final identity = await _identity(token);
    await _save({
      'access_token': token,
      'mobile': true,
      'expires_in': 3600,
      ...identity,
    }, generation);
  }

  Future<String> _refresh() async {
    if (_tokens?['mobile'] == true) {
      await authorizeMobile(interactive: false);
      return _tokens!['access_token'];
    }
    final generation = _generation;
    final tokens = _tokens!;
    final desktop = tokens['desktop'] == true
        ? desktopClient ?? await GoogleDesktop.load()
        : null;
    final data = await _post('/token', {
      'client_id': desktop?.id ?? clientId,
      'client_secret': desktop?.secret ?? clientSecret,
      'refresh_token': tokens['refresh_token'] as String,
      'grant_type': 'refresh_token',
    });
    if (generation != _generation) {
      throw const SyncException('Google Drive disconnected.');
    }
    if (data['error'] == 'temporarily_unavailable') {
      throw SyncException(
        'Google is busy. Please retry later.',
        retryable: true,
        retryAfterSeconds: data['retry_after'] as int?,
      );
    }
    if (data['error'] != null) {
      throw const SyncException(
        'Google access expired or was revoked. Reconnect to continue.',
        reconnect: true,
      );
    }
    await _save(data, generation);
    if (generation != _generation) {
      throw const SyncException('Google Drive disconnected.');
    }
    return _tokens!['access_token'] as String;
  }

  Future<void> disconnect({bool revoke = false}) async {
    _generation++;
    await _tokenWrites;
    final token = _tokens?['refresh_token'] ?? _tokens?['access_token'];
    await storage.delete(key: tokenKey);
    _tokens = null;
    if (revoke && token is String) {
      final response = await client
          .post(
            Uri.https('oauth2.googleapis.com', '/revoke'),
            body: {'token': token},
          )
          .timeout(const Duration(seconds: 25));
      if (response.statusCode != 200) {
        throw const SyncException(
          'Google did not confirm revocation. Retry, or disconnect this device only.',
        );
      }
    }
  }
}
