// Writers for other SSH clients' import formats. Same formats and rules as desktop/renderer/exporters.js: change both together.
import 'dart:convert';
import 'dart:typed_data';

class ExportRow {
  final String label, host, protocol, username, password, domain, path, notes;
  final int port;
  final List<String> folder, tags;
  const ExportRow({required this.label, required this.host, required this.port, required this.protocol, this.username = '', this.password = '', this.domain = '', this.path = '', this.notes = '', this.folder = const [], this.tags = const []});
}

class ExportFormat {
  final String kind, name, ext, hint;
  final bool secrets; // the format can carry passwords
  final List<String> protocols;
  const ExportFormat(this.kind, this.name, this.ext, this.secrets, this.protocols, this.hint);
}

const exportFormats = [
  ExportFormat('mobaxterm', 'MobaXterm', 'mxtsessions', false, ['ssh', 'telnet', 'rdp', 'http', 'https'], 'MobaXterm-də: Sessions siyahısında sağ düymə → Import sessions from file'),
  ExportFormat('termius', 'Termius', 'csv', true, ['ssh', 'telnet'], 'Termius-da: Hosts → New host yanındakı ox → Import → CSV'),
  ExportFormat('putty', 'PuTTY', 'reg', false, ['ssh', 'telnet'], 'Windows-da .reg faylını iki dəfə klikləyin, sessiyalar PuTTY-yə əlavə olunacaq'),
  ExportFormat('securecrt', 'SecureCRT', 'xml', false, ['ssh', 'telnet'], 'SecureCRT-də: Tools → Import Settings'),
  ExportFormat('mremoteng', 'mRemoteNG', 'csv', true, ['ssh', 'telnet', 'rdp', 'http', 'https'], 'mRemoteNG-də: File → Import → Import from File'),
  ExportFormat('sshconfig', 'ssh_config', 'txt', false, ['ssh'], 'Məzmunu ~/.ssh/config faylına əlavə edin (OpenSSH, VS Code və s.)'),
];

String _oneLine(String s) => s.replaceAll(RegExp(r'[\x00-\x1f\x7f]+'), ' ').trim();
bool _isIp6(String s) => RegExp(r'^[0-9a-f:.%]*:[0-9a-f:.%]*:', caseSensitive: false).hasMatch(s);

// Letters that Windows-1252 (or plain ASCII) can't hold, e.g. Azerbaijani ə ğ ş ı İ.
const _latin = {'ə': 'e', 'Ə': 'E', 'ğ': 'g', 'Ğ': 'G', 'ş': 's', 'Ş': 'S', 'ı': 'i', 'İ': 'I'};
const _ascii = {'ö': 'o', 'Ö': 'O', 'ü': 'u', 'Ü': 'U', 'ç': 'c', 'Ç': 'C', 'é': 'e', 'è': 'e', 'ä': 'a', 'Ä': 'A', 'á': 'a', 'à': 'a', 'â': 'a', 'ñ': 'n'};
String _toLatin1(String s) => [for (final r in s.runes) _latin[String.fromCharCode(r)] ?? (r < 0x80 || (r >= 0xa0 && r <= 0xff) ? String.fromCharCode(r) : '_')].join();
String _toAscii(String s) => [for (final r in s.runes) _latin[String.fromCharCode(r)] ?? _ascii[String.fromCharCode(r)] ?? (r < 0x80 ? String.fromCharCode(r) : '_')].join();
Uint8List _utf8(String s) => Uint8List.fromList(utf8.encode(s));
Uint8List _utf16(String s) => Uint8List.fromList([0xff, 0xfe, for (final n in s.codeUnits) ...[n & 255, n >> 8]]); // as regedit writes it

/// "name", "name (2)", "name (3)"… compared without case: these clients use names as keys.
String Function(String, String) _uniquer() {
  final seen = <String>{};
  return (scope, name) {
    var n = name;
    for (var i = 2; !seen.add('$scope\n$n'.toLowerCase()); i++) { n = '$name ($i)'; }
    return n;
  };
}

String _csvCell(String v, String sep) => RegExp('["\\r\\n$sep]').hasMatch(v) ? '"${v.replaceAll('"', '""')}"' : v;
String _webUrl(ExportRow r) {
  final def = r.protocol == 'https' ? 443 : 80;
  return '${r.protocol}://${_isIp6(r.host) ? '[${r.host}]' : r.host}${r.port != def ? ':${r.port}' : ''}${r.path.isNotEmpty && !r.path.startsWith('/') ? '/' : ''}${r.path}';
}

/// Folders in first-seen order, each parent before its children.
List<List<String>> _folderTree(List<ExportRow> rows) {
  final out = <List<String>>[[]];
  final seen = {jsonEncode(const [])};
  for (final r in rows) {
    for (var i = 1; i <= r.folder.length; i++) {
      final f = r.folder.sublist(0, i);
      if (seen.add(jsonEncode(f))) out.add(f);
    }
  }
  return out;
}

