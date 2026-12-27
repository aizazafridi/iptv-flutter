import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:url_launcher/url_launcher.dart';
import 'sync_config.dart';

class GoogleDesktop {
  final String id, secret;
  const GoogleDesktop(this.id, this.secret);

  static Future<GoogleDesktop> load() async {
    const id = String.fromEnvironment('GOOGLE_DESKTOP_CLIENT_ID');
    const secret = String.fromEnvironment('GOOGLE_DESKTOP_CLIENT_SECRET');
    if (id.isNotEmpty && secret.isNotEmpty) {
      return const GoogleDesktop(id, secret);
    }
    final home = Platform.environment['USERPROFILE'];
    if (home != null) {
      final file = File('$home/stremora-google-desktop.json');
      if (await file.exists()) {
        try {
          final data = jsonDecode(await file.readAsString())['installed'];
          final client = GoogleDesktop(
            data['client_id'],
            data['client_secret'],
          );
          if (client.id.isNotEmpty &&
              client.secret.isNotEmpty &&
              (data['redirect_uris'] as List).contains('http://localhost')) {
            return client;
          }
        } catch (_) {
          /* Report configuration errors without logging the file. */
        }
      }
    }
    throw const SyncException(
      'Save the Google Desktop app OAuth JSON as %USERPROFILE%\\stremora-google-desktop.json and reconnect.',
    );
  }

  static String _base64(List<int> bytes) =>
      base64UrlEncode(bytes).replaceAll('=', '');
  static String _random() {
    final random = Random.secure();
    return _base64(List.generate(32, (_) => random.nextInt(256)));
  }

  Future<Map<String, String>> signIn({
    required Future<void> cancel,
    Future<bool> Function(Uri)? open,
    void Function(Uri?)? onBrowserLink,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final state = _random(), verifier = _random();
    final redirect = 'http://127.0.0.1:${server.port}/';
    final response = Completer<String>();
    try {
      server.listen((request) async {
        final query = request.uri.queryParameters;
        final out = request.response;
        out.headers.set('Cache-Control', 'no-store');
        out.headers.set('Referrer-Policy', 'no-referrer');
        out.headers.contentType = ContentType.text;
        final valid =
            request.method == 'GET' &&
            request.uri.path == '/' &&
            request.headers.host == '127.0.0.1' &&
            query['state'] == state;
        if (!valid || response.isCompleted) {
          out.statusCode = 400;
          out.write('Invalid or expired sign-in request.');
        } else {
          out.write(
            'Return to Stremora to finish connecting. You can close this tab.',
          );
        }
        try {
          await out.close();
        } catch (_) {}
        if (valid && !response.isCompleted) {
          response.complete(query['code'] ?? '');
        }
      });
      final url = Uri.https('accounts.google.com', '/o/oauth2/v2/auth', {
        'client_id': id,
        'redirect_uri': redirect,
        'response_type': 'code',
        'scope': GoogleTvConfig.scope,
        'access_type': 'offline',
        'prompt': 'consent',
        'state': state,
        'code_challenge_method': 'S256',
        'code_challenge': _base64(sha256.convert(ascii.encode(verifier)).bytes),
      });
      // A second browser must use the same state, PKCE verifier and port.
      // Never expose the callback URL (which carries the authorization code).
      onBrowserLink?.call(url);
      final String code;
      try {
        if (!await (open?.call(url) ??
            launchUrl(url, mode: LaunchMode.externalApplication))) {
          throw const SyncException(
            'Cannot open the default browser for Google sign-in.',
          );
        }
        code = await Future.any([
          response.future,
          cancel.then((_) => ''),
        ]).timeout(const Duration(minutes: 5), onTimeout: () => '');
      } finally {
        onBrowserLink?.call(null);
      }
      if (code.isEmpty) {
        throw const SyncException(
          'Google sign-in cancelled or expired. Connect again to retry.',
        );
      }
      return {
        'client_id': id,
        'client_secret': secret,
        'code': code,
        'redirect_uri': redirect,
        'code_verifier': verifier,
        'grant_type': 'authorization_code',
      };
    } finally {
      await server.close(force: true);
    }
  }
}
