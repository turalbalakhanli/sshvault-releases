import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sshvault_mobile/exporters.dart';
import 'package:sshvault_mobile/hostio.dart';
import 'package:sshvault_mobile/sync.dart';

void main() {
  final st = VaultStore.offline('u', SecretKey(List.filled(32, 1)));
  st.all['vaults'] = [Item('v1', {'name': 'İş'})];
  st.all['identities'] = [Item('i1', {'label': 'Switch admin', 'username': 'tural', 'password': 'p,"w'})];
  st.all['hosts'] = [
    Item('h1', {'label': 'Core sw', 'host': '10.0.0.1', 'username': 'x', 'group': 'Bakı ofis', 'authType': 'identity', 'identityId': 'i1', 'telnet': true, 'telnetPort': 2323}),
    Item('h2', {'label': 'ADM', 'host': 'adm.local', 'port': 3389, 'protocol': 'rdp', 'username': 'a', 'domain': 'CORP', 'vault': 'v1'}),
  ];
  st.apply();
  final all = st.all['hosts']!;
  String text(String kind, bool secrets) => utf8.decode(writeExport(kind, exportRows(st, all, secrets, true))!, allowMalformed: true);

  test('hosts of every vault are exported, telnet as its own session', () {
    final rows = exportRows(st, all, false, true);
    expect([for (final r in rows) '${r.folder.join('/')}|${r.label}|${r.protocol}|${r.port}|${r.username}|${r.password}'],
        ['Şəxsi/Bakı ofis|Core sw|ssh|22|tural|', 'Şəxsi/Bakı ofis|Core sw (Telnet)|telnet|2323|tural|', 'İş|ADM|rdp|3389|a|']);
  });
  test('passwords are written only when asked for', () {
    expect(text('termius', false), isNot(contains('p,')));
    expect(text('termius', true), contains('Şəxsi/Bakı ofis,Core sw,,10.0.0.1,ssh,22,tural,"p,""w"\r\n'));
    for (final k in ['mobaxterm', 'putty', 'securecrt', 'sshconfig']) { expect(text(k, true), isNot(contains('p,"w'))); }
  });
  test('MobaXterm folders and session types', () {
    final t = text('mobaxterm', false);
    expect(t, contains('SubRep=Sexsi\\Baki ofis\r\n'));
    expect(t, contains('Core sw=#109#0%10.0.0.1%22%tural%'));
    expect(t, contains('Core sw (Telnet)=#98#1%10.0.0.1%2323%tural%'));
    expect(t, contains(r'ADM=#91#4%adm.local%3389%CORP\tural'.replaceAll('tural', 'a%')));
  });
  test('nothing to write when the program has no such protocol', () => expect(writeExport('sshconfig', exportRows(st, [all[1]], false, false)), isNull));
}
