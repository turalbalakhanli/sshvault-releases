import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xterm/xterm.dart' show TerminalTheme;
import 'highlight.dart';
import 'main.dart' show acc, mute, panel, rebuildAll;
import 'prefs.dart';
import 'terminal.dart' show TermPrefs;
import 'themes.dart';
import 'updater.dart';
import 'i18n.dart';
import 'hostio.dart';

const languages = [('az', 'Azərbaycan'), ('en', 'English'), ('ru', 'Русский'), ('tr', 'Türkçe')];
const hostSorts = [('recent', 'Son açılan birinci'), ('az', 'A-dan Z-yə'), ('za', 'Z-dən A-ya'), ('new', 'Yenidən köhnəyə'), ('old', 'Köhnədən yeniyə')];

class SettingsScreen extends StatefulWidget {
  final String version;
  const SettingsScreen({super.key, this.version = ''});
  @override
  State<SettingsScreen> createState() => _SettingsState();
}

class _SettingsState extends State<SettingsScreen> {
  AppPrefs get p => AppPrefs.instance;
  void _set(VoidCallback f) { setState(f); p.save(); }

  Widget _head(String t) => Padding(padding: const EdgeInsets.fromLTRB(16, 22, 16, 6), child: Text(t, style: const TextStyle(color: acc, fontWeight: FontWeight.w600, fontSize: 13)));
  Widget _sw(String t, String? sub, bool v, ValueChanged<bool> f) => SwitchListTile(title: Text(t), subtitle: sub == null ? null : Text(sub, style: const TextStyle(color: mute, fontSize: 12)), value: v, onChanged: f);
  Widget _pick<T>(String t, String? sub, T value, List<(T, String)> opts, ValueChanged<T> f) => ListTile(
        title: Text(t),
        subtitle: Text(tr(opts.firstWhere((o) => o.$1 == value, orElse: () => opts.first).$2) + (sub == null ? '' : '\n$sub'), style: const TextStyle(color: mute, fontSize: 12)),
        isThreeLine: sub != null,
        trailing: const Icon(Icons.chevron_right),
        onTap: () async {
          final r = await showDialog<T>(context: context, builder: (d) => SimpleDialog(title: Text(t), children: [
            for (final o in opts)
              ListTile(title: Text(tr(o.$2)), trailing: o.$1 == value ? const Icon(Icons.check, color: acc) : null, onTap: () => Navigator.pop(d, o.$1)),
          ]));
          if (r != null) f(r);
        },
      );

  Future<void> _color(String id) async {
    const palette = [0xFFFF5C57, 0xFFE05D5D, 0xFFFF8A65, 0xFFFF9F43, 0xFFF3C969, 0xFFFFEB3B, 0xFFC5E478, 0xFF5AF78E, 0xFF2FBF8F, 0xFF4DD0E1,
      0xFF57C7FF, 0xFF3D8BD9, 0xFF7C9CFF, 0xFFB48EAD, 0xFFC792EA, 0xFFFF79C6, 0xFFF48FB1, 0xFFFFFFFF, 0xFFB0BEC5, 0xFF78909C];
    final r = await showDialog<int>(context: context, builder: (d) => AlertDialog(
      title: Text(tr(hlGroups.firstWhere((g) => g.$1 == id).$2)),
      content: Wrap(spacing: 10, runSpacing: 10, children: [
        for (final c in palette)
          InkWell(onTap: () => Navigator.pop(d, c), child: Container(width: 38, height: 38, decoration: BoxDecoration(color: Color(c), shape: BoxShape.circle, border: Border.all(color: c == p.hlColors[id] ? Colors.white : Colors.transparent, width: 3)))),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(d, AppPrefs.hlDefaults[id]), child: Text(tr('Standart'))), TextButton(onPressed: () => Navigator.pop(d), child: Text(tr('Ləğv et')))],
    ));
    if (r != null) _set(() => p.hlColors[id] = r);
  }

