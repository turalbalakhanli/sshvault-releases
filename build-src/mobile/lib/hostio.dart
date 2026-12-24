// Export / import of hosts (SSH Vault JSON, CSV) and import of OpenSSH known_hosts files.
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'exporters.dart';
import 'main.dart' show toast, confirm, mute;
import 'screens.dart' show sortHosts;
import 'ssh.dart' show publicKeyOf;
import 'sync.dart';
import 'prefs.dart';
import 'i18n.dart';

String _pub(String k) => k.trim().split(RegExp(r'\s+')).take(2).join(' ');

/// Same file format as the desktop app ("sshvault-export", version 1).
Map<String, dynamic> exportData(VaultStore st, List<Item> hosts, bool secrets) {
  Map<String, dynamic> keyJson(Item? k) => k == null
      ? {}
      : secrets
          ? {'label': k.title, 'privateKey': k.s('privateKey'), 'passphrase': k.s('passphrase'), 'publicKey': k.s('publicKey'), 'certificate': k.s('certificate')}
          : {'label': k.title, 'publicKey': k.s('publicKey')};
  final out = <Map<String, dynamic>>[];
  for (final x in hosts) {
    final r = <String, dynamic>{
      'label': x.s('label'), 'host': x.s('host'), 'port': x.i('port', 22), 'protocol': x.s('protocol').isEmpty ? 'ssh' : x.s('protocol'),
      'username': x.s('username'), 'group': x.s('group').trim(), 'tags': x.tags, 'notes': x.s('notes'), 'order': x.d['order'] ?? '',
      'domain': x.s('domain'), 'path': x.s('path'), 'backspace': x.s('backspace'), 'telnet': x.d['telnet'] == true, 'telnetPort': x.i('telnetPort', 23),
      'rdpClipboard': x.d['rdpClipboard'] != false, 'authType': x.s('authType').isEmpty ? 'password' : x.s('authType'),
    };
    if (secrets && x.s('password').isNotEmpty) r['password'] = x.s('password');
    if (x.s('authType') == 'identity') {
      final i = st.byId('identities', x.s('identityId'));
      if (i != null) {
        final idj = <String, dynamic>{'label': i.title, 'username': i.s('username')};
        if (secrets) {
          if (i.s('password').isNotEmpty) idj['password'] = i.s('password');
          final k = st.byId('keys', i.s('keyId'));
          if (k != null) idj['key'] = keyJson(k);
        }
        r['identity'] = idj;
      }
    }
    if (x.s('authType') == 'key') {
      final k = x.s('keyId').isNotEmpty
          ? st.byId('keys', x.s('keyId'))
          : x.s('privateKey').isNotEmpty
              ? Item('', {'label': '${x.title} açarı', 'privateKey': x.s('privateKey'), 'passphrase': x.s('passphrase')})
              : null;
      if (k != null) r['key'] = keyJson(k);
    }
    out.add(r);
  }
  return {'format': 'sshvault-export', 'version': 1, 'exported': DateTime.now().toUtc().toIso8601String(), 'secrets': secrets, 'groups': {for (final h in out) h['group']}.where((g) => '$g'.isNotEmpty).toList(), 'hosts': out};
}

String exportCsv(List<Item> hosts) {
  String q(Object v) => RegExp(r'[",\n;]').hasMatch('$v') ? '"${'$v'.replaceAll('"', '""')}"' : '$v';
  final rows = [for (final x in hosts) [x.s('label'), x.s('host'), x.i('port', 22), x.s('username'), x.s('group').trim(), x.tags.join('|'), x.s('protocol').isEmpty ? 'ssh' : x.s('protocol'), x.s('notes')].map(q).join(',')];
  return '﻿label,host,port,username,group,tags,protocol,notes\n${rows.join('\n')}\n';
}

