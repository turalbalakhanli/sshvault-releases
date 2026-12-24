import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sshvault_mobile/crypto.dart' as vc;

void main() {
  test('decrypts desktop blobs and desktop can decrypt ours', () async {
    final v = jsonDecode(File('/tmp/vec.json').readAsStringSync());
    final key = await vc.deriveKey('test-master-pw', v['salt']);
    expect(await vc.decryptJson(key, v['blob']), {'host': 'example', 'password': 'şifrə✓'});
    expect(await vc.decryptJson(key, v['ver']), 'sshvault-ok');
    File('/tmp/vec_dart.txt').writeAsStringSync(await vc.encryptJson(key, {'from': 'dart', 'x': 'ə'}));
  });
}
