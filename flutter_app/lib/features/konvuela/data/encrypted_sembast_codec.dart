import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:sembast/sembast.dart';

/// Each serialized Sembast entry is independently AES-256-GCM authenticated.
/// Nonces come from the cryptography package's cryptographically secure source.
/// Account binding prevents moving ciphertext between personal databases.
///
/// Key material is never included in this codec's PUBLIC Sembast signature.
class KonvuelaAesGcmCodec extends AsyncContentCodecBase {
  KonvuelaAesGcmCodec({
    required List<int> keyBytes,
    required String accountId,
  })  : _key = SecretKey(List<int>.from(keyBytes)),
        _aad = utf8.encode('konvuela/private-db/v2/$accountId') {
    if (keyBytes.length != 32) {
      throw ArgumentError('A 256-bit database key is required');
    }
  }

  final SecretKey _key;
  final List<int> _aad;
  final AesGcm _aes = AesGcm.with256bits();

  @override
  Future<String> encodeAsync(Object? input) async {
    final bytes = utf8.encode(jsonEncode(input));
    final encrypted = await _aes.encrypt(
      bytes,
      secretKey: _key,
      aad: _aad,
    );
    return 'kv2:' + base64Encode([
      ...encrypted.nonce,
      ...encrypted.mac.bytes,
      ...encrypted.cipherText,
    ]);
  }

  @override
  Future<Object?> decodeAsync(String encoded) async {
    if (!encoded.startsWith('kv2:')) {
      throw const FormatException('Unsupported encrypted database format');
    }
    try {
      final bytes = base64Decode(encoded.substring(4));
      const nonceSize = 12;
      const macSize = 16;
      if (bytes.length < nonceSize + macSize) {
        throw const FormatException('Truncated encrypted record');
      }
      final box = SecretBox(
        bytes.sublist(nonceSize + macSize),
        nonce: bytes.sublist(0, nonceSize),
        mac: Mac(bytes.sublist(nonceSize, nonceSize + macSize)),
      );
      final plaintext = await _aes.decrypt(
        box,
        secretKey: _key,
        aad: _aad,
      );
      return jsonDecode(utf8.decode(plaintext));
    } catch (_) {
      // Never print a private field, database key or authentication tag.
      throw const FormatException('Cannot authenticate encrypted record');
    }
  }
}

SembastCodec konvuelaEncryptedSembastCodec({
  required List<int> keyBytes,
  required String accountId,
}) =>
    SembastCodec(
      signature: 'konvuela-aes256gcm-v2',
      codec: KonvuelaAesGcmCodec(
        keyBytes: keyBytes,
        accountId: accountId,
      ),
    );