/// Hosts as rows for exporters.dart. A host that also has telnet switched on becomes two sessions, as other programs keep one protocol per session.
List<ExportRow> exportRows(VaultStore st, List<Item> hosts, bool secrets, bool withVault) {
  final rows = <ExportRow>[];
  for (final x in hosts) {
    final r = st.resolve(x);
    final protocol = x.s('protocol').isEmpty ? 'ssh' : x.s('protocol');
    final g = x.s('group').trim();
    ExportRow row(String label, String proto, int port) => ExportRow(
      label: label, host: x.s('host').trim(), port: port, protocol: proto, username: '${r['username'] ?? ''}', password: secrets && x.s('authType') != 'key' ? '${r['password'] ?? ''}' : '',
      domain: x.s('domain'), path: x.s('path'), notes: x.s('notes'), tags: x.tags, folder: [if (withVault) st.vaultName(x.s('vault')), if (g.isNotEmpty) g]);
    rows.add(row(x.title, protocol, x.i('port', {'rdp': 3389, 'http': 80, 'https': 443}[protocol] ?? 22)));
    if (protocol == 'ssh' && x.d['telnet'] == true) rows.add(row('${x.title} (Telnet)', 'telnet', x.i('telnetPort', 23)));
  }
  return rows;
}

const _allFormats = [
  ExportFormat('json', 'SSH Vault', 'json', true, [], 'Bütün məlumatlar. Başqa cihazda İdxal → SSH Vault ilə açılır'),
  ...exportFormats,
  ExportFormat('csv', 'CSV', 'csv', false, [], 'Excel və digər proqramlar üçün cədvəl'),
];

/// Every host in the app, from all vaults (the dialog can narrow it to the open vault).
Future<void> exportAll(BuildContext context, VaultStore st) => exportDialog(context, st, sortHosts(st.all['hosts']!), tr('Bütün hostlar'), everything: true);

Future<void> exportDialog(BuildContext context, VaultStore st, List<Item> allHosts, String name, {bool everything = false}) async {
  if (allHosts.isEmpty) { toast(context, tr('Export üçün host yoxdur')); return; }
  var format = _allFormats.first;
  var secrets = false, all = true;
  final manyVaults = everything && {for (final h in allHosts) h.s('vault')}.length > 1;
  List<Item> picked() => all ? allHosts : allHosts.where((h) => h.s('vault') == st.vaultId).toList();
  final go = await showDialog<bool>(
    context: context,
    builder: (d) => StatefulBuilder(
      builder: (d, set) {
        final hosts = picked();
        final skip = format.protocols.isEmpty ? 0 : hosts.where((h) => !format.protocols.contains(h.s('protocol').isEmpty ? 'ssh' : h.s('protocol'))).length;
        return AlertDialog(
          title: Text(tr('Export: $name')),
          content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('Hansı proqram üçün?'), style: const TextStyle(color: mute)),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 4, children: [
              for (final f in _allFormats) ChoiceChip(label: Text(f.name), selected: f == format, onSelected: (_) => set(() { format = f; if (!f.secrets) secrets = false; })),
            ]),
            if (manyVaults) Padding(padding: const EdgeInsets.only(top: 10), child: SegmentedButton<bool>(
              segments: [ButtonSegment(value: true, label: Text(tr('Bütün seyflər'))), ButtonSegment(value: false, label: Text(st.vaultName(st.vaultId)))],
              selected: {all}, onSelectionChanged: (v) => set(() => all = v.first))),
            const SizedBox(height: 12),
            Text(tr('${hosts.length - skip} host'), style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(tr(format.hint), style: const TextStyle(color: mute, fontSize: 12)),
            if (skip > 0) Text(tr('$skip host daxil edilməyəcək: ${format.name} onların protokolunu (RDP və ya veb) idxal etmir.'), style: const TextStyle(color: Colors.orange, fontSize: 12)),
            if (format.protocols.isNotEmpty) Text(tr('SSH açarları bu fayla yazılmır.'), style: const TextStyle(color: mute, fontSize: 12)),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: secrets,
              onChanged: format.secrets ? (v) => set(() => secrets = v ?? false) : null,
              title: Text(tr(format.protocols.isEmpty ? 'Parolları və açarları da daxil et' : 'Parolları da daxil et')),
              subtitle: Text(tr(format.secrets ? 'Fayl şifrələnməyəcək. Yalnız etibarlı yerdə saxlayın.' : 'Bu formatda parollar saxlanmır.'), style: const TextStyle(fontSize: 12)),
            ),
          ])),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: Text(tr('Ləğv et'))),
            FilledButton.icon(onPressed: () => Navigator.pop(d, true), icon: const Icon(Icons.upload_outlined), label: Text(tr('Export et'))),
          ],
        );
      },
    ),
  );
  if (go != true || !context.mounted) return;
  final hosts = picked();
  if (hosts.isEmpty) { toast(context, tr('Export üçün host yoxdur')); return; }
  final base = (all ? name : st.vaultName(st.vaultId)).replaceAll(RegExp(r'[\\/:*?"<>|]+'), '_');
  final bytes = switch (format.kind) {
    'json' => Uint8List.fromList(utf8.encode(const JsonEncoder.withIndent('  ').convert(exportData(st, hosts, secrets)))),
    'csv' => Uint8List.fromList(utf8.encode(exportCsv(hosts))),
    final k => writeExport(k, exportRows(st, hosts, secrets, manyVaults && all)),
  };
  if (bytes == null) { toast(context, tr('Bu formata uyğun host yoxdur')); return; }
  try {
    final p = await FilePicker.saveFile(dialogTitle: tr('Export et'), fileName: '${format.name} - $base.${format.ext}', bytes: bytes);
    if (p != null && context.mounted) toast(context, tr('Saxlanıldı'));
  } catch (e) {
    if (context.mounted) toast(context, tr('Xəta: $e'));
  }
}

