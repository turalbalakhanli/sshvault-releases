import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sshvault_mobile/prefs.dart';
import 'package:sshvault_mobile/screens.dart';
import 'package:sshvault_mobile/settings.dart';
import 'package:sshvault_mobile/terminal.dart';
import 'package:sshvault_mobile/sync.dart';
import 'package:sshvault_mobile/hostio.dart';
import 'package:sshvault_mobile/web.dart';

void main() {
  final st = VaultStore.offline('u', SecretKey(List.filled(32, 1)));
  st.all['hosts'] = [
    Item('h1', {'label': 'Prod web', 'host': '10.0.0.5', 'username': 'root', 'group': 'Production', 'tags': ['prod', 'web'], 'authType': 'password'}),
    Item('h2', {'label': 'DB', 'host': '10.0.0.6', 'username': 'ubuntu', 'group': 'Production', 'authType': 'key', 'keyId': 'k1'}),
    Item('h3', {'label': 'Test', 'host': '127.0.0.1', 'port': 2222, 'username': 'tester', 'authType': 'password'}),
  ];
  st.all['groups'] = [Item('g1', {'name': 'Staging'})];
  st.all['keys'] = [Item('k1', {'label': 'laptop', 'type': 'Ed25519', 'publicKey': 'ssh-ed25519 AAA'})];
  st.all['snippets'] = [Item('s1', {'label': 'Disk', 'command': 'df -h'}), Item('s2', {'label': 'Ps', 'command': 'docker ps', 'package': 'Docker'})];
  st.all['logs'] = [Item('l1', {'start': 1765400000000, 'end': 1765400600000, 'kind': 'ssh', 'title': 'Prod web', 'ip': '1.2.3.4', 'device': 'Android', 'user': 'root', 'saved': true})];
  st.all['history'] = [Item('y1', {'command': 'ls -la', 'hostTitle': 'Test', 'time': 1765400000000})];
  st.all['forwards'] = [Item('f1', {'label': 'DB', 'type': 'local', 'hostId': 'h2', 'bindPort': 5433, 'destHost': '127.0.0.1', 'destPort': 5432})];
  st.all['identities'] = [Item('i1', {'label': 'Switch admin', 'username': 'tural', 'password': 'pw'})];
  st.apply();
  Widget wrap(Widget w) => MaterialApp(theme: ThemeData(brightness: Brightness.dark), home: Scaffold(body: w));
  testWidgets('hosts', (t) async {
    await t.pumpWidget(wrap(HostsPage(store: st)));
    expect(find.text('Production'), findsOneWidget);
    expect(find.text('Staging'), findsOneWidget);
    expect(find.text('Test'), findsOneWidget);
    await t.tap(find.text('Production')); await t.pump();
    expect(find.text('Prod web'), findsOneWidget);
    await t.enterText(find.byType(TextField).first, 'db'); await t.pump();
    expect(find.text('DB'), findsOneWidget);
    // the open group is remembered when the page is rebuilt (coming back from another section)
    await t.pumpWidget(wrap(HostsPage(key: UniqueKey(), store: st))); await t.pump();
    expect(find.text('Prod web'), findsOneWidget);
    expect(find.text('Staging'), findsNothing);
    HostsPage.lastGroup = null;
  });
  testWidgets('connect screen', (t) async {
    final s = Session(st.hosts.last);
    s.phase = 'failed'; s.connError = 'connect refused'; s.connLog.add('10:00:00  Qoşulma başladı');
    await t.pumpWidget(MaterialApp(home: TerminalScreen(session: s))); await t.pump();
    expect(find.text('SSH 127.0.0.1:2222'), findsOneWidget);
    expect(find.text('Qoşulmaq olmadı: connect refused'), findsOneWidget);
    await t.tap(find.text('Logları göstər')); await t.pump();
    expect(find.textContaining('Qoşulma başladı'), findsOneWidget);
  });
  test('1.9: sort, export, known_hosts', () {
    AppPrefs.instance.hostSort = 'manual';
    final a = Item('a', {'label': 'b-host', 'order': 20}), b = Item('b', {'label': 'a-host', 'order': 10}), c = Item('c', {'label': 'c-host'});
    expect(sortHosts([a, c, b]).map((x) => x.id).toList(), ['b', 'a', 'c']);
    AppPrefs.instance.hostSort = 'recent';
    expect(sortHosts([Item('x', {'label': 'x', 'lastUsed': 5}), Item('y', {'label': 'y', 'lastUsed': 9})]).first.id, 'y');
    AppPrefs.instance.hostSort = 'az';
    final e = exportData(st, st.hosts, false);
    expect(e['format'], 'sshvault-export');
    expect((e['hosts'] as List).length, 3);
    expect(((e['hosts'] as List)[1] as Map)['key'], {'label': 'laptop', 'publicKey': 'ssh-ed25519 AAA'});
    expect(exportCsv(st.hosts).split('\n')[1], 'Prod web,10.0.0.5,22,root,Production,prod|web,ssh,');
    const line = 'sw1.example,10.0.0.9 ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl\n[10.0.0.9]:2222 ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl\n|1|hashed ssh-rsa AAAA';
    final k = parseKnownHosts(line);
    expect(k.map((x) => x.$1).toList(), ['[sw1.example]:22', '[10.0.0.9]:22', '[10.0.0.9]:2222']);
    expect(k.first.$2.split(':').length, 16);
    expect(k.first.$3, 'ssh-ed25519');
  });
  testWidgets('1.10: HTTP / HTTPS section and editor', (t) async {
    final ws = VaultStore.offline('u', SecretKey(List.filled(32, 2)));
    ws.all['hosts'] = [
      Item('w1', {'label': 'Kamera 1', 'host': '10.0.0.20', 'port': 8443, 'path': 'cgi/live', 'protocol': 'https', 'username': 'admin'}),
      Item('w2', {'label': 'Aruba AP', 'host': '10.0.0.21', 'port': 80, 'protocol': 'http', 'username': ''}),
      Item('s1', {'label': 'ssh-box', 'host': '10.0.0.22', 'username': 'root'}),
    ];
    ws.apply();
    expect(webUrlOf(ws.hosts.firstWhere((h) => h.id == 'w1')), 'https://10.0.0.20:8443/cgi/live');
    expect(webUrlOf(ws.hosts.firstWhere((h) => h.id == 'w2')), 'http://10.0.0.21/');
    expect(splitWebUrl('http://192.168.1.50:8081/admin/'), {'protocol': 'http', 'host': '192.168.1.50', 'port': 8081, 'path': '/admin/'});
    expect(splitWebUrl('10.0.0.1'), null);
    await t.pumpWidget(wrap(HostsPage(key: UniqueKey(), store: ws, web: 'https'))); await t.pump();
    expect(find.text('Kamera 1'), findsOneWidget);
    expect(find.text('Aruba AP'), findsNothing);
    expect(find.text('https://10.0.0.20:8443/cgi/live, admin'), findsOneWidget);
    await t.pumpWidget(wrap(HostsPage(key: UniqueKey(), store: ws, web: 'http'))); await t.pump();
    expect(find.text('Aruba AP'), findsOneWidget);
    expect(find.text('ssh-box'), findsNothing);
    t.view.physicalSize = const Size(1080, 2400); t.view.devicePixelRatio = 2.6; addTearDown(t.view.reset);
    await t.pumpWidget(wrap(HostEditScreen(key: UniqueKey(), store: ws, host: Item('', {'protocol': 'https', 'port': 443, 'username': ''})))); await t.pump();
    expect(find.text('HTTPS'), findsWidgets);
    expect(find.text('SSH açar'), findsNothing);
    expect(find.text('Yol (məs. /login), boş = /'), findsOneWidget);
  });
  testWidgets('pages', (t) async {
    for (final w in [KeysPage(store: st), ForwardsPage(store: st), SnippetsPage(store: st)]) { await t.pumpWidget(wrap(w)); await t.pump(); }
    expect(find.text('Disk'), findsOneWidget);
    expect(find.text('Docker'), findsOneWidget);
    await t.pumpWidget(wrap(LogsPage(store: st))); await t.pump();
    expect(find.text('Prod web'), findsOneWidget);
    await t.pumpWidget(wrap(HistoryScreen(store: st))); await t.pump();
    expect(find.text('ls -la'), findsOneWidget);
  });
  testWidgets('editors', (t) async {
    t.view.physicalSize = const Size(1080, 2400); t.view.devicePixelRatio = 2.6;
    await t.pumpWidget(wrap(HostEditScreen(store: st, host: st.hosts[1].copy()))); await t.pump();
    expect(find.text('laptop'), findsOneWidget);
    await t.pumpWidget(wrap(ForwardEditScreen(store: st, r: st.forwards.first.copy()))); await t.pump();
    await t.pumpWidget(wrap(KeyEditScreen(store: st, k: st.keys.first.copy()))); await t.pump();
    await t.pumpWidget(wrap(HostEditScreen(store: st, host: Item('', {'authType': 'identity', 'identityId': 'i1'})))); await t.pump();
    expect(find.text('Switch admin (tural)'), findsOneWidget);
    await t.pumpWidget(wrap(HostEditScreen(key: UniqueKey(), store: st, host: Item('', {'protocol': 'rdp', 'host': '10.1.1.5', 'port': 3389})))); await t.pump();
    await t.scrollUntilVisible(find.text('Daha çox göstər'), 200, scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first);
    await t.tap(find.text('Daha çox göstər')); await t.pump();
    await t.scrollUntilVisible(find.text('Domen (varsa)'), 200, scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first);
    expect(find.text('Domen (varsa)'), findsOneWidget);
    expect(find.text('SSH açar'), findsNothing);
    await t.pumpWidget(wrap(IdentityEditScreen(store: st, i: st.identities.first.copy()))); await t.pump();
    await t.pumpWidget(wrap(KeysPage(store: st))); await t.pump();
    expect(find.text('Kimliklər'), findsOneWidget);
  });
  testWidgets('settings, grid, languages', (t) async {
    t.view.physicalSize = const Size(1080, 2400); t.view.devicePixelRatio = 2.6;
    await t.pumpWidget(wrap(const SettingsScreen(version: '1.8.0'))); await t.pump();
    expect(find.text('Ümumi'), findsOneWidget);
    AppPrefs.instance.lang = 'en';
    await t.pumpWidget(wrap(SettingsScreen(key: UniqueKey(), version: '1.8.0'))); await t.pump();
    expect(find.text('General'), findsOneWidget);
    AppPrefs.instance.hostView = 'grid'; AppPrefs.instance.hostSort = 'za'; HostsPage.lastGroup = null;
    await t.pumpWidget(wrap(HostsPage(key: UniqueKey(), store: st))); await t.pump();
    expect(find.text('Groups'), findsOneWidget);
    expect(find.text('Test'), findsOneWidget);
    final s = Session(st.hosts.last);
    await t.pumpWidget(MaterialApp(home: TerminalScreen(session: s))); await t.pump();
    await t.tap(find.byTooltip('Themes')); await t.pumpAndSettle();
    expect(find.text('Dracula'), findsWidgets);
    AppPrefs.instance.lang = 'az'; AppPrefs.instance.hostView = 'list'; AppPrefs.instance.hostSort = 'az';
  });
}