Uint8List _mobaxterm(List<ExportRow> rows) {
  String name(String s) { final n = _toLatin1(_oneLine(s)).replaceAll(RegExp(r'[=#%\\[\]]'), '-').trim(); return n.isEmpty ? '-' : n; }
  String val(String s) => _toLatin1(_oneLine(s)).replaceAll('%', '__PERCENT__').replaceAll('#', '__DIEZE__');
  const term = 'MobaFont%10%0%0%-1%15%236,236,236%30,30,30%180,180,192%0%-1%0%%xterm%-1%0%_Std_Colors_0_%80%24%0%1%-1%<none>%%0%0%-1%0';
  final unique = _uniquer();
  final groups = <String, List<String>>{for (final f in _folderTree(rows)) f.map(name).join('\\'): []};
  for (final r in rows) {
    final path = r.folder.map(name).join('\\');
    final u = val(r.username);
    final (icon, s) = switch (r.protocol) {
      'ssh' => (109, '0%${val(r.host)}%${r.port}%$u%%-1%-1%%%%%0%${u.isNotEmpty ? 0 : -1}%0%%%-1%-1%0%0%%1080%%0%0%1%%0%%%%0%-1%-1%0%%%0'),
      'telnet' => (98, '1%${val(r.host)}%${r.port}%$u%'),
      'rdp' => (91, '4%${val(r.host)}%${r.port}%${val(r.domain.isNotEmpty && r.username.isNotEmpty ? '${r.domain}\\${r.username}' : r.username)}%0%0%0%0%-1%0%0%-1%%%%%0%0%%-1%%-1%-1%0%-1%0%-1%0%0%0%0'),
      _ => (313, '11%${val(_webUrl(r))}%-1%-1%-1%-1%-1%-1%-1%0%0%3%-1%-1%0%-1%0%-1%0%%'),
    };
    groups[path]!.add('${unique(path, name(r.label))}=#$icon#$s#$term#0#${val(r.notes)}#-1');
  }
  final out = <String>[];
  var n = 0;
  groups.forEach((path, lines) {
    out.addAll([n > 0 ? '[Bookmarks_$n]' : '[Bookmarks]', 'SubRep=$path', 'ImgNum=${n > 0 ? 41 : 42}', ...lines, '']);
    n++;
  });
  return Uint8List.fromList('${out.join('\r\n')}\r\n'.codeUnits);
}

Uint8List _termius(List<ExportRow> rows) {
  String part(String s) => _oneLine(s).replaceAll(RegExp(r'[/\\]'), '-'); // "/" separates a group from its subgroup
  final out = [
    ['Groups', 'Label', 'Tags', 'Hostname/IP', 'Protocol', 'Port', 'Username', 'Password'],
    for (final r in rows) [r.folder.map(part).join('/'), _oneLine(r.label), r.tags.map((t) => _oneLine(t).replaceAll(',', ' ')).join(','), r.host, r.protocol, '${r.port}', _oneLine(r.username), r.password],
  ];
  return _utf8('${out.map((c) => c.map((v) => _csvCell(v, ',')).join(',')).join('\r\n')}\r\n');
}

Uint8List _putty(List<ExportRow> rows) {
  final unique = _uniquer();
  String str(String s) => '"${_oneLine(s).replaceAll('\\', '\\\\').replaceAll('"', '\\"')}"';
  String munge(String s) => [for (var i = 0; i < s.length; i++) RegExp(r'[ \\*?%]').hasMatch(s[i]) || (s[i] == '.' && i == 0) ? '%${s.codeUnitAt(i).toRadixString(16).toUpperCase().padLeft(2, '0')}' : s[i]].join();
  const root = r'HKEY_CURRENT_USER\Software\SimonTatham\PuTTY\Sessions';
  final out = ['Windows Registry Editor Version 5.00', '', '[$root]', ''];
  for (final r in rows) { // PuTTY has no folders: the group goes in front of the name
    final n = unique('', _toAscii([...r.folder, r.label].map(_oneLine).join(' - ')).replaceAll(RegExp(r'[\[\]]'), '_'));
    out.addAll(['[$root\\${munge(n)}]', '"HostName"=${str(r.host)}', '"Protocol"="${r.protocol}"', '"PortNumber"=dword:${r.port.toRadixString(16).padLeft(8, '0')}', '"UserName"=${str(r.username)}', '']);
  }
  return _utf16('${out.join('\r\n')}\r\n');
}

