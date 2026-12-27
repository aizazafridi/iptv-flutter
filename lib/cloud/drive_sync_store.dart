import 'dart:async';
import 'dart:typed_data';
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
  }) async => utf8.decode(
    await _bytes(
      method,
      uri,
      body: body == null ? null : utf8.encode(body),
      contentType: contentType,
      limit: limit,
    ),
  );

  Future<Uint8List> _bytes(
    String method,
    Uri uri, {
    List<int>? body,
    String? contentType,
    int limit = SyncCrypto.maxBytes,
  }) async {
    try {
      for (var attempt = 0; attempt < 2; attempt++) {
        final token = await auth.accessToken(force: attempt > 0);
        final request = http.Request(method, uri)
          ..headers['Authorization'] = 'Bearer $token';
        if (contentType != null) request.headers['Content-Type'] = contentType;
        if (body != null) request.bodyBytes = body;
        final response = await client
            .send(request)
            .timeout(const Duration(seconds: 30));
        final bytes = BytesBuilder(copy: false);
        await for (final chunk in response.stream.timeout(
          const Duration(seconds: 30),
        )) {
          if (bytes.length + chunk.length > limit) {
            throw const SyncException(
              'A cloud file exceeds the safe download limit.',
            );
          }
          bytes.add(chunk);
        }
        if (response.statusCode == 401 && attempt == 0) continue;
        if (response.statusCode == 401) {
          throw const SyncException(
            'Reconnect Google Drive to continue syncing.',
            reconnect: true,
          );
        }
        if (response.statusCode == 429 ||
            response.statusCode >= 500 ||
            (response.statusCode == 403 &&
                utf8
                    .decode(bytes.toBytes(), allowMalformed: true)
                    .toLowerCase()
                    .contains('ratelimitexceeded'))) {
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
        return bytes.takeBytes();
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

  // Capture the cursor BEFORE listing. Files published during pagination
  // must also appear on the following pass.
  Future<String> cursor() async {
    final raw = await request(
      'GET',
      Uri.https('www.googleapis.com', '/drive/v3/changes/startPageToken', {
        'fields': 'startPageToken',
      }),
    );
    return jsonDecode(raw)['startPageToken'] as String;
  }

  Future<String?> unchanged(String token, Map<String, String> seen) async {
    final raw = await request(
      'GET',
      Uri.https('www.googleapis.com', '/drive/v3/changes', {
        'pageToken': token,
        'spaces': 'appDataFolder',
        'fields':
            'newStartPageToken,nextPageToken,changes(fileId,removed,file(name,version))',
      }),
    );
    final result = jsonDecode(raw);
    if (result['nextPageToken'] != null) return null;
    for (final change in result['changes'] as List) {
      final file = change['file'];
      if (change['removed'] == true || file == null) return null;
      if ((file['name'] as String).startsWith('streamora_sync_') &&
          seen[change['fileId']] != file['version'].toString()) {
        return null;
      }
    }
    return result['newStartPageToken'] as String;
  }

  Future<List<DriveSyncFile>> list({String prefix = 'streamora_sync_'}) async {
    if (!RegExp(r'^[a-z0-9_]+$').hasMatch(prefix)) {
      throw const FormatException();
    }
    final result = <DriveSyncFile>[];
    String? page;
    final pages = <String>{};
    do {
      final raw = await request(
        'GET',
        Uri.https('www.googleapis.com', '/drive/v3/files', {
          'spaces': 'appDataFolder',
          'q': "trashed = false and name contains '$prefix'",
          'fields':
              'incompleteSearch,nextPageToken,files(id,name,version,size)',
          'pageSize': '1000',
          'pageToken': ?page,
        }),
      );
      final data = jsonDecode(raw);
      if (data['incompleteSearch'] == true) {
        throw const SyncException(
          'Drive listing incomplete. Retrying.',
          retryable: true,
        );
      }
      for (final row in data['files'] as List) {
        if (!(row['name'] as String).startsWith(prefix)) continue;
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
      if (page != null && !pages.add(page)) {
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
  Future<String> upload(
    String batchId,
    String encrypted,
    Map<String, String> versions,
  ) async {
    return uploadFile(
      'streamora_sync_$batchId.json',
      utf8.encode(encrypted),
      versions,
      json: true,
    );
  }

  Future<Uint8List> downloadPart(String id) {
    if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(id)) {
      throw const FormatException();
    }
    return _bytes(
      'GET',
      Uri.https('www.googleapis.com', '/drive/v3/files/$id', {'alt': 'media'}),
    );
  }

  Future<String> uploadFile(
    String name,
    List<int> bytes,
    Map<String, String> versions, {
    bool json = false,
  }) async {
    final mime = json ? 'application/json' : 'application/octet-stream';
    final boundary = 'streamora_${syncId()}';
    final metadata = jsonEncode({
      'name': name,
      'parents': ['appDataFolder'],
      'mimeType': mime,
    });
    final body = BytesBuilder(copy: false)
      ..add(
        utf8.encode(
          '--$boundary\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n$metadata\r\n--$boundary\r\nContent-Type: $mime\r\n\r\n',
        ),
      )
      ..add(bytes)
      ..add(utf8.encode('\r\n--$boundary--\r\n'));
    final raw = await _bytes(
      'POST',
      Uri.https('www.googleapis.com', '/upload/drive/v3/files', {
        'uploadType': 'multipart',
        'fields': 'id,version',
      }),
      body: body.takeBytes(),
      contentType: 'multipart/related; boundary=$boundary',
    );
    final result = jsonDecode(utf8.decode(raw));
    final id = result['id'] as String;
    if (result['version'] != null) versions[id] = result['version'].toString();
    return id;
  }
}