Future<String?> _pickText() async {
  final r = await FilePicker.pickFiles();
  if (r.isEmpty) return null;
  return utf8.decode(await r.first.xFile.readAsBytes(), allowMalformed: true);
}

Future<void> importSshVault(BuildContext context, VaultStore st) async {
  final text = await _pickText();
  if (text == null || !context.mounted) return;
  Map<String, dynamic> d;
  try { d = jsonDecode(text) as Map<String, dynamic>; } catch (_) { toast(context, tr('Fayl oxunmadı: JSON deyil')); return; }
  if (d['format'] != 'sshvault-export' || d['hosts'] is! List) { toast(context, tr('Bu fayl SSH Vault export faylı deyil')); return; }
  final list = (d['hosts'] as List).whereType<Map>().toList();
  if (!await confirm(context, tr('SSH Vault faylı'), tr('${list.length} host "${st.vaultName(st.vaultId)}" seyfinə əlavə olunacaq. Eyni ünvan və portlu hostlar yenilənəcək.'), ok: tr('İdxal et'))) return;
  Future<String> keyFor(Map? k) async {
    if (k == null) return '';
    final priv = '${k['privateKey'] ?? ''}';
    if (priv.isEmpty) return st.keys.where((y) => '${k['publicKey'] ?? ''}'.isNotEmpty && _pub(y.s('publicKey')) == _pub('${k['publicKey']}')).firstOrNull?.id ?? '';
    var pub = '${k['publicKey'] ?? ''}';
    try { pub = publicKeyOf(priv, '${k['passphrase'] ?? ''}', '${k['label'] ?? ''}'); } catch (_) {}
    final old = st.keys.where((y) => (pub.isNotEmpty && _pub(y.s('publicKey')) == _pub(pub)) || y.s('privateKey') == priv).firstOrNull;
    if (old != null) return old.id;
    return st.save('keys', Item('', {'label': '${k['label'] ?? 'Açar'}', 'privateKey': priv, 'passphrase': '${k['passphrase'] ?? ''}', 'publicKey': pub, 'certificate': '${k['certificate'] ?? ''}'}));
  }
  var n = 0;
  for (final x in list) {
    final host = '${x['host'] ?? ''}';
    if (host.isEmpty) continue;
    final port = (x['port'] as num?)?.toInt() ?? 22;
    final proto = '${x['protocol'] ?? 'ssh'}';
    final old = st.hosts.where((y) => y.s('host') == host && y.i('port', 22) == port && (y.s('protocol').isEmpty ? 'ssh' : y.s('protocol')) == proto).firstOrNull;
    final data = <String, dynamic>{
      'label': '${x['label'] ?? ''}', 'host': host, 'port': port, 'protocol': proto, 'username': '${x['username'] ?? ''}', 'group': '${x['group'] ?? ''}',
      'tags': (x['tags'] as List?)?.map((e) => '$e').toList() ?? <String>[], 'notes': '${x['notes'] ?? ''}', 'order': x['order'] ?? '', 'domain': '${x['domain'] ?? ''}',
      'path': '${x['path'] ?? ''}', 'backspace': '${x['backspace'] ?? ''}', 'telnet': x['telnet'] == true, 'telnetPort': (x['telnetPort'] as num?)?.toInt() ?? 23, 'rdpClipboard': x['rdpClipboard'] != false, 'authType': 'password',
    };
    if (x['password'] != null) data['password'] = '${x['password']}';
    final idj = x['identity'] as Map?;
    if (idj != null) {
      var idn = st.identities.where((i) => i.title == '${idj['label']}' && i.s('username') == '${idj['username']}').firstOrNull?.id;
      if (idn == null && (idj['password'] != null || idj['key'] != null)) {
        idn = await st.save('identities', Item('', {'label': '${idj['label'] ?? ''}', 'username': '${idj['username'] ?? ''}', 'password': '${idj['password'] ?? ''}', 'keyId': await keyFor(idj['key'] as Map?)}));
      }
      if (idn != null) { data['authType'] = 'identity'; data['identityId'] = idn; } else if ('${data['username']}'.isEmpty) { data['username'] = '${idj['username'] ?? ''}'; }
    } else if (x['key'] is Map) {
      final id = await keyFor(x['key'] as Map);
      if (id.isNotEmpty) { data['authType'] = 'key'; data['keyId'] = id; }
    }
    await st.save('hosts', Item(old?.id ?? '', data));
    n++;
  }
  for (final g in (d['groups'] as List? ?? [])) {
    if ('$g'.isNotEmpty && !st.groupNames().contains('$g')) await st.save('groups', Item('', {'name': '$g'}));
  }
  if (context.mounted) toast(context, tr('$n host idxal olundu'));
}

