import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'google_tv_auth.dart';
import 'sync_config.dart';
import 'sync_crypto.dart';
import 'sync_document.dart';

class DriveSyncFile {
  final String id, name, version;
  final int size;
  DriveSyncFile(this.id, this.name, this.version, this.size);
}

/// Append-only batches avoid read/modify/write races entirely. No shared file
/// is overwritten and no assumption is made about Drive conditional PATCH.
class DriveSyncStore {
  final http.Client client;
  final GoogleTvAuth auth;
  DriveSyncStore(this.client, this.auth);
  Future<String> request(
    String method,
    Uri uri, {
    String? body,
    String? contentType,
    int limit = SyncCrypto.maxBytes,
  }) async {
    try {
      for (var attempt = 0; attempt < 2; attempt++) {
        final token = await auth.accessToken(force: attempt > 0);
        final request = http.Request(method, uri)
          ..headers['Authorization'] = 'Bearer $token';
        if (contentType != null) request.headers['Content-Type'] = contentType;
        if (body != null) request.body = body;
        final response = await client
            .send(request)
            .timeout(const Duration(seconds: 30));
        final bytes = <int>[];
        await for (final chunk in response.stream.timeout(
          const Duration(seconds: 30),
        )) {
          if (bytes.length + chunk.length > limit) {
            throw const SyncException(
              'A cloud file exceeds the safe download limit.',
            );
          }
          bytes.addAll(chunk);
        }
        if (response.statusCode == 401 && attempt == 0) continue;
        if (response.statusCode == 401) {
          throw const SyncException(
            'Reconnect Google Drive to continue syncing.',
            reconnect: true,
          );
        }
        if (response.statusCode == 429 || response.statusCode >= 500) {
          throw SyncException(
            'Google Drive is busy or rate limited. Sync will retry later.',
            retryable: true,
            retryAfterSeconds: int.tryParse(
              response.headers['retry-after'] ?? '',
            ),
          );
        }
        if (response.statusCode == 403) {
          throw const SyncException(
            'Google Drive denied this request. Check Drive API activation, account storage quota and access, then retry.',
          );
        }
        if (response.statusCode == 404) {
          throw const SyncException(
            'A cloud file disappeared. Retry before restoring.',
            retryable: true,
          );
        }
        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw const SyncException(
            'Google Drive could not complete the request. Local data is unchanged.',
          );
        }
        return utf8.decode(bytes);
      }
      throw const SyncException('Reconnect Google Drive.', reconnect: true);
    } on SyncException {
      rethrow;
    } catch (_) {
      throw const SyncException(
        'Offline or Google Drive unavailable. Changes remain on this device.',
        retryable: true,
      );
    }
  }

  Future<List<DriveSyncFile>> list() async {
    final result = <DriveSyncFile>[];
    String? page;
    final pages = <String>{};
    do {
      final raw = await request(
        'GET',
        Uri.https('www.googleapis.com', '/drive/v3/files', {
          'spaces': 'appDataFolder',
          'q': "trashed = false and name contains 'streamora_sync_'",
          'fields': 'nextPageToken,files(id,name,version,size)',
          'pageSize': '100',
          'pageToken': ?page,
        }),
      );
      final data = jsonDecode(raw);
      for (final row in data['files'] as List) {
        final size = int.tryParse('${row['size']}') ?? -1;
        if (size < 0 || size > SyncCrypto.maxBytes) {
          throw const SyncException(
            'Invalid cloud file size. Restore stopped safely.',
          );
        }
        result.add(
          DriveSyncFile(row['id'], row['name'], '${row['version']}', size),
        );
      }
      page = data['nextPageToken'] as String?;
      if (result.length > 10000 || (page != null && !pages.add(page))) {
        throw const SyncException(
          'Cloud history exceeds this version’s safe limit. No data was deleted.',
        );
      }
    } while (page != null);
    return result;
  }

  Future<String> download(DriveSyncFile file) => request(
    'GET',
    Uri.https(
      'www.googleapis.com',
      '/drive/v3/files/${Uri.encodeComponent(file.id)}',
      {'alt': 'media'},
    ),
  );
  Future<void> upload(String batchId, String encrypted) async {
    final boundary = 'streamora_${syncId()}';
    final metadata = jsonEncode({
      'name': 'streamora_sync_$batchId.json',
      'parents': ['appDataFolder'],
      'mimeType': 'application/json',
    });
    final body =
        '--$boundary\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n$metadata\r\n'
        '--$boundary\r\nContent-Type: application/json\r\n\r\n$encrypted\r\n--$boundary--\r\n';
    await request(
      'POST',
      Uri.https('www.googleapis.com', '/upload/drive/v3/files', {
        'uploadType': 'multipart',
        'fields': 'id',
      }),
      body: body,
      contentType: 'multipart/related; boundary=$boundary',
    );
  }
}