class _Node { final kids = <String, _Node>{}; final rows = <ExportRow>[]; }
Uint8List _securecrt(List<ExportRow> rows) {
  String esc(String s) => _oneLine(s).replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');
  String name(String s) { final n = _oneLine(s).replaceAll(RegExp(r'[\\/:*?"<>|]'), '-'); return n.isEmpty ? '-' : n; } // sessions are stored as files
  final top = _Node();
  for (final r in rows) {
    var t = top;
    for (final f in r.folder.map(name)) { t = t.kids.putIfAbsent(f, _Node.new); }
    t.rows.add(r);
  }
  final out = ['<?xml version="1.0" encoding="UTF-8"?>', '<VanDyke version="3.0">'];
  void walk(_Node t, String title, int d) {
    final p = '\t' * d, q = '$p\t\t';
    final unique = _uniquer();
    out.add('$p<key name="${esc(title)}">');
    t.kids.forEach((k, v) { unique('', k); walk(v, k, d + 1); });
    for (final r in t.rows) {
      final ssh = r.protocol == 'ssh';
      out.addAll(['$p\t<key name="${esc(unique('', name(r.label)))}">', '$q<dword name="Is Session">1</dword>', '$q<string name="Protocol Name">${ssh ? 'SSH2' : 'Telnet'}</string>',
        '$q<string name="Hostname">${esc(r.host)}</string>', '$q<string name="Username">${esc(r.username)}</string>', '$q<dword name="${ssh ? '[SSH2] Port' : 'Port'}">${r.port}</dword>', '$p\t</key>']);
    }
    out.add('$p</key>');
  }
  walk(top, 'Sessions', 1);
  return _utf8([...out, '</VanDyke>', ''].join('\r\n'));
}

Uint8List _mremoteng(List<ExportRow> rows) {
  // Older versions split lines on ";" without looking at quotes, so names lose it; only a password may need quoting.
  String c(String s) => _oneLine(s).replaceAll(';', ',').replaceAll('"', "'");
  final ids = {jsonEncode(const []): ''};
  final out = [['Name', 'Id', 'Parent', 'NodeType', 'Description', 'Icon', 'Panel', 'Username', 'Password', 'Domain', 'Hostname', 'Protocol', 'Port']];
  for (final (i, f) in _folderTree(rows).skip(1).indexed) {
    final id = 'sshvault-folder-${i + 1}';
    ids[jsonEncode(f)] = id;
    out.add([c(f.last), id, ids[jsonEncode(f.sublist(0, f.length - 1))]!, 'Container', '', 'mRemoteNG', 'General', '', '', '', '', 'SSH2', '22']);
  }
  const proto = {'ssh': 'SSH2', 'telnet': 'Telnet', 'rdp': 'RDP', 'http': 'HTTP', 'https': 'HTTPS'};
  for (final (i, r) in rows.indexed) {
    out.add([c(r.label), 'sshvault-host-${i + 1}', ids[jsonEncode(r.folder)]!, 'Connection', c(r.notes), 'mRemoteNG', 'General', c(r.username), _csvCell(r.password, ';'), c(r.domain), c(r.host), proto[r.protocol]!, '${r.port}']);
  }
  return _utf8('${out.map((x) => x.join(';')).join('\r\n')}\r\n');
}

Uint8List _sshconfig(List<ExportRow> rows) {
  final unique = _uniquer();
  String word(String s) { s = _oneLine(s); return RegExp(r'\s').hasMatch(s) ? '"${s.replaceAll('"', '')}"' : s; }
  final out = <String>[];
  for (final r in rows) {
    var alias = _oneLine(r.label).replaceAll(RegExp(r'''[\s,"'#*?!=\\]+'''), '-').replaceAll(RegExp(r'^-+|-+$'), '');
    if (alias.isEmpty) alias = r.host;
    alias = unique('', alias).replaceFirstMapped(RegExp(r' \((\d+)\)$'), (m) => '-${m[1]}');
    if (r.folder.isNotEmpty) out.add('# ${r.folder.map(_oneLine).join(' / ')}');
    out.addAll(['Host $alias', '    HostName ${r.host}', '    Port ${r.port}', if (r.username.isNotEmpty) '    User ${word(r.username)}', '']);
  }
  return _utf8(out.join('\n'));
}

/// Bytes of the file, or null when the target program can't import any of these hosts.
Uint8List? writeExport(String kind, List<ExportRow> rows) {
  final f = exportFormats.firstWhere((x) => x.kind == kind);
  final ok = rows.where((r) => f.protocols.contains(r.protocol)).toList();
  if (ok.isEmpty) return null;
  return switch (kind) { 'mobaxterm' => _mobaxterm(ok), 'termius' => _termius(ok), 'putty' => _putty(ok), 'securecrt' => _securecrt(ok), 'mremoteng' => _mremoteng(ok), _ => _sshconfig(ok) };
}