/// Parses an OpenSSH known_hosts file into (storage id, fingerprint, key type). Hashed names and wildcards are skipped.
/// The fingerprint is MD5 in hex pairs, the same form this app stores when you accept a key.
List<(String, String, String)> parseKnownHosts(String text) {
  final out = <(String, String, String)>[];
  for (final raw in const LineSplitter().convert(text)) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final parts = line.split(RegExp(r'\s+'));
    if (parts.first.startsWith('@')) parts.removeAt(0);
    if (parts.length < 3 || parts[0].startsWith('|')) continue;
    Uint8List blob;
    try { blob = base64Decode(parts[2]); } catch (_) { continue; }
    if (blob.length < 8) continue;
    final n = ByteData.sublistView(blob).getUint32(0);
    if (n + 4 > blob.length || ascii.decode(blob.sublist(4, 4 + n), allowInvalid: true) != parts[1]) continue;
    final fp = md5.convert(blob).bytes.map((x) => x.toRadixString(16).padLeft(2, '0')).join(':');
    for (final pat in parts[0].split(',')) {
      if (RegExp(r'[*?!]').hasMatch(pat)) continue;
      final m = RegExp(r'^\[(.+)\]:(\d+)$').firstMatch(pat);
      out.add((m != null ? '[${m.group(1)}]:${m.group(2)}' : '[$pat]:22', fp, parts[1]));
    }
  }
  return out;
}

/// Imports a known_hosts file into this phone's trusted server keys. Returns how many were added, or null if cancelled.
Future<int?> importKnownHostsFile(BuildContext context) async {
  final text = await _pickText();
  if (text == null) return null;
  final list = parseKnownHosts(text);
  var n = 0;
  for (final (id, fp, type) in list) {
    if (await storage.read(key: 'kh:$id') != null) continue;
    await storage.write(key: 'kh:$id', value: jsonEncode({'fp': fp, 'type': type, 'added': DateTime.now().millisecondsSinceEpoch}));
    n++;
  }
  if (context.mounted) toast(context, list.isEmpty ? tr('Faylda server açarı tapılmadı') : tr('$n server açarı əlavə olundu'));
  return n;
}

// ---------------- own order ("Öz sıram") ----------------
num hostOrderOf(Item h) => num.tryParse('${h.d['order'] ?? ''}') ?? double.infinity;
int manualCompare(Item a, Item b) {
  final c = hostOrderOf(a).compareTo(hostOrderOf(b));
  return c != 0 ? c : a.title.toLowerCase().compareTo(b.title.toLowerCase());
}
bool get manualOrderOn => AppPrefs.instance.hostSort == 'manual';
List<Item> _inGroup(VaultStore st, String g, [String except = '']) => st.hosts.where((y) => y.s('group').trim() == g && y.id != except).toList()..sort(manualCompare);

