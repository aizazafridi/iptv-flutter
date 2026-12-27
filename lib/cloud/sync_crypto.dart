import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'sync_config.dart';

// Top-level closure avoids capturing cached, non-sendable Future objects.
Future<List<int>> _deriveInWorker(String password, String salt) =>
    Isolate.run(() async {
      final key =
          await Pbkdf2(
            macAlgorithm: Hmac.sha256(),
            iterations: SyncCrypto.iterations,
            bits: 256,
          ).deriveKey(
            secretKey: SecretKey(utf8.encode(password)),
            nonce: base64Decode(salt),
          );
      return key.extractBytes();
    });

class SyncCrypto {
  static const iterations = 600000;
  static const maxBytes = 4 * 1024 * 1024;
  final String passphrase;
  final String salt;
  final _keys = <String, Future<SecretKey>>{};
  SyncCrypto(this.passphrase, {String? salt})
    : salt =
          salt ??
          base64Encode(List.generate(16, (_) => Random.secure().nextInt(256)));
  Future<SecretKey> _key(String salt) => _keys.putIfAbsent(salt, () async {
    final password = passphrase;
    final bytes = await _deriveInWorker(password, salt);
    return SecretKey(bytes);
  });
  static const aad = 'Streamora:sync:1:AES-256-GCM:PBKDF2-SHA256:600000';
  // Binary media uses the existing key derivation with distinct authenticated
  // context for every recording and offset. Avoid base64 expansion of video.
  Future<Uint8List> sealPart(String context, Uint8List bytes) async {
    final key = await (await _key(salt)).extractBytes();
    final header = base64Decode(salt);
    return Isolate.run(() async {
      final box = await AesGcm.with256bits().encrypt(
        bytes,
        secretKey: SecretKey(key),
        aad: utf8.encode('Stremora:recording:1:$context'),
      );
      return (BytesBuilder(copy: false)
            ..add(header)
            ..add(box.concatenation()))
          .takeBytes();
    });
  }

  Future<Uint8List> openPart(String context, Uint8List sealed) async {
    if (sealed.length < 44 || sealed.length > maxBytes) {
      throw const FormatException();
    }
    final partSalt = base64Encode(sealed.sublist(0, 16));
    if (!_keys.containsKey(partSalt) && _keys.length >= 100) {
      throw const FormatException();
    }
    final key = await (await _key(partSalt)).extractBytes();
    try {
      return await Isolate.run(() async {
        final box = SecretBox.fromConcatenation(
          Uint8List.sublistView(sealed, 16),
          nonceLength: 12,
          macLength: 16,
        );
        final plain = await AesGcm.with256bits().decrypt(
          box,
          secretKey: SecretKey(key),
          aad: utf8.encode('Stremora:recording:1:$context'),
        );
        return Uint8List.fromList(plain);
      });
    } catch (_) {
      throw const SyncException(
        'A recording part could not be verified. Restore stopped.',
      );
    }
  }

  Future<String> encrypt(Map<String, dynamic> document) async {
    final key = await _key(salt);
    final encrypted = await _encryptInWorker(
      document,
      await key.extractBytes(),
    );
    return jsonEncode({
      'schemaVersion': 1,
      'application': 'Streamora',
      'cipher': 'AES-256-GCM',
      'kdf': 'PBKDF2-SHA256',
      'iterations': iterations,
      'salt': salt,
      ...encrypted,
    });
  }

  Future<Map<String, dynamic>> decrypt(String raw) async {
    try {
      if (utf8.encode(raw).length > maxBytes) throw const FormatException();
      final data = jsonDecode(raw);
      if (data['schemaVersion'] != 1) {
        throw const SyncException(
          'Cloud data requires a newer Streamora version.',
        );
      }
      if (data['application'] != 'Streamora' ||
          data['cipher'] != 'AES-256-GCM' ||
          data['kdf'] != 'PBKDF2-SHA256' ||
          data['iterations'] != iterations) {
        throw const FormatException();
      }
      final salt = data['salt'] as String;
      final nonce = base64Decode(data['nonce']);
      final tag = base64Decode(data['tag']);
      if (base64Decode(salt).length != 16 ||
          nonce.length != 12 ||
          tag.length != 16) {
        throw const FormatException();
      }
      if (_keys.length >= 100 && !_keys.containsKey(salt)) {
        throw const FormatException();
      }
      final key = await _key(salt);
      return await _decryptInWorker(
        base64Decode(data['ciphertext']),
        nonce,
        tag,
        await key.extractBytes(),
      );
    } on SyncException {
      rethrow;
    } catch (_) {
      throw const SyncException(
        'The sync passphrase is incorrect or the cloud file is damaged. Nothing was restored.',
      );
    }
  }
}

Future<Map<String, String>> _encryptInWorker(
  Map<String, dynamic> document,
  List<int> key,
) => Isolate.run(() async {
  final plain = utf8.encode(jsonEncode(document));
  if (plain.length > SyncCrypto.maxBytes * 3 ~/ 4 - 1024) {
    throw const SyncException(
      'A change set is too large. No manifest was published.',
    );
  }
  final box = await AesGcm.with256bits().encrypt(
    plain,
    secretKey: SecretKey(key),
    aad: utf8.encode(SyncCrypto.aad),
  );
  return {
    'nonce': base64Encode(box.nonce),
    'tag': base64Encode(box.mac.bytes),
    'ciphertext': base64Encode(box.cipherText),
  };
});

Future<Map<String, dynamic>> _decryptInWorker(
  List<int> cipher,
  List<int> nonce,
  List<int> tag,
  List<int> key,
) => Isolate.run(() async {
  final bytes = await AesGcm.with256bits().decrypt(
    SecretBox(cipher, nonce: nonce, mac: Mac(tag)),
    secretKey: SecretKey(key),
    aad: utf8.encode(SyncCrypto.aad),
  );
  return Map<String, dynamic>.from(jsonDecode(utf8.decode(bytes)));
});
