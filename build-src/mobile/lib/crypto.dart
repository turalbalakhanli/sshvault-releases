// Vault crypto, byte-compatible with the desktop app (renderer/crypto.js):
// PBKDF2-HMAC-SHA256 -> AES-256-GCM, blob = base64(iv[12] | ciphertext | tag[16]).
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';

const kdfIter = 210000;
final _aes = AesGcm.with256bits();

String newSalt() {
  final r = Random.secure();
  return base64Encode(List<int>.generate(16, (_) => r.nextInt(256)));
}

Future<SecretKey> deriveKey(String password, String saltB64, [int iter = kdfIter]) {
  final pbkdf2 = Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: iter, bits: 256);
  return pbkdf2.deriveKeyFromPassword(password: password, nonce: base64Decode(saltB64));
}

Future<String> encryptJson(SecretKey key, Object? obj) async {
  final box = await _aes.encrypt(utf8.encode(jsonEncode(obj)), secretKey: key);
  final out = BytesBuilder()..add(box.nonce)..add(box.cipherText)..add(box.mac.bytes);
  return base64Encode(out.toBytes());
}

Future<dynamic> decryptJson(SecretKey key, String blob) async {
  final u = base64Decode(blob);
  final box = SecretBox(u.sublist(12, u.length - 16), nonce: u.sublist(0, 12), mac: Mac(u.sublist(u.length - 16)));
  return jsonDecode(utf8.decode(await _aes.decrypt(box, secretKey: key)));
}
