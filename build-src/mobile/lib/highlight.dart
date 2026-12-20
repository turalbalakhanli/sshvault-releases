/// Keyword highlighting for terminal output (same rules as the Windows app): colours words such as
/// "error" or IP addresses, never inside escape sequences, and not while a full-screen program runs.
const hlGroups = [
  ('error', 'Xəta', r'\b(?:errors?|fail(?:ed|ure|s)?|fatal|denied|refused|critical|panic|invalid|unreachable|timed? ?out|down)\b'),
  ('warning', 'Xəbərdarlıq', r'\b(?:warn(?:ing|ings)?|deprecated|caution|retry(?:ing)?)\b'),
  ('ok', 'Uğurlu (OK)', r'\b(?:ok|success(?:ful|fully)?|succeeded|done|passed|active|running|enabled|connected|up)\b'),
  ('info', 'Məlumat', r'\b(?:info|notice|note)\b'),
  ('debug', 'Debug', r'\b(?:debug|trace|verbose)\b'),
  ('net', 'IP və MAC ünvanlar', r'\b(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)(?:\.(?:25[0-5]|2[0-4]\d|1?\d?\d)){3}(?:/\d{1,2})?|(?:[0-9a-f]{2}[:-]){5}[0-9a-f]{2}|(?:[0-9a-f]{4}\.){2}[0-9a-f]{4})\b'),
];

final _esc = RegExp(r'\x1b(?:\[[0-?]*[ -/]*[@-~]|\][^\x07\x1b]*(?:\x07|\x1b\\)|[PX^_][^\x1b]*\x1b\\|[ -/]*[0-~])');
final _partial = RegExp(r'\x1b(?:\[[0-?]*[ -/]*|\][^\x07\x1b]*\x1b?|[PX^_][^\x1b]*\x1b?|[ -/]*)?$');
final _altOn = RegExp(r'^\x1b\[\?(?:1049|1047|47)h$'), _altOff = RegExp(r'^\x1b\[\?(?:1049|1047|47)l$');

class Highlighter {
  final RegExp? _re;
  final List<String> _codes;
  String _carry = '';
  bool _alt = false, _tinted = false;
  Highlighter._(this._re, this._codes);
  factory Highlighter(Map<String, int> colors, Map<String, bool> on) {
    final parts = <String>[], codes = <String>[];
    for (final g in hlGroups) {
      if (on[g.$1] == false) continue;
      final c = colors[g.$1] ?? 0xFFFFFFFF;
      parts.add('(${g.$3})');
      codes.add('\x1b[38;2;${(c >> 16) & 255};${(c >> 8) & 255};${c & 255}m');
    }
    return Highlighter._(parts.isEmpty ? null : RegExp(parts.join('|'), caseSensitive: false), codes);
  }

  String _color(String t) {
    if (_re == null || t.isEmpty) return t;
    return t.replaceAllMapped(_re, (m) {
      for (var i = 0; i < _codes.length; i++) { if (m.group(i + 1) != null) return '${_codes[i]}${m[0]}\x1b[39m'; }
      return m[0]!;
    });
  }

  static bool _sgr(String seq, bool cur) {
    final ps = seq.substring(2, seq.length - 1).split(RegExp('[;:]'));
    for (var i = 0; i < ps.length; i++) {
      final n = ps[i].isEmpty ? 0 : int.tryParse(ps[i]) ?? -1;
      if (n == 0 || n == 39) { cur = false; }
      else if ((n >= 30 && n <= 37) || (n >= 90 && n <= 97)) { cur = true; }
      else if (n == 38) { cur = true; i += (i + 1 < ps.length && ps[i + 1] == '5') ? 2 : 4; }
      else if (n == 48) { i += (i + 1 < ps.length && ps[i + 1] == '5') ? 2 : 4; }
    }
    return cur;
  }

  String call(String chunk) {
    if (_re == null) return chunk;
    var s = _carry + chunk;
    _carry = '';
    final p = _partial.firstMatch(s);
    if (p != null && p[0]!.isNotEmpty && p[0]!.length <= 4096) { _carry = p[0]!; s = s.substring(0, s.length - _carry.length); }
    final out = StringBuffer();
    var last = 0;
    for (final m in _esc.allMatches(s)) {
      final text = s.substring(last, m.start);
      out.write(_alt || _tinted ? text : _color(text));
      final e = m[0]!;
      out.write(e);
      if (_altOn.hasMatch(e)) { _alt = true; }
      else if (_altOff.hasMatch(e)) { _alt = false; }
      else if (e.length > 2 && e[1] == '[' && e.endsWith('m')) { _tinted = _sgr(e, _tinted); }
      last = m.end;
    }
    final rest = s.substring(last);
    out.write(_alt || _tinted ? rest : _color(rest));
    return out.toString();
  }
}

/// What the server runs, from "cat /etc/os-release; echo __UNAME__; uname -sr".
(String, String)? parseOs(String out) {
  final parts = out.split('__UNAME__');
  final kv = <String, String>{};
  for (final m in RegExp(r'^([A-Z_]+)=("?)(.*)\2\s*$', multiLine: true).allMatches(parts[0])) { kv[m[1]!] = m[3]!; }
  if ((kv['ID'] ?? '').isNotEmpty) return (kv['ID']!.toLowerCase(), kv['PRETTY_NAME'] ?? kv['NAME'] ?? kv['ID']!);
  final u = (parts.length > 1 ? parts[1] : '').trim().split(RegExp(r'\s+'));
  if (RegExp(r'^(Linux|Darwin|FreeBSD|OpenBSD|NetBSD|SunOS)$').hasMatch(u[0])) {
    final mac = u[0] == 'Darwin';
    return (mac ? 'macos' : u[0].toLowerCase(), '${mac ? 'macOS' : u[0]}${u.length > 1 ? ' ${u[1]}' : ''}');
  }
  return null;
}
