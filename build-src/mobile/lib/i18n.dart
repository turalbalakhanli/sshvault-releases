import 'i18n_data.dart';
import 'prefs.dart';

/// Interface language. The app is written in Azerbaijani; tr() looks a text up in the shared
/// dictionary (i18n/src, same as the Windows app). Texts with values inside ("5 host") match
/// patterns such as "{0} host". Terminal messages keep their colour codes.
const _idx = {'en': 0, 'ru': 1, 'tr': 2};
final _patterns = <(RegExp, List<String>, String)>[
  for (final e in i18nData.entries)
    if (e.key.contains(RegExp(r'\{\d\}')))
      (RegExp('^${e.key.split(RegExp(r'(?=\{\d\})|(?<=\{\d\})')).map((p) => RegExp(r'^\{\d\}$').hasMatch(p) ? '(?<g${p[1]}>[\\s\\S]+?)' : RegExp.escape(p)).join()}\$'), e.value, e.key),
]..sort((a, b) => b.$3.length.compareTo(a.$3.length));
final _cache = <String, String>{};
final _esc = RegExp(r'\x1b\[[0-9;?]*[A-Za-z]|\r|\n');

String tr(String s) {
  final lang = AppPrefs.instance.lang;
  final i = _idx[lang];
  if (i == null || s.isEmpty) return s;
  final key = '$lang\u0000$s';
  final hit = _cache[key];
  if (hit != null) return hit;
  String out;
  if (_esc.hasMatch(s)) {
    // translate the text between colour codes / line breaks
    final b = StringBuffer();
    var last = 0;
    for (final m in _esc.allMatches(s)) { b..write(_trim(s.substring(last, m.start), i))..write(m[0]); last = m.end; }
    b.write(_trim(s.substring(last), i));
    out = b.toString();
  } else {
    out = _trim(s, i);
  }
  if (_cache.length > 5000) _cache.clear();
  return _cache[key] = out;
}

String _trim(String s, int i) {
  final m = RegExp(r'^(\s*)([\s\S]*?)(\s*)$').firstMatch(s)!;
  final core = m[2]!;
  if (core.isEmpty) return s;
  final t = _core(core, i);
  return t == core ? s : '${m[1]}$t${m[3]}';
}

String _core(String core, int i) {
  final e = i18nData[core];
  if (e != null) return e[i].isEmpty ? core : e[i];
  for (final (re, v, k) in _patterns) {
    final m = re.firstMatch(core);
    if (m == null) continue;
    final tpl = v[i].isEmpty ? k : v[i];
    return tpl.replaceAllMapped(RegExp(r'\{(\d)\}'), (x) {
      final g = m.namedGroup('g${x[1]}') ?? '';
      return i18nData.containsKey(g) || _patterns.any((p) => p.$1.hasMatch(g)) ? _core(g, i) : g;
    });
  }
  return core;
}

/// Texts of the RDP page, passed to it in the app's language.
Map<String, String> rdpPageTexts() => {
      for (final s in ['Qoşulur…', 'Klaviatura', 'Kopyala', 'Yapışdır', 'Seans bitdi:', 'Seans bağlandı', 'RDP qoşulmadı:', 'Siçan rejimi: barmaqla göstəricini sürüşdürün, toxunuş = klik', 'Toxunma rejimi: toxunduğunuz yerə klik edilir']) s: tr(s),
    };
