import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sshvault_mobile/sync.dart';
void main() {
  test('identity resolves login, password and key', () {
    final st = VaultStore.offline('u', SecretKey(List.filled(32, 0)));
    st.all['identities'] = [Item('i1', {'label': 'Switch', 'username': 'tural', 'password': 'pw', 'keyId': 'k1'})];
    st.all['keys'] = [Item('k1', {'privateKey': 'PK', 'passphrase': 'pp'})];
    final r = st.resolve(Item('h1', {'host': '1.2.3.4', 'username': 'old', 'authType': 'identity', 'identityId': 'i1'}));
    expect(r['username'], 'tural'); expect(r['password'], 'pw'); expect(r['privateKey'], 'PK'); expect(r['passphrase'], 'pp');
  });
}
