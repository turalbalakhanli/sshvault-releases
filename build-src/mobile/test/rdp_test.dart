import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sshvault_mobile/rdp_proxy.dart';

void main() {
  test('RDCleanPath response round-trips through the DER reader', () {
    final r = encodeResponse('10.0.0.5:3389', [3, 0, 0, 19, 14, 208], [List.filled(300, 7)]);
    expect(pduLength(r), r.length);
    expect(pduLength(r.sublist(0, 10)), 0);
  });
  test('destination parsing', () {
    expect(parseDest('srv.local').port, 3389);
    expect(parseDest('10.1.1.5:3390').port, 3390);
    expect(parseDest('[fe80::1]:3391').host, 'fe80::1');
  });
  test('the RDP page and its generated viewer are in the assets', () {
    // rdpview.js is built from rdpweb (npm run build) and is not kept in the source archive;
    // without it the app builds fine but RDP never opens
    expect(File('assets/rdp/rdpview.js').lengthSync(), greaterThan(1000000));
    expect(File('assets/rdp/index.html').readAsStringSync(), contains('rdpview.js'));
  });
}