/// Next free number at the end of a group.
int nextOrder(VaultStore st, String g, [String except = '']) {
  var m = 0;
  for (final y in _inGroup(st, g, except)) { final o = hostOrderOf(y); if (o != double.infinity && o > m) m = o.toInt(); }
  return m + 1;
}

/// Numbers the hosts of every group 1, 2, 3… in their current own order; only changed hosts are saved.
void renumberGroups(VaultStore st) {
  final groups = {for (final h in st.hosts) h.s('group').trim()};
  for (final g in groups) {
    final list = _inGroup(st, g);
    for (var i = 0; i < list.length; i++) {
      if (hostOrderOf(list[i]) != i + 1) st.save('hosts', Item(list[i].id, {'order': i + 1}));
    }
  }
}

/// Puts a host at position [pos] (1-based) in its group and renumbers the group.
void placeHost(VaultStore st, String id, String g, int pos) {
  final list = _inGroup(st, g, id);
  final ids = [for (final y in list) y.id];
  ids.insert((pos - 1).clamp(0, ids.length), id);
  for (var i = 0; i < ids.length; i++) {
    final y = st.byId('hosts', ids[i]);
    if (ids[i] == id || y == null || hostOrderOf(y) != i + 1) st.save('hosts', Item(ids[i], {'order': i + 1}));
  }
}

Item? groupItem(VaultStore st, String name) {
  for (final g in st.groups) { if (g.s('kind').isEmpty && g.s('name') == name) return g; }
  return null;
}

num groupOrderOf(VaultStore st, String name) { final g = groupItem(st, name); return g == null ? double.infinity : hostOrderOf(g); }

/// Groups in their own order; groups without a number come last, by name.
List<String> groupsByOrder(VaultStore st) {
  final names = st.groupNames();
  final pos = {for (var i = 0; i < names.length; i++) names[i]: i};
  return names..sort((a, b) { final x = groupOrderOf(st, a), y = groupOrderOf(st, b); return x == y ? pos[a]!.compareTo(pos[b]!) : x.compareTo(y); });
}

/// Groups as the list shows them now.
List<String> groupsShown(VaultStore st) => manualOrderOn ? groupsByOrder(st) : AppPrefs.instance.hostSort == 'za' ? st.groupNames().reversed.toList() : st.groupNames();

/// Numbers the groups 1, 2, 3… as listed. A group that so far exists only as a name on its hosts gets its own record.
void numberGroups(VaultStore st, List<String> names, {String? except}) {
  for (var i = 0; i < names.length; i++) {
    if (names[i] == except) continue;
    final g = groupItem(st, names[i]);
    if (g == null || hostOrderOf(g) != i + 1) st.save('groups', Item(g?.id ?? '', {if (g == null) 'name': names[i], 'order': i + 1}));
  }
}

/// Saves the group panel: a new name (also on its hosts) and/or a new place. [pos] 0 = end of the list, null = unchanged.
void saveGroup(VaultStore st, String old, String name, int? pos) {
  int? order;
  if (pos != null) {
    final names = groupsByOrder(st)..remove(old);
    final at = pos == 0 ? names.length : (pos - 1).clamp(0, names.length);
    names.insert(at, old);
    order = at + 1;
    numberGroups(st, names, except: old);
  }
  if (name != old) { for (final h in st.hosts.where((h) => h.s('group').trim() == old)) { st.save('hosts', Item(h.id, {'group': name})); } }
  if (name == old && order == null) return;
  final gi = st.groups.where((x) => x.s('kind').isEmpty && x.s('name') == old).toList();
  st.save('groups', Item(gi.isEmpty ? '' : gi.first.id, {'name': name, 'order': ?order}));
  for (final x in gi.skip(1)) { st.delete('groups', x.id); }
}

/// "Öz sıram" switch: on = your order; off = last opened first (numbers stay as they are).
void setManualOrder(bool on) {
  final st = VaultStore.instance;
  if (on && st != null) { renumberGroups(st); numberGroups(st, groupsByOrder(st)); }
  AppPrefs.instance.hostSort = on ? 'manual' : 'recent';
  AppPrefs.instance.save();
}