  @override
  Widget build(BuildContext context) {
    final th = terminalThemes[TermPrefs.theme] ?? terminalThemes.values.first;
    final sample = Highlighter(p.hlColors, p.hlOn);
    return Scaffold(
      appBar: AppBar(title: Text(tr('Ayarlar'))),
      body: ListView(padding: EdgeInsets.only(bottom: 30), children: [
        _head(tr('Ümumi')),
        _pick(tr('Dil'), null, p.lang, languages, (v) { _set(() => p.lang = v); WidgetsBinding.instance.addPostFrameCallback((_) => rebuildAll()); }),
        _pick(tr('Host siyahısı'), null, p.hostView, [('list', tr('Siyahı')), ('grid', tr('Kartlar'))], (v) => _set(() => p.hostView = v)),
        _sw(tr('Öz sıram'), tr('Açıq: hostlar və qruplar sıra nömrəsinə görə (1, 2, 3…). Bağlı: son açılan host birinci, nömrələr dəyişmir'), p.hostSort == 'manual', (v) => setState(() => setManualOrder(v))),
        if (p.hostSort != 'manual') _pick(tr('Sıralama'), null, p.hostSort, hostSorts, (v) => _set(() => p.hostSort = v)),
        _head(tr('Terminal')),
        ListTile(
          title: Text(tr('Tema')),
          subtitle: Text(TermPrefs.theme, style: const TextStyle(color: mute, fontSize: 12)),
          trailing: themeSwatch(th),
          onTap: () async { await Navigator.push(context, MaterialPageRoute(builder: (_) => const ThemesScreen())); setState(() {}); },
        ),
        ListTile(
          title: Text(tr('Şrift ölçüsü')),
          subtitle: Slider(min: 8, max: 28, divisions: 40, value: TermPrefs.size.clamp(8, 28), label: TermPrefs.size.toStringAsFixed(1), onChanged: (v) => setState(() { TermPrefs.size = v; TermPrefs.save(); })),
          trailing: Text('${TermPrefs.size.toStringAsFixed(1)} pt'),
        ),
        _pick(tr('Emulyasiya tipi'), tr('Serverə bildirilən terminal növü (TERM)'), p.termType, [for (final t in ['xterm-256color', 'xterm', 'xterm-color', 'vt100', 'vt220', 'linux', 'screen-256color', 'tmux-256color']) (t, t)], (v) => _set(() => p.termType = v)),
        _sw(tr('Telefonun öz klaviaturası'), tr('Üzən rejim, sürüşdürərək yazma və klaviaturanın digər funksiyaları. Söndürsəniz, təkliflərsiz sadə klaviatura açılır'), p.fullKeyboard, (v) => _set(() => p.fullKeyboard = v)),
        _sw(tr('Avtomatik yenidən qoşulma'), tr('Bağlantı qopanda sessiyanı özü bərpa etsin'), p.autoReconnect, (v) => _set(() => p.autoReconnect = v)),
        _pick(tr('Zəng (bell)'), tr('Server siqnal göndərəndə'), p.bell, [('off', tr('Söndür')), ('vibrate', tr('Vibrasiya')), ('visual', tr('Vizual'))], (v) => _set(() => p.bell = v)),
        _pick(tr('Geri sürüşdürmə (scrollback)'), tr('Yeni sessiyalara tətbiq olunur'), p.scrollback, [(1000, tr('1 000 sətir')), (5000, tr('5 000 sətir')), (10000, tr('10 000 sətir')), (50000, tr('50 000 sətir')), (100000, tr('100 000 sətir'))], (v) => _set(() => p.scrollback = v)),
        _head(tr('Açar söz vurğusu')),
        _sw(tr('Açar sözləri rənglə'), tr('Terminal çıxışında xəta, xəbərdarlıq, IP və s. avtomatik rənglənsin'), p.highlight, (v) => _set(() => p.highlight = v)),
        if (p.highlight)
          for (final g in hlGroups)
            ListTile(
              leading: InkWell(onTap: () => _color(g.$1), child: Container(width: 30, height: 30, decoration: BoxDecoration(color: Color(p.hlColors[g.$1]!), shape: BoxShape.circle))),
              title: Text(tr(g.$2)),
              trailing: Switch(value: p.hlOn[g.$1] != false, onChanged: (v) => _set(() => p.hlOn[g.$1] = v)),
              onTap: () => _color(g.$1),
            ),
        if (p.highlight)
          Container(
            margin: const EdgeInsets.fromLTRB(16, 6, 16, 0),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: th.background, borderRadius: BorderRadius.circular(10)),
            child: ansiText(sample('Gi0/1 is up, line protocol is down\nWARNING: disk almost full\nERROR: connection refused by 10.0.0.5\nINFO: service started — OK\nDEBUG: mac 00:1a:2b:3c:4d:5e'), th.foreground),
          ),
        _head('SSH'),
        _pick(tr('Keepalive intervalı'), tr('Bağlantının boşda qopmaması üçün serverə siqnal'), p.keepalive, [(0, tr('Söndür')), (10, tr('10 saniyə')), (15, tr('15 saniyə')), (30, tr('30 saniyə')), (60, tr('60 saniyə')), (120, tr('120 saniyə'))], (v) => _set(() => p.keepalive = v)),
        _sw(tr('Host əməliyyat sistemini müəyyən et'), tr('Qoşulanda serverin sistemi (Ubuntu, Debian…) tanınıb hostda göstərilir'), p.detectOs, (v) => _set(() => p.detectOs = v)),
        _sw(tr('Post-kvant açar mübadiləsi'), tr('mlkem768x25519. Server dəstəkləmirsə adi alqoritmə keçir'), p.pqKex, (v) => _set(() => p.pqKex = v)),
        _head(tr('Proqram')),
        ListTile(title: Text(tr('Versiya')), subtitle: Text(widget.version, style: const TextStyle(color: mute)), trailing: TextButton(onPressed: () => checkForUpdate(context, manual: true), child: Text(tr('Yeniləməni yoxla')))),
      ]),
    );
  }
}

/// Renders text with the 24-bit colour codes the highlighter emits.
Widget ansiText(String s, Color fg) {
  final spans = <TextSpan>[];
  Color? c;
  for (final part in s.split(RegExp(r'(?=\x1b\[)|(?<=\x1b\[[0-9;]*m)'))) {
    final m = RegExp(r'^\x1b\[([0-9;]*)m$').firstMatch(part);
    if (m != null) {
      final ps = m[1]!.split(';');
      c = ps[0] == '38' && ps.length >= 5 ? Color.fromARGB(255, int.parse(ps[2]), int.parse(ps[3]), int.parse(ps[4])) : null;
      continue;
    }
    spans.add(TextSpan(text: part, style: TextStyle(color: c ?? fg)));
  }
  return Text.rich(TextSpan(children: spans), style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5, height: 1.4));
}

Widget themeSwatch(TerminalTheme t) => Container(
      width: 56, height: 36, padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(color: t.background, borderRadius: BorderRadius.circular(6), border: Border.all(color: t.foreground.withValues(alpha: .25))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Container(height: 4, width: 34, color: t.foreground),
        Container(height: 4, width: 26, color: t.blue),
        Row(children: [Container(height: 4, width: 10, color: t.green), const SizedBox(width: 3), Container(height: 4, width: 10, color: t.yellow), const SizedBox(width: 3), Container(height: 4, width: 6, color: t.red)]),
      ]),
    );

/// Theme list, used in Settings and in the terminal's side panel.
class ThemeList extends StatelessWidget {
  final VoidCallback onPick;
  final ScrollController? controller;
  final bool compact;
  const ThemeList({super.key, required this.onPick, this.controller, this.compact = false});
  @override
  Widget build(BuildContext context) => ListView(controller: controller, padding: const EdgeInsets.only(bottom: 20), children: [
        for (final e in terminalThemes.entries)
          ListTile(
            dense: compact,
            leading: themeSwatch(e.value),
            title: Text(e.key, maxLines: 1, overflow: TextOverflow.ellipsis),
            selected: e.key == TermPrefs.theme,
            selectedTileColor: acc.withValues(alpha: .08),
            trailing: e.key == TermPrefs.theme ? const Icon(Icons.check, color: acc) : null,
            onTap: () { HapticFeedback.selectionClick(); TermPrefs.theme = e.key; TermPrefs.save(); onPick(); },
          ),
      ]);
}

class ThemesScreen extends StatefulWidget {
  const ThemesScreen({super.key});
  @override
  State<ThemesScreen> createState() => _ThemesState();
}

class _ThemesState extends State<ThemesScreen> {
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(tr('Temalar'))),
        backgroundColor: panel,
        body: ThemeList(onPick: () => setState(() {})),
      );
}
