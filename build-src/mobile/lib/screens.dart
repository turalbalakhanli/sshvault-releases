import 'package:cryptography/cryptography.dart';
import 'package:file_picker/file_picker.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:local_auth/local_auth.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'main.dart';
import 'sftp.dart';
import 'ssh.dart';
import 'sync.dart';
import 'terminal.dart';
import 'updater.dart';
import 'rdp.dart';
import 'prefs.dart';
import 'settings.dart';
import 'i18n.dart';
import 'hostio.dart';
import 'web.dart';

const _sections = [
  ('hosts', 'Hostlar', Icons.dns_outlined),
  ('rdp', 'RDP', Icons.desktop_windows_outlined),
  ('http', 'HTTP', Icons.language),
  ('https', 'HTTPS', Icons.lock_outline),
  ('keys', 'Keychain', Icons.key_outlined),
  ('forwards', 'Port yönləndirmə', Icons.swap_horiz),
  ('snippets', 'Snippetlər', Icons.code),
  ('known', 'Tanınan hostlar', Icons.verified_user_outlined),
  ('logs', 'Jurnal', Icons.history),
];
const _cGroup = Color(0xFF2A4A6B), _cHost = Color(0xFF1F4D3E), _cKey = Color(0xFF5A4A1F), _cSnip = Color(0xFF45306B), _cFwd = Color(0xFF1F4A5A);

Widget avatar(IconData i, Color c) => Container(width: 40, height: 40, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(10)), child: Icon(i, size: 20, color: Colors.white));
Widget sectionHeader(String t, [int? n]) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
    child: Row(children: [Text(t, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)), if (n != null) ...[const SizedBox(width: 8), Text('$n', style: const TextStyle(color: mute))]]));
Widget emptyText(String t) => Padding(padding: const EdgeInsets.all(40), child: Text(t, textAlign: TextAlign.center, style: const TextStyle(color: mute, height: 1.5)));
String fmtTime(int ms) => ms == 0 ? '' : DateTime.fromMillisecondsSinceEpoch(ms).toString().substring(0, 16);

class HomeScreen extends StatefulWidget {
  final User user;
  final SecretKey vkey;
  const HomeScreen({super.key, required this.user, required this.vkey});
  @override
  State<HomeScreen> createState() => _HomeState();
}

class _HomeState extends State<HomeScreen> {
  late final VaultStore store = VaultStore(widget.user.uid, widget.vkey);
  String section = 'hosts';
  String version = '';

  @override
  void initState() {
    super.initState();
    store.addListener(_r);
    Sessions.instance.addListener(_r);
    Forwards.instance.addListener(_r);
    PackageInfo.fromPlatform().then((i) => setState(() => version = i.version));
    WidgetsBinding.instance.addPostFrameCallback((_) => checkForUpdate(context));
  }

  void _r() { if (mounted) setState(() {}); }

  @override
  void dispose() {
    store.removeListener(_r);
    Sessions.instance.removeListener(_r);
    Forwards.instance.removeListener(_r);
    store.dispose();
    super.dispose();
  }

  void _vaultMenu() => showModalBottomSheet(
        context: context,
        builder: (c) => SafeArea(
          child: ListView(shrinkWrap: true, children: [
            ListTile(title: Text(tr('Seyflər'), style: TextStyle(fontWeight: FontWeight.bold))),
            for (final v in [Item('', {'name': tr('Şəxsi')}), ...store.vaults])
              ListTile(leading: const Icon(Icons.shield_outlined), title: Text(v.s('name')), trailing: v.id == store.vaultId ? const Icon(Icons.check, color: acc) : null,
                  onTap: () { Navigator.pop(c); store.switchVault(v.id); }),
            ListTile(leading: const Icon(Icons.add), title: Text(tr('Yeni seyf')), onTap: () async {
              Navigator.pop(c);
              final n = await promptText(context, tr('Yeni seyf'), '', hint: tr('məs. İş'));
              if (n != null && n.isNotEmpty) store.switchVault(await store.save('vaults', Item('', {'name': n})));
            }),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final title = tr(_sections.firstWhere((s) => s.$1 == section).$2);
    final counts = {'hosts': store.hosts.length, 'rdp': store.hosts.where((h) => h.s('protocol') == 'rdp').length, 'http': store.hosts.where((h) => h.s('protocol') == 'http').length, 'https': store.hosts.where((h) => h.s('protocol') == 'https').length, 'keys': store.keys.length, 'forwards': store.forwards.length, 'snippets': store.snippets.length};
    return Scaffold(
      appBar: AppBar(title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title),
        InkWell(onTap: _vaultMenu, child: Row(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.shield_outlined, size: 13, color: mute), const SizedBox(width: 4),
          Text(store.vaultName(store.vaultId), style: const TextStyle(fontSize: 12, color: mute)), const Icon(Icons.arrow_drop_down, size: 16, color: mute),
        ])),
      ]), actions: [
        Padding(padding: const EdgeInsets.only(right: 8), child: Tooltip(message: store.online ? tr('Sinxron') : tr('Oflayn'), child: Icon(store.online ? Icons.cloud_done : Icons.cloud_off, color: store.online ? acc : Colors.orange, size: 20))),
      ]),
      drawer: Drawer(
        backgroundColor: panel,
        child: SafeArea(
          // Scrollable so every item is reachable on short screens / landscape; the account block
          // still sits at the bottom when everything fits.
          child: CustomScrollView(slivers: [SliverFillRemaining(hasScrollBody: false, child: Column(children: [
            Padding(padding: const EdgeInsets.fromLTRB(20, 20, 20, 14), child: Align(alignment: Alignment.centerLeft, child: logo())),
            for (final s in _sections)
              ListTile(
                leading: Icon(s.$3, color: section == s.$1 ? acc : null),
                title: Text(tr(s.$2), style: TextStyle(color: section == s.$1 ? acc : null, fontWeight: section == s.$1 ? FontWeight.w600 : null)),
                trailing: (counts[s.$1] ?? 0) > 0 ? Text('${counts[s.$1]}', style: const TextStyle(color: mute)) : null,
                selected: section == s.$1,
                selectedTileColor: acc.withValues(alpha: .08),
                onTap: () {
                  if (section == 'hosts' && s.$1 == 'hosts') HostsPage.lastGroup = null; // tapping "Hostlar" again goes to the top
                  setState(() => section = s.$1);
                  Navigator.pop(context);
                },
              ),
            const Spacer(),
            const Divider(height: 1),
            ListTile(title: Text(widget.user.email ?? '', style: const TextStyle(fontSize: 13)), subtitle: Text('v$version', style: const TextStyle(color: mute, fontSize: 12))),
            ListTile(leading: const Icon(Icons.fingerprint), title: Text(tr('Barmaq izi ilə açılış')), trailing: FutureBuilder<String?>(
              future: storage.read(key: 'bio:${widget.user.uid}'),
              builder: (_, s) => Switch(value: s.data == '1', onChanged: (v) async {
                if (v) {
                  if (!await Bio.verify(tr('Barmaq izi ilə açılışı aktiv edin'))) return;
                  await Sync.rememberKey(widget.user.uid, widget.vkey);
                  await storage.write(key: 'bio:${widget.user.uid}', value: '1');
                } else {
                  await storage.delete(key: 'bio:${widget.user.uid}');
                }
                setState(() {});
              }),
            )),
            ListTile(leading: const Icon(Icons.upload_outlined), title: Text(tr('Bütün hostları export et…')), onTap: () { Navigator.pop(context); exportAll(context, store); }),
            ListTile(leading: const Icon(Icons.settings_outlined), title: Text(tr('Ayarlar')), onTap: () { Navigator.pop(context); Navigator.push(context, MaterialPageRoute(builder: (_) => SettingsScreen(version: version))); }),
            ListTile(leading: const Icon(Icons.system_update_outlined), title: Text(tr('Yeniləməni yoxla')), onTap: () { Navigator.pop(context); checkForUpdate(context, manual: true); }),
            ListTile(leading: const Icon(Icons.logout, color: Colors.redAccent), title: Text(tr('Hesabdan çıx')), onTap: () async {
              Navigator.pop(context);
              if (!await confirm(context, tr('Hesabdan çıxılsın?'), tr('Açıq sessiyalar bağlanacaq.'), ok: tr('Çıx'))) return;
              Sessions.instance.closeAll();
              await Sync.signOut(widget.user.uid);
            }),
          ]))]),
        ),
      ),
      body: switch (section) {
        'keys' => KeysPage(store: store),
        'forwards' => ForwardsPage(store: store),
        'snippets' => SnippetsPage(store: store),
        'known' => const KnownPage(),
        'logs' => LogsPage(store: store),
        'rdp' => HostsPage(key: const ValueKey('rdp'), store: store, rdp: true),
        'http' => HostsPage(key: const ValueKey('http'), store: store, web: 'http'),
        'https' => HostsPage(key: const ValueKey('https'), store: store, web: 'https'),
        _ => HostsPage(key: const ValueKey('hosts'), store: store),
      },
    );
  }
}

// ---------------- Hosts ----------------
int _age(Item h) => h.i('created') > 0 ? h.i('created') : h.i('_ts');
List<Item> sortHosts(Iterable<Item> l) {
  final s = AppPrefs.instance.hostSort;
  int byName(Item a, Item b) => a.title.toLowerCase().compareTo(b.title.toLowerCase());
  num ord(Item h) => num.tryParse('${h.d['order'] ?? ''}') ?? double.infinity;
  int manual(Item a, Item b) { final c = ord(a).compareTo(ord(b)); return c != 0 ? c : byName(a, b); }
  int recent(Item a, Item b) { final c = b.i('lastUsed').compareTo(a.i('lastUsed')); return c != 0 ? c : byName(a, b); }
  return l.toList()..sort(switch (s) {
    'za' => (a, b) => byName(b, a),
    'new' => (a, b) => _age(b).compareTo(_age(a)),
    'old' => (a, b) => _age(a).compareTo(_age(b)),
    'manual' => manual,
    'recent' => recent,
    _ => byName,
  });
}
const _osColors = {'ubuntu': 0xFFE95420, 'debian': 0xFFD70A53, 'centos': 0xFF932279, 'rhel': 0xFFCC0000, 'fedora': 0xFF51A2DA, 'rocky': 0xFF10B981, 'almalinux': 0xFF0F4266, 'alpine': 0xFF0D597F, 'arch': 0xFF1793D1, 'opensuse': 0xFF73BA25, 'opensuse-leap': 0xFF73BA25, 'raspbian': 0xFFC51A4A, 'kali': 0xFF367BF0, 'linuxmint': 0xFF87CF3E, 'amzn': 0xFFFF9900, 'ol': 0xFFC74634, 'freebsd': 0xFFAB2B28, 'openbsd': 0xFFF2CA30, 'macos': 0xFF8E8E93, 'linux': 0xFF444444, 'manjaro': 0xFF35BF5C, 'nixos': 0xFF5277C3, 'sles': 0xFF30BA78};
Widget hostAvatar(Item h) {
  if (h.s('protocol') == 'rdp') return avatar(Icons.desktop_windows_outlined, const Color(0xFF1F4A7A));
  if (isWebHost(h)) return avatar(h.s('protocol') == 'https' ? Icons.lock_outline : Icons.language, const Color(0xFF1D5A4A));
  if (h.s('os').isEmpty) return avatar(Icons.dns_outlined, _cHost);
  final name = (h.s('osName').isNotEmpty ? h.s('osName') : h.s('os')).replaceFirst(RegExp(r'^(Red Hat|Rocky|Alma|Oracle|Amazon)\s*', caseSensitive: false), '').trim();
  final letter = h.s('osName').isNotEmpty && RegExp(r'^(Red Hat|Rocky|Alma|Oracle|Amazon)', caseSensitive: false).hasMatch(h.s('osName')) ? h.s('osName')[0] : (name.isEmpty ? '?' : name[0].toUpperCase());
  return Tooltip(message: h.s('osName'), child: Container(width: 40, height: 40, alignment: Alignment.center, decoration: BoxDecoration(color: Color(_osColors[h.s('os')] ?? 0xFF3A6EA5), borderRadius: BorderRadius.circular(10)),
      child: Text(letter, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 17))));
}
void openTerminal(BuildContext c, Session s) => Navigator.push(c, MaterialPageRoute(builder: (_) => TerminalScreen(session: s)));

class HostsPage extends StatefulWidget {
  final VaultStore store;
  final bool rdp; // RDP section: only remote desktop hosts, no groups
  final String? web; // HTTP / HTTPS section: only web UI hosts of that protocol
  const HostsPage({super.key, required this.store, this.rdp = false, this.web});
  bool get flat => rdp || web != null;
  /// The open group is remembered while you visit other sections (Keychain, Snippetlər…) and come back.
  static String? lastGroup;
  @override
  State<HostsPage> createState() => _HostsPageState();
}

class _HostsPageState extends State<HostsPage> {
  String filter = '';
  String? get group => HostsPage.lastGroup;
  set group(String? v) => HostsPage.lastGroup = v;
  String? tag;
  final search = TextEditingController();
  VaultStore get st => widget.store;

  bool _match(Item h) {
    if (tag != null && !h.tags.contains(tag)) return false;
    final f = filter.toLowerCase();
    return f.isEmpty || [h.s('label'), h.s('host'), h.s('username'), h.s('group'), ...h.tags].any((v) => v.toLowerCase().contains(f));
  }

  bool _quick(String text) {
    final m = RegExp(r'^(?:ssh\s+)?(?:([^@\s]+)@)?([^\s:]+)(?::(\d+))?(?:\s+-p\s*(\d+))?$').firstMatch(text.trim());
    if (m == null || !text.contains('@')) return false;
    final h = Item('', {'host': m.group(2), 'username': m.group(1) ?? 'root', 'port': int.tryParse(m.group(3) ?? m.group(4) ?? '') ?? 22, 'authType': 'password', 'label': ''});
    () async {
      final pw = await promptText(context, tr('${h.s('username')}@${h.s('host')} üçün parol'), '');
      if (pw == null || !mounted) return;
      h.d['password'] = pw;
      openTerminal(context, Sessions.instance.start(h));
    }();
    search.clear();
    setState(() => filter = '');
    return true;
  }

  void _hostMenu(Item h) => showModalBottomSheet(
        context: context,
        builder: (c) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(title: Text(h.title, style: const TextStyle(fontWeight: FontWeight.bold)), subtitle: Text(isWebHost(h) ? webUrlOf(h) : '${h.s('username')}@${h.s('host')}:${h.i('port', 22)}', style: const TextStyle(color: mute))),
            ListTile(leading: Icon(h.s('protocol') == 'rdp' ? Icons.desktop_windows_outlined : isWebHost(h) ? Icons.language : Icons.terminal), title: Text(isWebHost(h) ? tr('Brauzerdə aç') : tr('Qoşul')), onTap: () { Navigator.pop(c); _open(h); }),
            if (isWebHost(h)) ListTile(leading: const Icon(Icons.link), title: Text(tr('Ünvanı kopyala')), onTap: () { Navigator.pop(c); Clipboard.setData(ClipboardData(text: webUrlOf(h))); toast(context, tr('Kopyalandı')); }),
            if (h.s('protocol') != 'rdp' && !isWebHost(h)) ListTile(leading: const Icon(Icons.folder_open), title: const Text('SFTP'), onTap: () { Navigator.pop(c); Navigator.push(context, MaterialPageRoute(builder: (_) => SftpScreen(host: h))); }),
            ListTile(leading: const Icon(Icons.edit_outlined), title: Text(tr('Redaktə et')), onTap: () { Navigator.pop(c); editHost(context, st, h); }),
            if (h.d['telnet'] == true && !isWebHost(h)) ListTile(leading: const Icon(Icons.lan_outlined), title: Text(tr('Telnet ilə qoşul')), onTap: () { Navigator.pop(c); openTerminal(context, Sessions.instance.start(h, telnet: true)); }),
            ListTile(leading: const Icon(Icons.copy), title: Text(tr('Kopyasını yarat')), onTap: () { Navigator.pop(c); final x = h.copy()..id = ''; x.d['label'] = '${h.title} (kopya)'; st.save('hosts', x); }),
            ListTile(leading: const Icon(Icons.upload_outlined), title: Text(tr('Export et…')), onTap: () { Navigator.pop(c); exportDialog(context, st, [h], h.title); }),
            ListTile(leading: const Icon(Icons.delete_outline, color: Colors.redAccent), title: Text(tr('Sil'), style: TextStyle(color: Colors.redAccent)), onTap: () async {
              Navigator.pop(c);
              if (await confirm(context, tr('Host silinsin?'), tr('"${h.title}" bütün cihazlardan silinəcək.'))) st.delete('hosts', h.id);
            }),
          ]),
        ),
      );

  /// Name and place of a group, as in the group panel on the computer.
  Future<void> _editGroup(String g) async {
    final o = groupOrderOf(st, g);
    final before = o == double.infinity ? '' : '${o.toInt()}';
    final name = TextEditingController(text: g), order = TextEditingController(text: before);
    String err = '';
    await showDialog<void>(
      context: context,
      builder: (d) => StatefulBuilder(builder: (d, set) {
        void save() {
          final n = name.text.trim();
          if (n.isEmpty) return set(() => err = tr('Qrupun adını yazın.'));
          if (n != g && st.groupNames().contains(n)) return set(() => err = tr('Bu adda qrup var'));
          final t = order.text.trim();
          saveGroup(st, g, n, t == before ? null : t.isEmpty ? 0 : (int.tryParse(t) ?? 1).clamp(1, 1 << 30));
          Navigator.pop(d);
          if (mounted) setState(() { if (group == g) group = n; });
        }
        return AlertDialog(
          scrollable: true,
          title: Text(tr('Qrup məlumatları')),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(controller: name, decoration: InputDecoration(labelText: tr('Qrupun adı')), onSubmitted: (_) => save()),
            const SizedBox(height: 12),
            TextField(controller: order, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr('Sıra nömrəsi'), hintText: tr('Boş = siyahının sonu')), onSubmitted: (_) => save()),
            SwitchListTile(contentPadding: EdgeInsets.zero, dense: true, value: manualOrderOn, onChanged: (v) { set(() => setManualOrder(v)); setState(() {}); }, title: Text(tr('Öz sıramı işlət'))),
            Text(tr('Öz sıram açıq olanda qruplar bu nömrəyə görə düzülür (1, 2, 3…). Tutub sürüşdürəndə də dəyişir.'), style: const TextStyle(color: mute, fontSize: 12)),
            if (err.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(err, style: const TextStyle(color: Colors.redAccent))),
          ]),
          actions: [TextButton(onPressed: () => Navigator.pop(d), child: Text(tr('Ləğv et'))), TextButton(onPressed: save, child: Text(tr('Saxla')))],
        );
      }),
    );
  }

  void _groupMenu(String g) => showModalBottomSheet(
        context: context,
        builder: (c) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(title: Text(g, style: const TextStyle(fontWeight: FontWeight.bold))),
            ListTile(leading: const Icon(Icons.edit_outlined), title: Text(tr('Redaktə et')), onTap: () { Navigator.pop(c); _editGroup(g); }),
            ListTile(leading: const Icon(Icons.badge_outlined), title: Text(tr('Bütün hostlara kimlik təyin et')), onTap: () async {
              Navigator.pop(c);
              var ids = st.identities;
              if (ids.isEmpty) { final id = await editIdentity(context, st, Item('', {})); if (id == null || !mounted) return; ids = st.identities; }
              if (!mounted) return;
              final pick = await showDialog<String>(context: context, builder: (d) => SimpleDialog(title: Text(tr('Kimlik seçin')), children: [
                for (final i in st.identities) SimpleDialogOption(onPressed: () => Navigator.pop(d, i.id), child: Text('${i.title} (${i.s('username')})')),
              ]));
              final idn = pick == null ? null : st.byId('identities', pick);
              if (idn == null) return;
              final inside = st.hosts.where((h) => h.s('group').trim() == g).toList();
              for (final h in inside) { st.save('hosts', Item(h.id, {'authType': 'identity', 'identityId': idn.id, 'username': idn.s('username'), 'password': ''})); }
              if (mounted) toast(context, tr('${inside.length} hosta kimlik təyin olundu'));
            }),
            ListTile(leading: const Icon(Icons.upload_outlined), title: Text(tr('Qrupu export et…')), onTap: () { Navigator.pop(c); exportDialog(context, st, sortHosts(st.hosts.where((h) => h.s('group').trim() == g)), g); }),
            ListTile(leading: const Icon(Icons.delete_outline, color: Colors.redAccent), title: Text(tr('Qrupu sil'), style: TextStyle(color: Colors.redAccent)), onTap: () async {
              Navigator.pop(c);
              final inside = st.hosts.where((h) => h.s('group').trim() == g).toList();
              if (!await confirm(context, tr('Qrup silinsin?'), inside.isEmpty ? tr('Qrup boşdur.') : tr('İçindəki ${inside.length} host silinməyəcək, qrupsuz qalacaq.'))) return;
              for (final h in inside) { final x = h.copy(); x.d['group'] = ''; st.save('hosts', x); }
              for (final x in st.groups.where((x) => x.s('name') == g)) { st.delete('groups', x.id); }
              setState(() => group = null);
            }),
          ]),
        ),
      );

  void _open(Item h) {
    if (h.s('protocol') == 'rdp') { touchHost(h); openRdp(context, h, st.resolve(h)); return; }
    if (isWebHost(h)) { touchHost(h); openWeb(context, h, st.resolve(h)); return; }
    openTerminal(context, Sessions.instance.start(h));
  }

  // ---- drag & drop: long-press a host, then drop it on another host (new position) or on a group / "Hostlar" (move) ----
  void _reorder(String id, Item target, List<Item> siblings) {
    final moving = st.byId('hosts', id);
    if (moving == null || id == target.id) return;
    final from = siblings.indexWhere((x) => x.id == id);
    final after = from >= 0 && from < siblings.indexOf(target);
    final list = siblings.where((x) => x.id != id).toList();
    list.insert(list.indexOf(target) + (after ? 1 : 0), moving);
    final g = target.s('group').trim();
    final searching = filter.isNotEmpty || tag != null;
    list.removeWhere((y) => y.id != id && y.s('group').trim() != g); // number only the target's group
    for (var i = 0; i < list.length; i++) {
      final y = list[i];
      final order = i + 1;
      final patch = <String, dynamic>{};
      if (num.tryParse('${y.d['order'] ?? ''}') != order) patch['order'] = order;
      if (y.id == id && y.s('group').trim() != g && !searching && !widget.flat) patch['group'] = g;
      if (patch.isNotEmpty) st.save('hosts', Item(y.id, patch));
    }
    if (!manualOrderOn) {
      AppPrefs.instance.hostSort = 'manual';
      AppPrefs.instance.save();
      toast(context, tr('Öz sıram açıldı'));
    }
    setState(() {});
  }

  void _moveToGroup(String id, String g) {
    final h = st.byId('hosts', id);
    if (h == null || h.s('group').trim() == g) return;
    st.save('hosts', Item(id, {'group': g, 'order': nextOrder(st, g, id)}));
    toast(context, g.isEmpty ? tr('"${h.title}" qrupdan çıxarıldı') : tr('"${h.title}" → $g'));
  }

  Widget _draggable(Item h, Widget child) => LongPressDraggable<String>(
        data: h.id,
        hapticFeedbackOnStart: true,
        feedback: Material(
          color: Colors.transparent,
          child: Container(
            width: 230,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(12), border: Border.all(color: acc), boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 12)]),
            child: Row(children: [hostAvatar(h), const SizedBox(width: 10), Expanded(child: Text(h.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)))]),
          ),
        ),
        childWhenDragging: Opacity(opacity: .35, child: child),
        child: child,
      );

  void _reorderGroup(String moving, String target) {
    final names = groupsShown(st);
    final to = names.indexOf(target);
    names..remove(moving)..insert(to, moving);
    numberGroups(st, names);
    if (!manualOrderOn) {
      AppPrefs.instance.hostSort = 'manual';
      AppPrefs.instance.save();
      toast(context, tr('Öz sıram açıldı'));
    }
    setState(() {});
  }

  Widget _draggableGroup(String g, Widget child) => LongPressDraggable<Object>(
        data: _GroupDrag(g),
        hapticFeedbackOnStart: true,
        feedback: Material(
          color: Colors.transparent,
          child: Container(
            width: 200,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(12), border: Border.all(color: acc), boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 12)]),
            child: Row(children: [avatar(Icons.folder_outlined, _cGroup), const SizedBox(width: 10), Expanded(child: Text(g, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)))]),
          ),
        ),
        childWhenDragging: Opacity(opacity: .35, child: child),
        child: child,
      );

  Widget _hostTarget(Item h, List<Item> siblings, Widget child) => DragTarget<String>(
        onWillAcceptWithDetails: (d) => d.data != h.id,
        onAcceptWithDetails: (d) => _reorder(d.data, h, siblings),
        builder: (c, cand, _) {
          if (cand.isEmpty) return child;
          final from = siblings.indexWhere((x) => x.id == cand.first);
          final after = from >= 0 && from < siblings.indexOf(h);
          final side = BorderSide(color: acc, width: 3);
          return Container(decoration: BoxDecoration(border: after ? Border(bottom: side) : Border(top: side)), child: child);
        },
      );

  /// Takes hosts (moves them into the group) and other groups (puts them in this place).
  Widget _groupTarget(String g, Widget child) => DragTarget<Object>(
        onWillAcceptWithDetails: (d) => d.data is String || (d.data is _GroupDrag && g.isNotEmpty && (d.data as _GroupDrag).name != g),
        onAcceptWithDetails: (d) { final v = d.data; if (v is _GroupDrag) { _reorderGroup(v.name, g); } else { _moveToGroup(v as String, g); } },
        builder: (c, cand, _) => cand.isEmpty ? child : Container(decoration: BoxDecoration(border: Border.all(color: acc, width: 2), borderRadius: BorderRadius.circular(12)), child: child),
      );

  String _sub(Item h) => isWebHost(h) ? '${webUrlOf(h).replaceFirst(RegExp(r'/$'), '')}${h.s('username').isNotEmpty ? ', ${h.s('username')}' : ''}' : '${h.s('protocol') == 'rdp' ? 'rdp' : 'ssh'}, ${h.s('username')}${h.s('osName').isNotEmpty ? ' · ${h.s('osName')}' : ''}';
  /// Hosts as a list or as cards (Settings › Host siyahısı, or the button next to search).
  List<Widget> _hostList(List<Item> list) {
    if (AppPrefs.instance.hostView != 'grid' || list.isEmpty) return [for (final h in list) _hostTarget(h, list, _draggable(h, _hostTile(h)))];
    return [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: GridView.count(
          crossAxisCount: MediaQuery.of(context).size.width > 600 ? 3 : 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          childAspectRatio: 2.2,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          children: [
            for (final h in list)
              _hostTarget(h, list, _draggable(h, Material(
                color: panel,
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => _open(h),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 10, 0, 10),
                    child: Row(children: [
                      hostAvatar(h),
                      const SizedBox(width: 10),
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                        Text(h.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                        Text(_sub(h), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: mute, fontSize: 11.5)),
                      ])),
                      SizedBox(width: 34, child: IconButton(padding: EdgeInsets.zero, icon: const Icon(Icons.more_vert, size: 18, color: mute), onPressed: () => _hostMenu(h))),
                    ]),
                  ),
                ),
              ))),
          ],
        ),
      ),
    ];
  }

  Widget _tools() => Row(mainAxisSize: MainAxisSize.min, children: [
        PopupMenuButton<String>(
          icon: const Icon(Icons.sort),
          tooltip: tr('Sırala'),
          onSelected: (v) => setState(() {
            if (v == 'manual') { setManualOrder(!manualOrderOn); return; }
            AppPrefs.instance.hostSort = v;
            AppPrefs.instance.save();
          }),
          itemBuilder: (_) => [
            CheckedPopupMenuItem(value: 'manual', checked: manualOrderOn, child: Text(tr('Öz sıram (sıra nömrəsi)'))),
            const PopupMenuDivider(),
            for (final o in hostSorts) CheckedPopupMenuItem(value: o.$1, checked: AppPrefs.instance.hostSort == o.$1, child: Text(tr(o.$2)))],
        ),
        IconButton(
          icon: Icon(AppPrefs.instance.hostView == 'grid' ? Icons.view_list_outlined : Icons.grid_view_outlined),
          tooltip: AppPrefs.instance.hostView == 'grid' ? tr('Siyahı') : tr('Kartlar'),
          onPressed: () => setState(() { AppPrefs.instance.hostView = AppPrefs.instance.hostView == 'grid' ? 'list' : 'grid'; AppPrefs.instance.save(); }),
        ),
        if (!widget.flat)
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert),
            onSelected: (v) {
              if (v == 'export') exportAll(context, st);
              if (v == 'import') importSshVault(context, st);
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'export', child: ListTile(dense: true, contentPadding: EdgeInsets.zero, leading: const Icon(Icons.upload_outlined), title: Text(tr('Bütün hostları export et…')))),
              PopupMenuItem(value: 'import', child: ListTile(dense: true, contentPadding: EdgeInsets.zero, leading: const Icon(Icons.download_outlined), title: Text(tr('SSH Vault faylını idxal et…')))),
            ],
          ),
      ]);

  Widget _hostTile(Item h) => ListTile(
        leading: hostAvatar(h),
        title: Text(h.title),
        subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_sub(h), style: const TextStyle(color: mute, fontSize: 12)),
          if (h.tags.isNotEmpty)
            Padding(padding: const EdgeInsets.only(top: 4), child: Wrap(spacing: 4, runSpacing: 4, children: [for (final t in h.tags) _chip(t)])),
        ]),
        trailing: IconButton(icon: const Icon(Icons.more_vert), onPressed: () => _hostMenu(h)),
        onTap: () => _open(h),
      );

  Widget _rdpBuild(BuildContext context) {
    final proto = widget.web ?? 'rdp';
    final name = proto.toUpperCase();
    final list = sortHosts(st.hosts.where((h) => h.s('protocol') == proto && _match(h)));
    final all = st.hosts.where((h) => h.s('protocol') == proto).length;
    return Scaffold(
      floatingActionButton: FloatingActionButton(
        backgroundColor: acc,
        foregroundColor: Colors.black,
        tooltip: tr('Yeni $name host'),
        child: const Icon(Icons.add),
        onPressed: () => editHost(context, st, Item('', {'protocol': proto, 'port': {'rdp': 3389, 'http': 80, 'https': 443}[proto], 'username': '', 'group': ''})),
      ),
      body: ListView(padding: const EdgeInsets.only(bottom: 90), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: TextField(
            controller: search,
            autocorrect: false,
            decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: tr('$name host axtar…'), suffixIcon: _tools()),
            onChanged: (v) => setState(() => filter = v),
          ),
        ),
        sectionHeader(filter.isEmpty ? (widget.web != null ? tr('Veb interfeyslər') : tr('Uzaq masaüstləri')) : tr('Nəticələr'), list.length),
        if (all == 0) emptyText(widget.web != null ? tr('Hələ $name host yoxdur. Veb interfeysi olan cihazları (kamera, switch, access point, router…) əlavə edin, proqramın içindəki brauzerdə açılacaq.') : tr('Hələ RDP host yoxdur. + ilə Windows server və ya kompüter əlavə edin.')),
        if (all > 0 && list.isEmpty) emptyText(tr('Heç nə tapılmadı.')),
        ..._hostList(list),
      ]),
    );
  }

  Widget _chip(String t) => Container(padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2), decoration: BoxDecoration(color: const Color(0xFF223040), borderRadius: BorderRadius.circular(6)), child: Text(t, style: const TextStyle(fontSize: 11, color: Color(0xFF9FB4C8))));

  @override
  Widget build(BuildContext context) {
    if (widget.flat) return _rdpBuild(context);
    final searching = filter.isNotEmpty || tag != null;
    if (group != null && st.hosts.isNotEmpty && !st.groupNames().contains(group)) group = null;
    final groups = groupsShown(st);
    var list = sortHosts(st.hosts.where(_match));
    if (!searching) list = list.where((h) => group == null ? h.s('group').trim().isEmpty : h.s('group').trim() == group).toList();
    final tags = <String>{for (final h in st.hosts) ...h.tags}.toList()..sort();
    final sessions = Sessions.instance.list;
    return Scaffold(
      floatingActionButton: FloatingActionButton(
        backgroundColor: acc,
        foregroundColor: Colors.black,
        child: const Icon(Icons.add),
        onPressed: () => showModalBottomSheet(
          context: context,
          builder: (c) => SafeArea(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              ListTile(leading: const Icon(Icons.dns_outlined), title: Text(tr('Yeni host')), onTap: () { Navigator.pop(c); editHost(context, st, Item('', {'group': group ?? ''})); }),
              ListTile(leading: const Icon(Icons.folder_outlined), title: Text(tr('Yeni qrup')), onTap: () async {
                Navigator.pop(c);
                final n = await promptText(context, tr('Yeni qrup'), '', hint: tr('Qrupun adı'));
                if (n != null && n.isNotEmpty && !st.groupNames().contains(n)) st.save('groups', Item('', {'name': n}));
              }),
            ]),
          ),
        ),
      ),
      body: ListView(padding: const EdgeInsets.only(bottom: 90), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: TextField(
            controller: search,
            autocorrect: false,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: tr('Host axtar və ya istifadəçi@host yaz'),
              suffixIcon: Row(mainAxisSize: MainAxisSize.min, children: [
                if (search.text.contains('@')) IconButton(icon: const Icon(Icons.arrow_forward, color: acc), tooltip: tr('Qoşul'), onPressed: () { if (!_quick(search.text)) toast(context, tr('Format: istifadəçi@host[:port]')); }),
                _tools(),
              ]),
            ),
            onChanged: (v) => setState(() => filter = v),
            onSubmitted: (v) => _quick(v),
          ),
        ),
        if (tags.isNotEmpty)
          SizedBox(
            height: 44,
            child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6), children: [
              for (final t in tags)
                Padding(padding: const EdgeInsets.only(right: 6), child: FilterChip(label: Text(t), selected: tag == t, onSelected: (v) => setState(() => tag = v ? t : null), visualDensity: VisualDensity.compact)),
            ]),
          ),
        if (sessions.isNotEmpty && !searching && group == null) ...[
          sectionHeader(tr('Aktiv sessiyalar'), sessions.length),
          for (final s in sessions)
            ListTile(
              leading: avatar(Icons.terminal, s.connected ? _cHost : const Color(0xFF4A2A2A)),
              title: Text(s.host.title),
              subtitle: Text(s.connected ? tr('Qoşulub') : tr('Bağlıdır'), style: TextStyle(color: s.connected ? acc : mute, fontSize: 12)),
              trailing: IconButton(icon: const Icon(Icons.close), onPressed: () => Sessions.instance.close(s)),
              onTap: () => openTerminal(context, s),
            ),
        ],
        if (group != null && !searching)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 8, 0),
            child: Row(children: [
              _groupTarget('', TextButton.icon(onPressed: () => setState(() => group = null), icon: const Icon(Icons.arrow_back, size: 18), label: Text(tr('Hostlar')))),
              const Text('›', style: TextStyle(color: mute)),
              const SizedBox(width: 8),
              Expanded(child: Text(group!, style: const TextStyle(fontWeight: FontWeight.w600))),
              IconButton(icon: const Icon(Icons.edit_outlined, size: 20), tooltip: tr('Redaktə et'), onPressed: () => _editGroup(group!)),
              IconButton(icon: const Icon(Icons.more_horiz), onPressed: () => _groupMenu(group!)),
            ]),
          ),
        if (group == null && !searching && groups.isNotEmpty) ...[
          sectionHeader(tr('Qruplar'), groups.length),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: GridView.count(
              crossAxisCount: MediaQuery.of(context).size.width > 600 ? 3 : 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              childAspectRatio: 2.6,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              children: [
                for (final g in groups)
                  _groupTarget(g, _draggableGroup(g, Material(
                    color: panel,
                    borderRadius: BorderRadius.circular(12),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => setState(() => group = g),
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Row(children: [
                          avatar(Icons.folder_outlined, _cGroup),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                              Text(g, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                              Text(tr('${st.hosts.where((h) => h.s('group').trim() == g).length} host'), style: const TextStyle(color: mute, fontSize: 12)),
                            ]),
                          ),
                          SizedBox(width: 34, child: IconButton(padding: EdgeInsets.zero, icon: const Icon(Icons.more_vert, size: 18, color: mute), tooltip: tr('Daha çox'), onPressed: () => _groupMenu(g))),
                        ]),
                      ),
                    ),
                  ))),
              ],
            ),
          ),
        ],
        if (list.isNotEmpty || (groups.isEmpty && !searching)) sectionHeader(searching ? tr('Nəticələr') : tr('Hostlar'), list.length),
        if (st.hosts.isEmpty) emptyText(tr('Hələ host yoxdur. + ilə əlavə edin, kompüterdə də görünəcək.')),
        if (st.hosts.isNotEmpty && searching && list.isEmpty) emptyText(tr('Heç nə tapılmadı.')),
        ..._hostList(list),
      ]),
    );
  }
}

void editHost(BuildContext context, VaultStore st, Item h) => Navigator.push(context, MaterialPageRoute(builder: (_) => HostEditScreen(store: st, host: h.copy())));

class _GroupDrag { const _GroupDrag(this.name); final String name; }

/// Bottom sheet with every existing tag: tick one or several, or type a new one. Returns null when dismissed.
Future<List<String>?> pickTags(BuildContext context, Set<String> existing, List<String> selected) => showModalBottomSheet<List<String>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _TagSheet(existing: existing, selected: selected),
    );

class _TagSheet extends StatefulWidget {
  const _TagSheet({required this.existing, required this.selected});
  final Set<String> existing;
  final List<String> selected;
  @override
  State<_TagSheet> createState() => _TagSheetState();
}

class _TagSheetState extends State<_TagSheet> {
  final ctl = TextEditingController();
  late final known = {...widget.existing, ...widget.selected};
  late final sel = [...widget.selected];

  @override
  void dispose() {
    ctl.dispose();
    super.dispose();
  }

  void _add() {
    final v = ctl.text.replaceAll(',', ' ').trim();
    ctl.clear();
    if (v.isNotEmpty) {
      known.add(v);
      if (!sel.contains(v)) sel.add(v);
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final q = ctl.text.trim().toLowerCase();
    final list = known.where((t) => t.toLowerCase().contains(q)).toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 8, 4),
            child: Row(children: [
              Expanded(child: Text(tr('Teqlər'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16))),
              TextButton(onPressed: () { _add(); Navigator.pop(context, sel); }, child: Text(tr('Hazır'))),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              controller: ctl, autofocus: known.isEmpty, autocorrect: false,
              decoration: InputDecoration(hintText: tr('Teq əlavə et…'), isDense: true, suffixIcon: q.isEmpty ? null : IconButton(icon: const Icon(Icons.add), onPressed: _add)),
              onSubmitted: (_) => _add(),
              onChanged: (v) => v.endsWith(',') ? _add() : setState(() {}),
            ),
          ),
          Flexible(
            child: ListView(shrinkWrap: true, children: [
              for (final t in list)
                CheckboxListTile(
                  title: Text(t), value: sel.contains(t), dense: true, controlAffinity: ListTileControlAffinity.trailing,
                  onChanged: (v) => setState(() { v == true ? sel.add(t) : sel.remove(t); ctl.clear(); }),
                ),
            ]),
          ),
        ]),
      ),
    );
  }
}

class HostEditScreen extends StatefulWidget {
  final VaultStore store;
  final Item host;
  const HostEditScreen({super.key, required this.store, required this.host});
  @override
  State<HostEditScreen> createState() => _HostEditState();
}

class _HostEditState extends State<HostEditScreen> {
  late final h = widget.host;
  late final c = {
    for (final k in ['label', 'group', 'host', 'username', 'password', 'privateKey', 'passphrase', 'notes', 'domain', 'path']) k: TextEditingController(text: h.s(k)),
    'port': TextEditingController(text: '${h.i('port', 22)}'),
    'telnetPort': TextEditingController(text: '${h.i('telnetPort', 23)}'),
    'order': TextEditingController(text: '${h.d['order'] ?? ''}'),
  };
  late final tags = [...h.tags];
  late String authType = h.s('authType').isEmpty ? 'password' : h.s('authType');
  late String keySel = h.s('keyId').isNotEmpty ? h.s('keyId') : (h.s('privateKey').isNotEmpty ? '__inline' : '');
  late String startup = h.s('startup');
  late String identitySel = h.s('identityId');
  late String protocol = h.s('protocol').isEmpty ? 'ssh' : h.s('protocol');
  late String backspace = h.s('backspace');
  late String vault = h.id.isEmpty ? widget.store.vaultId : h.s('vault');
  late bool telnet = h.d['telnet'] == true;
  late bool rdpClipboard = h.d['rdpClipboard'] != false;
  bool more = false;
  String err = '';

  @override
  void initState() {
    super.initState();
    if (c['username']!.text.isEmpty && (h.s('protocol').isEmpty || h.s('protocol') == 'ssh')) c['username']!.text = 'root';
    more = c['order']!.text.isNotEmpty || c['notes']!.text.isNotEmpty || startup.isNotEmpty || c['domain']!.text.isNotEmpty;
  }

  /// A field with an icon in front, as in the host panel on the computer.
  Widget _f(String k, String hint, {IconData? icon, bool secret = false, int lines = 1, TextInputType? type, String? label}) => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Row(crossAxisAlignment: lines > 1 ? CrossAxisAlignment.start : CrossAxisAlignment.center, children: [
          if (icon != null) Padding(padding: EdgeInsets.only(right: 12, top: lines > 1 ? 14 : 0), child: Icon(icon, size: 20, color: mute)),
          Expanded(
            child: TextField(controller: c[k], obscureText: secret, maxLines: lines, keyboardType: type, autocorrect: false, enableSuggestions: !secret,
                style: lines > 1 && k != 'notes' ? const TextStyle(fontFamily: 'monospace', fontSize: 12) : null,
                decoration: InputDecoration(hintText: hint, labelText: label, isDense: true)),
          ),
        ]),
      );

  Widget _card(List<Widget> kids, {String? title}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Material(
          color: panel,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: const BorderSide(color: Color(0xFF2A3340))),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (title != null) Text(title.toUpperCase(), style: const TextStyle(color: mute, fontSize: 11.5, fontWeight: FontWeight.w600, letterSpacing: .5)),
              ...kids,
            ]),
          ),
        ),
      );

  Widget _dropdown<T>(T value, List<(T, String)> items, ValueChanged<T?> onChanged, {IconData? icon}) => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Row(children: [
          if (icon != null) Padding(padding: const EdgeInsets.only(right: 12), child: Icon(icon, size: 20, color: mute)),
          Expanded(
            child: DropdownButtonFormField<T>(
              initialValue: items.any((i) => i.$1 == value) ? value : items.first.$1,
              isExpanded: true,
              decoration: const InputDecoration(isDense: true),
              items: [for (final i in items) DropdownMenuItem(value: i.$1, child: Text(i.$2, overflow: TextOverflow.ellipsis))],
              onChanged: onChanged,
            ),
          ),
        ]),
      );

  Future<void> _pickTags() async {
    final r = await pickTags(context, {for (final x in widget.store.hosts) ...x.tags, ...h.tags}, tags);
    if (r != null && mounted) setState(() => tags..clear()..addAll(r));
  }

  void _save() {
    final idn = authType == 'identity' ? widget.store.byId('identities', identitySel) : null;
    if (authType == 'identity') {
      if (idn == null) return setState(() => err = tr('Kimlik seçin.'));
      c['username']!.text = idn.s('username');
    }
    final split = splitWebUrl(c['host']!.text);
    if (split != null) { protocol = split['protocol']; c['host']!.text = split['host']; c['port']!.text = '${split['port']}'; c['path']!.text = split['path']; }
    final shell = protocol == 'ssh';
    if (c['host']!.text.trim().isEmpty || (c['username']!.text.trim().isEmpty && shell)) return setState(() => err = tr('Host və istifadəçi adı vacibdir.'));
    final d = h.d;
    d['label'] = c['label']!.text.trim();
    d['group'] = c['group']!.text.trim();
    d['tags'] = [...tags];
    d['host'] = c['host']!.text.trim();
    d['port'] = int.tryParse(c['port']!.text) ?? ({'rdp': 3389, 'http': 80, 'https': 443}[protocol] ?? 22);
    d['path'] = protocol == 'http' || protocol == 'https' ? c['path']!.text.trim() : '';
    d['username'] = c['username']!.text.trim();
    d['authType'] = authType;
    d['protocol'] = protocol;
    d['domain'] = protocol == 'rdp' ? c['domain']!.text.trim() : '';
    d['rdpClipboard'] = rdpClipboard;
    d['password'] = authType == 'identity' ? '' : c['password']!.text;
    d['identityId'] = authType == 'identity' ? identitySel : '';
    d['keyId'] = authType == 'key' && keySel != '__inline' ? keySel : '';
    d['privateKey'] = authType == 'key' && keySel == '__inline' ? c['privateKey']!.text : '';
    d['passphrase'] = authType == 'key' && keySel == '__inline' ? c['passphrase']!.text : '';
    d['startup'] = startup;
    d['notes'] = c['notes']!.text;
    d['backspace'] = shell ? backspace : '';
    d['telnet'] = shell && telnet;
    d['telnetPort'] = int.tryParse(c['telnetPort']!.text) ?? 23;
    final typed = int.tryParse(c['order']!.text.trim());
    final g = d['group'] as String;
    final old = h.id.isEmpty ? null : widget.store.byId('hosts', h.id);
    final sameGroup = old != null && old.s('group').trim() == g;
    d['order'] = typed != null && typed > 0 ? typed : (sameGroup && hostOrderOf(old) != double.infinity ? old.d['order'] : nextOrder(widget.store, g, h.id));
    d['vault'] = vault;
    final st = widget.store;
    st.save('hosts', h).then((id) {
      if (typed != null && typed > 0 && (!sameGroup || hostOrderOf(old) != typed)) Future.delayed(const Duration(milliseconds: 300), () => placeHost(st, id, g, typed));
    });
    Navigator.pop(context);
  }

  void _menu() => showModalBottomSheet(
        context: context,
        builder: (m) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(leading: const Icon(Icons.copy), title: Text(tr('Kopyasını yarat')), onTap: () {
              Navigator.pop(m);
              final x = h.copy()..id = '';
              x.d['label'] = '${h.title} (kopya)';
              widget.store.save('hosts', x);
              Navigator.pop(context);
            }),
            ListTile(leading: const Icon(Icons.upload_outlined), title: Text(tr('Export et…')), onTap: () { Navigator.pop(m); exportDialog(context, widget.store, [widget.store.byId('hosts', h.id) ?? h], h.title); }),
            ListTile(leading: const Icon(Icons.delete_outline, color: Colors.redAccent), title: Text(tr('Sil'), style: const TextStyle(color: Colors.redAccent)), onTap: () async {
              Navigator.pop(m);
              if (await confirm(context, tr('Host silinsin?'), tr('Bütün cihazlardan silinəcək.')) && mounted) { widget.store.delete('hosts', h.id); Navigator.pop(context); }
            }),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final st = widget.store;
    final rdp = protocol == 'rdp';
    final web = protocol == 'http' || protocol == 'https';
    final shell = !rdp && !web;
    return Scaffold(
      appBar: AppBar(title: Text(h.id.isEmpty ? tr('Yeni host') : tr('Host məlumatları')), actions: [
        if (h.id.isNotEmpty) IconButton(icon: const Icon(Icons.more_horiz), onPressed: _menu),
        IconButton(icon: const Icon(Icons.check), tooltip: tr('Saxla'), onPressed: _save),
      ]),
      body: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 40), children: [
        // vault
        _card([
          _dropdown<String>(vault, [('', st.vaultName('')), for (final v in st.vaults) (v.id, v.s('name'))], (v) => setState(() => vault = v ?? ''), icon: Icons.shield_outlined),
        ]),
        // address
        _card(title: tr('Ünvan'), [
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Row(children: [
              h.id.isEmpty ? hostAvatar(Item('', {'protocol': protocol})) : hostAvatar(h),
              const SizedBox(width: 12),
              Expanded(child: TextField(controller: c['host'], keyboardType: TextInputType.url, autocorrect: false, style: const TextStyle(fontSize: 16), decoration: InputDecoration(hintText: tr('IP və ya host adı'), isDense: true))),
            ]),
          ),
          const SizedBox(height: 10),
          SegmentedButton<String>(
            showSelectedIcon: false,
            style: const ButtonStyle(visualDensity: VisualDensity.compact, padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 4))),
            segments: const [ButtonSegment(value: 'ssh', label: Text('SSH')), ButtonSegment(value: 'rdp', label: Text('RDP')), ButtonSegment(value: 'http', label: Text('HTTP')), ButtonSegment(value: 'https', label: Text('HTTPS'))],
            selected: {protocol},
            onSelectionChanged: (v) => setState(() {
              const defs = {'ssh': 22, 'rdp': 3389, 'http': 80, 'https': 443};
              if (c['port']!.text.isEmpty || int.tryParse(c['port']!.text) == defs[protocol]) c['port']!.text = '${defs[v.first]}';
              protocol = v.first;
              if (protocol != 'ssh' && authType == 'key') authType = 'password';
              if (protocol != 'ssh' && c['username']!.text == 'root') c['username']!.text = '';
            }),
          ),
          if (web) _f('path', tr('Yol (məs. /login), boş = /'), icon: Icons.language),
        ]),
        // general
        _card(title: tr('Ümumi'), [
          _f('label', tr('Ad (məs. Prod server)'), icon: Icons.edit_outlined),
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Row(children: [
              const Padding(padding: EdgeInsets.only(right: 12), child: Icon(Icons.folder_outlined, size: 20, color: mute)),
              Expanded(
                child: Autocomplete<String>(
                  initialValue: TextEditingValue(text: c['group']!.text),
                  optionsBuilder: (v) => st.groupNames().where((g) => g.toLowerCase().contains(v.text.toLowerCase())),
                  onSelected: (v) => c['group']!.text = v,
                  fieldViewBuilder: (ctx, ctl, focus, onSub) {
                    ctl.addListener(() => c['group']!.text = ctl.text);
                    return TextField(controller: ctl, focusNode: focus, decoration: InputDecoration(hintText: tr('Qrup'), isDense: true));
                  },
                ),
              ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
              const Padding(padding: EdgeInsets.only(right: 12), child: Icon(Icons.sell_outlined, size: 20, color: mute)),
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: _pickTags,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: Row(children: [
                      Expanded(
                        child: Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                          for (final t in tags) InputChip(label: Text(t), visualDensity: VisualDensity.compact, onPressed: _pickTags, onDeleted: () => setState(() => tags.remove(t))),
                          if (tags.isEmpty) Text(tr('Teq əlavə et…'), style: const TextStyle(color: mute, fontSize: 16)),
                        ]),
                      ),
                      const Icon(Icons.arrow_drop_down, color: mute),
                    ]),
                  ),
                ),
              ),
            ]),
          ),
          if (shell) _dropdown<String>(backspace, [('', tr('Backspace: standart (DEL)')), ('ctrlh', tr('Backspace: Ctrl+H (^H)'))], (v) => setState(() => backspace = v ?? ''), icon: Icons.backspace_outlined),
        ]),
        // port + credentials + more
        _card([
          Row(children: [
            Text(protocol.toUpperCase(), style: const TextStyle(fontWeight: FontWeight.bold)),
            Text(tr(' port: '), style: const TextStyle(color: mute)),
            SizedBox(width: 90, child: TextField(controller: c['port'], keyboardType: TextInputType.number, textAlign: TextAlign.center, decoration: const InputDecoration(isDense: true))),
          ]),
          const Divider(height: 28),
          Text(tr('Giriş məlumatları').toUpperCase(), style: const TextStyle(color: mute, fontSize: 11.5, fontWeight: FontWeight.w600, letterSpacing: .5)),
          const SizedBox(height: 10),
          SegmentedButton<String>(
            segments: [ButtonSegment(value: 'password', label: Text(tr('Parol'))), if (shell) ButtonSegment(value: 'key', label: Text(tr('SSH açar'))), ButtonSegment(value: 'identity', label: Text(tr('Kimlik')))],
            selected: {authType},
            onSelectionChanged: (s) => setState(() => authType = s.first),
          ),
          if (web) Padding(padding: const EdgeInsets.only(top: 8), child: Text(tr('Vacib deyil. Yazsanız, cihazın giriş səhifəsi və ya HTTP login pəncərəsi avtomatik doldurulur.'), style: const TextStyle(color: mute, fontSize: 12))),
          if (authType != 'identity') _f('username', tr('İstifadəçi adı'), icon: Icons.person_outline),
          if (authType == 'password') _f('password', tr('Parol'), icon: Icons.key_outlined, secret: true),
          if (authType == 'identity') ...[
            _dropdown<String>(identitySel, [('', tr('— Keychain-dən kimlik seçin —')), for (final i in st.identities) (i.id, '${i.title} (${i.s('username')})')], (v) => setState(() => identitySel = v ?? ''), icon: Icons.badge_outlined),
            Align(alignment: Alignment.centerLeft, child: TextButton.icon(icon: const Icon(Icons.person_add_alt), label: Text(tr('Yeni kimlik yarat')), onPressed: () async {
              final id = await editIdentity(context, st, Item('', {}));
              if (id != null) setState(() => identitySel = id);
            })),
          ],
          if (authType == 'key') ...[
            _dropdown<String>(keySel, [('', tr('— Keychain-dən açar seçin —')), for (final k in st.keys) (k.id, k.title), ('__inline', tr('Açarı burada yapışdır…'))], (v) => setState(() => keySel = v ?? ''), icon: Icons.vpn_key_outlined),
            if (keySel == '__inline') ...[
              _f('privateKey', '-----BEGIN OPENSSH PRIVATE KEY-----', lines: 6, label: tr('Şəxsi açar (OpenSSH / PEM)')),
              Align(alignment: Alignment.centerLeft, child: TextButton.icon(icon: const Icon(Icons.content_paste), label: Text(tr('Buferdən yapışdır')), onPressed: () async {
                final d = await Clipboard.getData('text/plain');
                if (d?.text != null) setState(() => c['privateKey']!.text = d!.text!);
              })),
              _f('passphrase', tr('Açarın parolu (varsa)'), secret: true),
            ],
            _f('password', tr('Parol (açar alınmasa, ehtiyat üçün)'), icon: Icons.key_outlined, secret: true),
          ],
          const Divider(height: 28),
          InkWell(
            onTap: () => setState(() => more = !more),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Text(more ? tr('Daha az göstər') : tr('Daha çox göstər'), style: const TextStyle(color: acc)),
                Icon(more ? Icons.expand_less : Icons.expand_more, color: acc, size: 20),
              ]),
            ),
          ),
          if (more) ...[
            if (rdp) ...[
              _f('domain', tr('məs. CORP'), icon: Icons.domain, label: tr('Domen (varsa)')),
              SwitchListTile(contentPadding: EdgeInsets.zero, value: rdpClipboard, onChanged: (v) => setState(() => rdpClipboard = v), title: Text(tr('Mübadilə buferini paylaş'))),
            ] else if (shell)
              _dropdown<String>(startup, [('', tr('Qoşulanda snippet işə düşməsin')), for (final s in st.snippets) (s.id, tr('Qoşulanda: ${s.title}'))], (v) => startup = v ?? '', icon: Icons.code),
            _f('order', tr('Boş = qrupun sonu'), icon: Icons.format_list_numbered, type: TextInputType.number, label: tr('Sıra nömrəsi')),
            SwitchListTile(contentPadding: const EdgeInsets.only(left: 32), dense: true, value: manualOrderOn, onChanged: (v) => setState(() => setManualOrder(v)), title: Text(tr('Öz sıramı işlət'))),
            Padding(
              padding: const EdgeInsets.only(left: 32, top: 4),
              child: Text(tr('Öz sıram açıq olanda hostlar qrupun içində bu nömrəyə görə düzülür (1, 2, 3…). Tutub sürüşdürəndə də dəyişir.'), style: const TextStyle(color: mute, fontSize: 12)),
            ),
            _f('notes', tr('Qeydlər'), icon: Icons.notes, lines: 3),
          ],
        ]),
        // telnet
        if (shell)
          telnet
              ? _card([
                  Row(children: [
                    const Text('Telnet', style: TextStyle(fontWeight: FontWeight.bold)),
                    Text(tr(' port: '), style: const TextStyle(color: mute)),
                    SizedBox(width: 90, child: TextField(controller: c['telnetPort'], keyboardType: TextInputType.number, textAlign: TextAlign.center, decoration: const InputDecoration(isDense: true))),
                    const Spacer(),
                    IconButton(icon: const Icon(Icons.delete_outline), tooltip: tr('Telneti sil'), onPressed: () => setState(() => telnet = false)),
                  ]),
                  Padding(padding: const EdgeInsets.only(top: 6), child: Text(tr('Host menyusunda "Telnet ilə qoşul" görünəcək. Eyni istifadəçi adı və parol işlədilir.'), style: const TextStyle(color: mute, fontSize: 12))),
                ])
              : OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50), foregroundColor: acc, side: const BorderSide(color: Color(0xFF2A3340)), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                  onPressed: () => setState(() => telnet = true),
                  icon: const Icon(Icons.add),
                  label: Text(tr('Telnet əlavə et')),
                ),
        if (err.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Text(err, style: const TextStyle(color: Colors.redAccent))),
        const SizedBox(height: 16),
        FilledButton(onPressed: _save, child: Text(tr('Saxla'))),
      ]),
    );
  }
}

// ---------------- Keychain ----------------
class KeysPage extends StatelessWidget {
  final VaultStore store;
  const KeysPage({super.key, required this.store});
  @override
  Widget build(BuildContext context) => Scaffold(
        floatingActionButton: FloatingActionButton(
          backgroundColor: acc,
          foregroundColor: Colors.black,
          child: const Icon(Icons.add),
          onPressed: () => showModalBottomSheet(
            context: context,
            builder: (c) => SafeArea(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                ListTile(leading: const Icon(Icons.auto_awesome), title: Text(tr('Yeni açar yarat (Ed25519)')), onTap: () async {
                  Navigator.pop(c);
                  final label = await promptText(context, tr('Yeni Ed25519 açar'), 'telefon-ed25519', hint: tr('Açarın adı'));
                  if (label == null || label.isEmpty) return;
                  final (priv, pub) = await generateEd25519(label);
                  final it = Item('', {'label': label, 'type': 'Ed25519', 'privateKey': priv, 'publicKey': pub, 'passphrase': ''});
                  it.id = await store.save('keys', it);
                  await Clipboard.setData(ClipboardData(text: pub));
                  if (context.mounted) { toast(context, tr('Açar yaradıldı, açıq açar kopyalandı')); editKey(context, store, it); }
                }),
                ListTile(leading: const Icon(Icons.file_open_outlined), title: Text(tr('Fayldan idxal et')), onTap: () async {
                  Navigator.pop(c);
                  final f = await FilePicker.pickFiles();
                  if (f.isEmpty) return;
                  final text = String.fromCharCodes(await f.first.xFile.readAsBytes());
                  if (context.mounted) editKey(context, store, Item('', {'label': f.first.name, 'privateKey': text}));
                }),
                ListTile(leading: const Icon(Icons.content_paste), title: Text(tr('Mətn kimi yapışdır')), onTap: () { Navigator.pop(c); editKey(context, store, Item('', {})); }),
                const Divider(height: 1),
                ListTile(leading: const Icon(Icons.badge_outlined), title: const Text('Yeni kimlik (login + parol)'), onTap: () { Navigator.pop(c); editIdentity(context, store, Item('', {})); }),
              ]),
            ),
          ),
        ),
        body: store.keys.isEmpty && store.identities.isEmpty
            ? emptyText(tr('Keychain boşdur.\nYeni kimlik (login + parol) və ya SSH açarı yaradın. Hamısı şifrəli şəkildə bütün cihazlarda sinxron olur.'))
            : ListView(padding: const EdgeInsets.only(bottom: 90), children: [
                if (store.identities.isNotEmpty) ...[
                  sectionHeader(tr('Kimliklər'), store.identities.length),
                  for (final i in store.identities)
                    ListTile(
                      leading: avatar(Icons.badge_outlined, const Color(0xFF7C5CFF)),
                      title: Text(i.title),
                      subtitle: Text('${i.s('username')} · ${[if (i.s('password').isNotEmpty) 'parol', if (i.s('keyId').isNotEmpty) 'açar'].join(' + ')} · ${store.hosts.where((h) => h.s('identityId') == i.id && h.s('authType') == 'identity').length} hostda', style: const TextStyle(color: mute, fontSize: 12)),
                      onTap: () => editIdentity(context, store, i.copy()),
                    ),
                ],
                if (store.keys.isNotEmpty) sectionHeader(tr('Açarlar'), store.keys.length),
                for (final k in store.keys)
                  ListTile(
                    leading: avatar(Icons.key_outlined, _cKey),
                    title: Text(k.title),
                    subtitle: Text('${k.s('type').isEmpty ? 'açar' : k.s('type')}${k.s('certificate').isNotEmpty ? ' + sertifikat' : ''} · ${store.hosts.where((h) => h.s('keyId') == k.id).length} hostda', style: const TextStyle(color: mute, fontSize: 12)),
                    trailing: IconButton(icon: const Icon(Icons.copy), tooltip: tr('Açıq açarı kopyala'), onPressed: () { Clipboard.setData(ClipboardData(text: k.s('publicKey'))); toast(context, tr('Açıq açar kopyalandı')); }),
                    onTap: () => editKey(context, store, k.copy()),
                  ),
              ]),
      );
}

/// Opens the identity editor; returns the saved identity's id.
Future<String?> editIdentity(BuildContext context, VaultStore st, Item i) => Navigator.push<String>(context, MaterialPageRoute(builder: (_) => IdentityEditScreen(store: st, i: i)));

class IdentityEditScreen extends StatefulWidget {
  final VaultStore store;
  final Item i;
  const IdentityEditScreen({super.key, required this.store, required this.i});
  @override
  State<IdentityEditScreen> createState() => _IdentityEditState();
}

class _IdentityEditState extends State<IdentityEditScreen> {
  late final i = widget.i;
  late final label = TextEditingController(text: i.s('label')), user = TextEditingController(text: i.s('username')), pass = TextEditingController(text: i.s('password'));
  late String keyId = i.s('keyId');
  String err = '';

  Future<void> _save() async {
    final st = widget.store;
    if (user.text.trim().isEmpty) return setState(() => err = tr('İstifadəçi adı vacibdir.'));
    if (pass.text.isEmpty && keyId.isEmpty) return setState(() => err = tr('Parol və ya açar daxil edin.'));
    i.d..['label'] = label.text.trim().isEmpty ? user.text.trim() : label.text.trim()..['username'] = user.text.trim()..['password'] = pass.text..['keyId'] = keyId;
    final id = await st.save('identities', i);
    for (final h in st.all['hosts']!) {
      if (h.s('authType') == 'identity' && h.s('identityId') == id && h.s('username') != user.text.trim()) st.save('hosts', Item(h.id, {'username': user.text.trim()}));
    }
    if (mounted) Navigator.pop(context, id);
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.store;
    return Scaffold(
      appBar: AppBar(title: Text(i.id.isEmpty ? tr('Yeni kimlik') : tr('Kimlik')), actions: [
        if (i.id.isNotEmpty)
          IconButton(icon: const Icon(Icons.delete_outline, color: Colors.redAccent), onPressed: () async {
            final used = st.all['hosts']!.where((h) => h.s('authType') == 'identity' && h.s('identityId') == i.id).toList();
            if (await confirm(context, tr('Kimlik silinsin?'), used.isNotEmpty ? tr('${used.length} host bu kimlikdən istifadə edir. Onlarda login qalacaq, parol qoşularkən soruşulacaq.') : tr('Bütün cihazlardan silinəcək.')) && context.mounted) {
              for (final h in used) { st.save('hosts', Item(h.id, {'authType': 'password', 'identityId': '', 'password': ''})); }
              st.delete('identities', i.id);
              Navigator.pop(context);
            }
          }),
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text(tr('Login və parolu bir dəfə saxlayın, sonra istənilən hostda "Kimlik" kimi seçin.'), style: TextStyle(color: mute, fontSize: 12)),
        const SizedBox(height: 12),
        TextField(controller: label, decoration: InputDecoration(labelText: tr('Ad'), hintText: tr('məs. Switch admin'))),
        const SizedBox(height: 12),
        TextField(controller: user, autocorrect: false, decoration: InputDecoration(labelText: tr('İstifadəçi adı (login)'))),
        const SizedBox(height: 12),
        TextField(controller: pass, obscureText: true, autocorrect: false, enableSuggestions: false, decoration: InputDecoration(labelText: tr('Parol'))),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: st.byId('keys', keyId) != null ? keyId : '',
          isExpanded: true,
          decoration: InputDecoration(labelText: tr('SSH açar (istəyə görə)')),
          items: [DropdownMenuItem(value: '', child: Text(tr('— açarsız —'))), for (final k in st.keys) DropdownMenuItem(value: k.id, child: Text(k.title))],
          onChanged: (v) => keyId = v ?? '',
        ),
        const SizedBox(height: 8),
        Text(err, style: const TextStyle(color: Colors.redAccent)),
        const SizedBox(height: 8),
        FilledButton(onPressed: _save, child: Text(tr('Saxla'))),
      ]),
    );
  }
}

void editKey(BuildContext context, VaultStore st, Item k) => Navigator.push(context, MaterialPageRoute(builder: (_) => KeyEditScreen(store: st, k: k)));

class KeyEditScreen extends StatefulWidget {
  final VaultStore store;
  final Item k;
  const KeyEditScreen({super.key, required this.store, required this.k});
  @override
  State<KeyEditScreen> createState() => _KeyEditState();
}

class _KeyEditState extends State<KeyEditScreen> {
  late final k = widget.k;
  late final label = TextEditingController(text: k.s('label')), priv = TextEditingController(text: k.s('privateKey')), pass = TextEditingController(text: k.s('passphrase'));
  late String pub = k.s('publicKey');
  late final cert = TextEditingController(text: k.s('certificate'));
  String err = '';

  bool _derive() {
    try { pub = publicKeyOf(priv.text, pass.text, label.text.trim()); err = ''; setState(() {}); return true; } catch (e) { setState(() => err = tr('Açar oxunmadı: $e')); return false; }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(k.id.isEmpty ? tr('Açarı idxal et') : tr('Açar')), actions: [
          if (k.id.isNotEmpty)
            IconButton(icon: const Icon(Icons.delete_outline, color: Colors.redAccent), onPressed: () async {
              final used = widget.store.hosts.where((h) => h.s('keyId') == k.id).length;
              if (await confirm(context, tr('Açar silinsin?'), used > 0 ? tr('$used host bu açardan istifadə edir, onlar açarsız qalacaq.') : tr('Bütün cihazlardan silinəcək.')) && context.mounted) {
                widget.store.delete('keys', k.id);
                Navigator.pop(context);
              }
            }),
        ]),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          TextField(controller: label, decoration: InputDecoration(labelText: tr('Ad'))),
          const SizedBox(height: 12),
          TextField(controller: priv, maxLines: 6, autocorrect: false, style: const TextStyle(fontFamily: 'monospace', fontSize: 12), decoration: InputDecoration(labelText: tr('Şəxsi açar'), hintText: '-----BEGIN OPENSSH PRIVATE KEY-----')),
          Align(alignment: Alignment.centerLeft, child: TextButton.icon(icon: const Icon(Icons.content_paste), label: Text(tr('Buferdən yapışdır')), onPressed: () async {
            final d = await Clipboard.getData('text/plain');
            if (d?.text != null) setState(() => priv.text = d!.text!);
          })),
          TextField(controller: pass, obscureText: true, decoration: InputDecoration(labelText: tr('Açarın parolu (varsa)'))),
          const SizedBox(height: 16),
          Text(tr('Açıq açar (serverin ~/.ssh/authorized_keys faylına əlavə edin)'), style: TextStyle(color: mute, fontSize: 12)),
          const SizedBox(height: 6),
          Container(padding: const EdgeInsets.all(10), decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(8)), child: SelectableText(pub.isEmpty ? '—' : pub, style: const TextStyle(fontFamily: 'monospace', fontSize: 12))),
          Align(alignment: Alignment.centerLeft, child: TextButton.icon(icon: const Icon(Icons.copy), label: Text(tr('Açıq açarı kopyala')), onPressed: () {
            if (pub.isEmpty && !_derive()) return;
            Clipboard.setData(ClipboardData(text: pub));
            toast(context, tr('Kopyalandı'));
          })),
          const SizedBox(height: 12),
          TextField(controller: cert, maxLines: 3, autocorrect: false, style: const TextStyle(fontFamily: 'monospace', fontSize: 12), decoration: InputDecoration(labelText: tr('Sertifikat (istəyə bağlı)'), hintText: 'ssh-ed25519-cert-v01@openssh.com AAAA…')),
          Text(err, style: const TextStyle(color: Colors.redAccent)),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: () {
              if (label.text.trim().isEmpty) return setState(() => err = tr('Ad vacibdir.'));
              if (cert.text.trim().isNotEmpty && !RegExp(r'-cert-v01@openssh\.com\s+\S+').hasMatch(cert.text)) return setState(() => err = tr('Sertifikat formatı tanınmadı.'));
              k.d['certificate'] = cert.text.trim();
              if (!_derive()) return;
              k.d..['label'] = label.text.trim()..['privateKey'] = priv.text..['passphrase'] = pass.text..['publicKey'] = pub;
              if (k.s('type').isEmpty) k.d['type'] = pub.split(' ').first.replaceFirst('ssh-', '');
              widget.store.save('keys', k);
              Navigator.pop(context);
            },
            child: Text(tr('Saxla')),
          ),
        ]),
      );
}

// ---------------- Port forwarding ----------------
final _fwdTypes = {'local': tr('Lokal'), 'remote': tr('Uzaq'), 'dynamic': tr('Dinamik (SOCKS)')};

class ForwardsPage extends StatelessWidget {
  final VaultStore store;
  const ForwardsPage({super.key, required this.store});
  @override
  Widget build(BuildContext context) => Scaffold(
        floatingActionButton: FloatingActionButton(backgroundColor: acc, foregroundColor: Colors.black, child: const Icon(Icons.add), onPressed: () => showModalBottomSheet(
              context: context,
              builder: (c) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
                for (final e in _fwdTypes.entries)
                  ListTile(leading: const Icon(Icons.swap_horiz), title: Text(tr('${e.value} yönləndirmə')), onTap: () { Navigator.pop(c); editForward(context, store, Item('', {'type': e.key, 'bindHost': '127.0.0.1', 'destHost': '127.0.0.1'})); }),
              ])),
            )),
        body: store.forwards.isEmpty
            ? emptyText(tr('Port yönləndirmə qaydası yoxdur.\nMəsələn, serverdəki verilənlər bazasını telefonunuzdakı porta bağlamaq üçün qayda yaradın.'))
            : ListView(padding: const EdgeInsets.only(bottom: 90), children: [
                Padding(padding: EdgeInsets.fromLTRB(16, 14, 16, 0), child: Text(tr('Yönləndirmə proqram açıq olduqca işləyir.'), style: TextStyle(color: mute, fontSize: 12))),
                for (final r in store.forwards) _tile(context, r),
              ]),
      );

  Widget _tile(BuildContext context, Item r) {
    final host = store.byId('hosts', r.s('hostId'));
    final on = Forwards.instance.isOn(r.id);
    final desc = r.s('type') == 'dynamic' ? '127.0.0.1:${r.i('bindPort')} → SOCKS' : r.s('type') == 'remote' ? 'uzaq :${r.i('bindPort')} → ${r.s('destHost')}:${r.i('destPort')}' : 'localhost:${r.i('bindPort')} → ${r.s('destHost')}:${r.i('destPort')}';
    return ListTile(
      leading: avatar(Icons.swap_horiz, _cFwd),
      title: Text(r.s('label').isEmpty ? desc : r.s('label')),
      subtitle: Text('${_fwdTypes[r.s('type')] ?? ''} · $desc · ${host?.title ?? 'host yoxdur'}', style: const TextStyle(color: mute, fontSize: 12)),
      trailing: Switch(
        value: on,
        onChanged: (v) async {
          if (!v) return Forwards.instance.stop(r.id);
          if (host == null) return toast(context, tr('Host tapılmadı'));
          final e = await Forwards.instance.start(r, store.resolve(host));
          if (e != null && context.mounted) toast(context, tr('Başlamadı: $e'));
        },
      ),
      onTap: () => editForward(context, store, r.copy()),
    );
  }
}

void editForward(BuildContext context, VaultStore st, Item r) => Navigator.push(context, MaterialPageRoute(builder: (_) => ForwardEditScreen(store: st, r: r)));

class ForwardEditScreen extends StatefulWidget {
  final VaultStore store;
  final Item r;
  const ForwardEditScreen({super.key, required this.store, required this.r});
  @override
  State<ForwardEditScreen> createState() => _ForwardEditState();
}

class _ForwardEditState extends State<ForwardEditScreen> {
  late final r = widget.r;
  late String type = r.s('type').isEmpty ? 'local' : r.s('type');
  late String hostId = r.s('hostId').isNotEmpty ? r.s('hostId') : (widget.store.hosts.isNotEmpty ? widget.store.hosts.first.id : '');
  late final c = {for (final k in ['label', 'bindHost', 'bindPort', 'destHost', 'destPort']) k: TextEditingController(text: r.d[k] == null || r.d[k] == 0 ? '' : r.s(k))};
  String err = '';

  Widget _f(String k, String label, {bool num = false, String? hint}) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(controller: c[k], keyboardType: num ? TextInputType.number : null, autocorrect: false, decoration: InputDecoration(labelText: label, hintText: hint)));

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(r.id.isEmpty ? tr('Yeni qayda') : tr('Qaydanı redaktə et')), actions: [
          if (r.id.isNotEmpty)
            IconButton(icon: const Icon(Icons.delete_outline, color: Colors.redAccent), onPressed: () async {
              if (await confirm(context, tr('Qayda silinsin?'), '') && context.mounted) { Forwards.instance.stop(r.id); widget.store.delete('forwards', r.id); Navigator.pop(context); }
            }),
        ]),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          SegmentedButton<String>(
            segments: [for (final e in _fwdTypes.entries) ButtonSegment(value: e.key, label: Text(e.key == 'dynamic' ? 'SOCKS' : e.value))],
            selected: {type},
            onSelectionChanged: (s) => setState(() => type = s.first),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Text(
                type == 'local' ? tr('Telefondakı port SSH üzərindən serverin tərəfindəki ünvana yönlənir.') : type == 'remote' ? tr('Serverdəki port telefonunuzdakı (və ya şəbəkədəki) ünvana yönlənir.') : tr('Telefonda SOCKS5 proksi açılır, trafik server üzərindən gedir.'),
                style: const TextStyle(color: mute, fontSize: 12)),
          ),
          _f('label', tr('Ad'), hint: tr('məs. Prod DB')),
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: DropdownButtonFormField<String>(
              initialValue: widget.store.byId('hosts', hostId) != null ? hostId : null,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'SSH host'),
              items: [for (final h in widget.store.hosts) DropdownMenuItem(value: h.id, child: Text(h.title))],
              onChanged: (v) => hostId = v ?? '',
            ),
          ),
          Row(children: [Expanded(flex: 3, child: _f('bindHost', type == 'remote' ? tr('Serverdə ünvan') : tr('Lokal ünvan'))), const SizedBox(width: 10), Expanded(flex: 2, child: _f('bindPort', tr('Port'), num: true, hint: '8080'))]),
          if (type != 'dynamic') Row(children: [Expanded(flex: 3, child: _f('destHost', tr('Hədəf ünvan'))), const SizedBox(width: 10), Expanded(flex: 2, child: _f('destPort', tr('Hədəf port'), num: true, hint: '5432'))]),
          Text(err, style: const TextStyle(color: Colors.redAccent)),
          FilledButton(
            onPressed: () {
              final bp = int.tryParse(c['bindPort']!.text), dp = int.tryParse(c['destPort']!.text);
              if (hostId.isEmpty || bp == null || (type != 'dynamic' && (c['destHost']!.text.trim().isEmpty || dp == null))) return setState(() => err = tr('Host, port və hədəfi doldurun.'));
              r.d..['label'] = c['label']!.text.trim()..['type'] = type..['hostId'] = hostId..['bindHost'] = c['bindHost']!.text.trim().isEmpty ? '127.0.0.1' : c['bindHost']!.text.trim()..['bindPort'] = bp..['destHost'] = c['destHost']!.text.trim()..['destPort'] = dp ?? 0;
              widget.store.save('forwards', r);
              Navigator.pop(context);
            },
            child: Text(tr('Saxla')),
          ),
        ]),
      );
}

// ---------------- Snippets ----------------
class SnippetsPage extends StatefulWidget {
  final VaultStore store;
  const SnippetsPage({super.key, required this.store});
  @override
  State<SnippetsPage> createState() => _SnippetsState();
}

class _SnippetsState extends State<SnippetsPage> {
  String? pkg;
  VaultStore get store => widget.store;

  static void run(BuildContext context, String command) {
    final open = Sessions.instance.list.where((x) => x.connected).toList();
    if (open.isEmpty) return toast(context, tr('Açıq terminal yoxdur'));
    void go(Session x) { x.runSnippet(Item('', {'command': command})); openTerminal(context, x); }
    if (open.length == 1) return go(open.first);
    showModalBottomSheet(context: context, builder: (c) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(title: Text(tr('Hansı terminalda?'))),
          for (final x in open) ListTile(leading: const Icon(Icons.terminal), title: Text(x.host.title), onTap: () { Navigator.pop(c); go(x); }),
        ])));
  }

  Widget _tile(Item s) => ListTile(
        leading: avatar(Icons.code, _cSnip),
        title: Text(s.title),
        subtitle: Text(s.s('command').split('\n').first, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontFamily: 'monospace', color: mute, fontSize: 12)),
        trailing: IconButton(icon: const Icon(Icons.play_arrow, color: acc), tooltip: tr('Terminalda işə sal'), onPressed: () => run(context, s.s('command'))),
        onTap: () => editSnippet(context, store, s.copy()),
      );

  @override
  Widget build(BuildContext context) {
    final pkgs = store.snippetPackages();
    final list = store.snippets.where((x) => x.s('package') == (pkg ?? '')).toList();
    return Scaffold(
      floatingActionButton: FloatingActionButton(backgroundColor: acc, foregroundColor: Colors.black, child: const Icon(Icons.add), onPressed: () => showModalBottomSheet(
            context: context,
            builder: (c) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
              ListTile(leading: const Icon(Icons.code), title: Text(tr('Yeni snippet')), onTap: () { Navigator.pop(c); editSnippet(context, store, Item('', {'package': pkg ?? ''})); }),
              ListTile(leading: const Icon(Icons.inventory_2_outlined), title: Text(tr('Yeni snippet paketi')), onTap: () async {
                Navigator.pop(c);
                final n = await promptText(context, tr('Yeni snippet paketi'), '', hint: tr('məs. Docker'));
                if (n != null && n.isNotEmpty && !store.snippetPackages().contains(n)) store.save('groups', Item('', {'name': n, 'kind': 'snippet'}));
              }),
            ])),
          )),
      body: ListView(padding: const EdgeInsets.only(bottom: 90), children: [
        ListTile(leading: const Icon(Icons.history, color: acc), title: Text(tr('Shell tarixçəsi')), subtitle: Text(tr('${store.history.length} əmr'), style: const TextStyle(color: mute, fontSize: 12)), trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => HistoryScreen(store: store)))),
        if (pkg != null)
          Padding(padding: const EdgeInsets.fromLTRB(4, 4, 8, 0), child: Row(children: [
            TextButton.icon(onPressed: () => setState(() => pkg = null), icon: const Icon(Icons.arrow_back, size: 18), label: Text(tr('Snippetlər'))),
            const Text('›', style: TextStyle(color: mute)), const SizedBox(width: 8), Expanded(child: Text(pkg!, style: const TextStyle(fontWeight: FontWeight.w600))),
          ])),
        if (pkg == null && pkgs.isNotEmpty) ...[
          sectionHeader(tr('Paketlər'), pkgs.length),
          for (final p in pkgs)
            ListTile(leading: avatar(Icons.inventory_2_outlined, _cSnip), title: Text(p), subtitle: Text(tr('${store.snippets.where((x) => x.s('package') == p).length} snippet'), style: const TextStyle(color: mute, fontSize: 12)),
                onTap: () => setState(() => pkg = p)),
        ],
        if (list.isNotEmpty) sectionHeader(tr('Snippetlər'), list.length),
        if (store.snippets.isEmpty) emptyText(tr('Snippet yoxdur.\nTez-tez istifadə etdiyiniz əmrləri saxlayın və bir toxunuşla terminalda işə salın.')),
        for (final s in list) _tile(s),
      ]),
    );
  }
}

class HistoryScreen extends StatefulWidget {
  final VaultStore store;
  const HistoryScreen({super.key, required this.store});
  @override
  State<HistoryScreen> createState() => _HistoryState();
}

class _HistoryState extends State<HistoryScreen> {
  String q = '';
  @override
  void initState() { super.initState(); widget.store.addListener(_r); }
  void _r() { if (mounted) setState(() {}); }
  @override
  void dispose() { widget.store.removeListener(_r); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    final st = widget.store;
    final list = st.history.where((x) => q.isEmpty || x.s('command').toLowerCase().contains(q) || x.s('hostTitle').toLowerCase().contains(q)).take(500).toList();
    return Scaffold(
      appBar: AppBar(title: Text(tr('Shell tarixçəsi')), actions: [
        if (st.history.isNotEmpty) IconButton(icon: const Icon(Icons.delete_sweep_outlined), onPressed: () async {
          if (await confirm(context, tr('Tarixçə təmizlənsin?'), tr('${st.history.length} əmr bütün cihazlardan silinəcək.'), ok: tr('Təmizlə'))) { for (final x in st.history) { st.delete('history', x.id); } }
        }),
      ]),
      body: ListView(children: [
        Padding(padding: const EdgeInsets.all(12), child: TextField(decoration: InputDecoration(prefixIcon: Icon(Icons.search), hintText: tr('Axtar…')), onChanged: (v) => setState(() => q = v.toLowerCase()))),
        if (list.isEmpty) emptyText(st.history.isEmpty ? tr('Tarixçə boşdur. Terminalda yazdığınız əmrlər burada görünəcək (ekranda görünməyən yazılar, məsələn parollar, saxlanmır).') : tr('Heç nə tapılmadı.')),
        for (final x in list)
          ListTile(
            title: Text(x.s('command'), style: const TextStyle(fontFamily: 'monospace', fontSize: 13), maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: Text('${x.s('hostTitle')} · ${fmtTime(x.i('time'))}', style: const TextStyle(color: mute, fontSize: 12)),
            trailing: IconButton(icon: const Icon(Icons.play_arrow, color: acc), onPressed: () => _SnippetsState.run(context, x.s('command'))),
            onLongPress: () => showModalBottomSheet(context: context, builder: (c) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
                  ListTile(leading: const Icon(Icons.copy), title: Text(tr('Kopyala')), onTap: () { Navigator.pop(c); Clipboard.setData(ClipboardData(text: x.s('command'))); }),
                  ListTile(leading: const Icon(Icons.code), title: Text(tr('Snippet kimi saxla')), onTap: () { Navigator.pop(c); editSnippet(context, st, Item('', {'label': x.s('command').length > 40 ? x.s('command').substring(0, 40) : x.s('command'), 'command': x.s('command')})); }),
                  ListTile(leading: const Icon(Icons.delete_outline, color: Colors.redAccent), title: Text(tr('Sil')), onTap: () { Navigator.pop(c); st.delete('history', x.id); }),
                ]))),
          ),
      ]),
    );
  }
}

void editSnippet(BuildContext context, VaultStore st, Item s) {
  final label = TextEditingController(text: s.s('label')), cmd = TextEditingController(text: s.s('command')), pkg = TextEditingController(text: s.s('package'));
  Navigator.push(
    context,
    MaterialPageRoute(
      builder: (c) => Scaffold(
        appBar: AppBar(title: Text(s.id.isEmpty ? tr('Yeni snippet') : tr('Snippet')), actions: [
          if (s.id.isNotEmpty)
            IconButton(icon: const Icon(Icons.delete_outline, color: Colors.redAccent), onPressed: () async {
              if (await confirm(c, tr('Snippet silinsin?'), '"${s.title}"') && c.mounted) { st.delete('snippets', s.id); Navigator.pop(c); }
            }),
        ]),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          TextField(controller: label, decoration: InputDecoration(labelText: tr('Ad'), hintText: tr('məs. Disk yeri'))),
          const SizedBox(height: 12),
          TextField(controller: cmd, maxLines: 8, autocorrect: false, style: const TextStyle(fontFamily: 'monospace', fontSize: 13), decoration: InputDecoration(labelText: tr('Əmr(lər)'), hintText: 'df -h')),
          const SizedBox(height: 12),
          TextField(controller: pkg, decoration: InputDecoration(labelText: tr('Paket'), hintText: st.snippetPackages().isEmpty ? tr('Paketsiz') : st.snippetPackages().join(', '))),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () {
              if (label.text.trim().isEmpty || cmd.text.trim().isEmpty) return toast(c, tr('Ad və əmr vacibdir.'));
              s.d..['label'] = label.text.trim()..['command'] = cmd.text..['package'] = pkg.text.trim();
              if (pkg.text.trim().isNotEmpty && !st.snippetPackages().contains(pkg.text.trim())) st.save('groups', Item('', {'name': pkg.text.trim(), 'kind': 'snippet'}));
              st.save('snippets', s);
              Navigator.pop(c);
            },
            child: Text(tr('Saxla')),
          ),
        ]),
      ),
    ),
  );
}

// ---------------- Known hosts ----------------
class KnownPage extends StatefulWidget {
  const KnownPage({super.key});
  @override
  State<KnownPage> createState() => _KnownState();
}

class _KnownState extends State<KnownPage> {
  List<KnownHost>? list;
  String q = '';
  bool searching = false;
  @override
  void initState() { super.initState(); _load(); }
  Future<void> _load() async { final l = await KnownHosts.list(); l.sort((a, b) => b.added.compareTo(a.added)); if (mounted) setState(() => list = l); }

  /// "[10.0.0.1]:22" is shown as "10.0.0.1"; other ports stay visible.
  String _label(KnownHost k) { final m = RegExp(r'^\[(.+)\]:(\d+)$').firstMatch(k.host); return m != null && m.group(2) == '22' ? m.group(1)! : k.host; }

  Future<void> _delete(KnownHost k) async {
    if (await confirm(context, tr('Silinsin?'), tr('${_label(k)} növbəti qoşulmada yenidən təsdiq istəyəcək.'))) { await KnownHosts.remove(k.host); _load(); }
  }

  void _details(KnownHost k) => showModalBottomSheet(
        context: context,
        builder: (c) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [avatar(Icons.fingerprint, const Color(0xFF3B3F6B)), const SizedBox(width: 12), Expanded(child: Text(_label(k), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17)))]),
              const SizedBox(height: 14),
              Text(tr('Açar növü'), style: const TextStyle(color: mute, fontSize: 12)), Text(k.type.isEmpty ? '—' : k.type),
              const SizedBox(height: 10),
              Text(tr('Barmaq izi'), style: const TextStyle(color: mute, fontSize: 12)), SelectableText(k.fingerprint, style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
              if (k.added > 0) ...[const SizedBox(height: 10), Text(tr('Əlavə olunub'), style: const TextStyle(color: mute, fontSize: 12)), Text(fmtTime(k.added))],
              const SizedBox(height: 8),
              ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.copy), title: Text(tr('Barmaq izini kopyala')), onTap: () { Clipboard.setData(ClipboardData(text: k.fingerprint)); Navigator.pop(c); toast(context, tr('Kopyalandı')); }),
              ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.delete_outline, color: Colors.redAccent), title: Text(tr('Sil'), style: const TextStyle(color: Colors.redAccent)), onTap: () { Navigator.pop(c); _delete(k); }),
            ]),
          ),
        ),
      );

  Widget _card(KnownHost k, bool grid) => Material(
        color: panel,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _details(k),
          onLongPress: () => _details(k),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(children: [
              avatar(Icons.fingerprint, const Color(0xFF3B3F6B)),
              const SizedBox(width: 10),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                Text(_label(k), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                if (!grid) Text('${k.type} ${k.fingerprint}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: mute, fontSize: 11, fontFamily: 'monospace')),
              ])),
            ]),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final grid = AppPrefs.instance.hostView == 'grid';
    final all = list ?? [];
    final f = q.toLowerCase();
    final shown = all.where((k) => f.isEmpty || k.host.toLowerCase().contains(f) || k.fingerprint.toLowerCase().contains(f)).toList();
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: acc,
        foregroundColor: Colors.black,
        icon: const Icon(Icons.download_outlined),
        label: Text(tr('İdxal et')),
        onPressed: () async { final n = await importKnownHostsFile(context); if (n != null) _load(); },
      ),
      body: list == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.only(bottom: 90), children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
                child: Row(children: [
                  Expanded(
                    child: searching
                        ? TextField(autofocus: true, decoration: InputDecoration(hintText: tr('Tanınan hostlarda axtar…'), isDense: true), onChanged: (v) => setState(() => q = v))
                        : Text(tr('Bu telefonda etibar edilən server açarları'), style: const TextStyle(color: mute, fontSize: 12)),
                  ),
                  IconButton(icon: Icon(searching ? Icons.close : Icons.search), tooltip: tr('Axtar'), onPressed: () => setState(() { searching = !searching; if (!searching) q = ''; })),
                  IconButton(
                    icon: Icon(grid ? Icons.view_list_outlined : Icons.grid_view_outlined),
                    tooltip: grid ? tr('Siyahı') : tr('Kartlar'),
                    onPressed: () => setState(() { AppPrefs.instance.hostView = grid ? 'list' : 'grid'; AppPrefs.instance.save(); }),
                  ),
                ]),
              ),
              if (all.isEmpty) emptyText(tr('Hələ tanınan host yoxdur. İlk qoşulmada serverin açarını təsdiqləyəndə burada görünəcək.')),
              if (all.isNotEmpty) sectionHeader(tr('Tanınan hostlar'), shown.length),
              if (all.isNotEmpty && shown.isEmpty) emptyText(tr('Heç nə tapılmadı.')),
              if (shown.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: grid
                      ? GridView.count(
                          crossAxisCount: MediaQuery.of(context).size.width > 600 ? 3 : 2,
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          childAspectRatio: 2.6,
                          mainAxisSpacing: 8,
                          crossAxisSpacing: 8,
                          children: [for (final k in shown) _card(k, true)],
                        )
                      : Column(children: [for (final k in shown) Padding(padding: const EdgeInsets.only(bottom: 6), child: _card(k, false))]),
                ),
            ]),
    );
  }
}

// ---------------- Logs (synced) ----------------
const _mon = ['yan', 'fev', 'mar', 'apr', 'may', 'iyn', 'iyl', 'avq', 'sen', 'okt', 'noy', 'dek'];
String _day(int ms) { final d = DateTime.fromMillisecondsSinceEpoch(ms); return '${d.day} ${_mon[d.month - 1]} ${d.year}'; }
String _hm(int ms) { final d = DateTime.fromMillisecondsSinceEpoch(ms); return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}'; }

class LogsPage extends StatefulWidget {
  final VaultStore store;
  const LogsPage({super.key, required this.store});
  @override
  State<LogsPage> createState() => _LogsState();
}

class _LogsState extends State<LogsPage> {
  bool savedOnly = false, asc = false;
  @override
  Widget build(BuildContext context) {
    final st = widget.store;
    final list = st.logs.where((l) => !savedOnly || l.d['saved'] == true).toList()..sort((a, b) => asc ? a.i('start').compareTo(b.i('start')) : b.i('start').compareTo(a.i('start')));
    return Scaffold(
      body: ListView(padding: const EdgeInsets.only(bottom: 30), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
          child: Row(children: [
            FilterChip(label: Text(tr('Yalnız saxlananlar')), selected: savedOnly, onSelected: (v) => setState(() => savedOnly = v)),
            const Spacer(),
            TextButton.icon(onPressed: () => setState(() => asc = !asc), icon: Icon(asc ? Icons.arrow_upward : Icons.arrow_downward, size: 16), label: Text(tr('Tarix'))),
            IconButton(icon: const Icon(Icons.delete_sweep_outlined), tooltip: tr('Saxlanmayanları sil'), onPressed: () async {
              final del = st.logs.where((l) => l.d['saved'] != true).toList();
              if (del.isNotEmpty && await confirm(context, tr('Jurnal təmizlənsin?'), tr('${del.length} qeyd bütün cihazlardan silinəcək. Saxlananlar qalacaq.'), ok: tr('Təmizlə'))) { for (final l in del) { st.delete('logs', l.id); } }
            }),
          ]),
        ),
        if (list.isEmpty) emptyText(st.logs.isEmpty ? tr('Jurnal boşdur. Qoşulmalar bütün cihazlarınızdan burada görünəcək.') : tr('Heç nə tapılmadı.')),
        for (final l in list)
          ListTile(
            leading: avatar(l.s('kind') == 'forward' ? Icons.swap_horiz : l.s('kind') == 'sftp' ? Icons.folder_open : Icons.dns_outlined, l.s('error').isNotEmpty ? const Color(0xFF6B2A2A) : _cHost),
            title: Text(l.s('title')),
            subtitle: Text(
                '${_day(l.i('start'))} · ${_hm(l.i('start'))}${l.i('end') > 0 ? ' - ${_hm(l.i('end'))}' : (l.s('error').isEmpty ? ' - …' : '')}\n'
                '${[l.s('ip'), l.s('device')].where((x) => x.isNotEmpty).join(' · ')}${l.s('error').isNotEmpty ? '\nXəta: ${l.s('error')}' : (l.s('user').isNotEmpty ? ' · ${l.s('kind')}, ${l.s('user')}' : '')}',
                style: TextStyle(color: l.s('error').isNotEmpty ? Colors.redAccent : mute, fontSize: 12)),
            isThreeLine: true,
            trailing: IconButton(icon: Icon(l.d['saved'] == true ? Icons.bookmark : Icons.bookmark_border, color: l.d['saved'] == true ? acc : mute), onPressed: () => st.save('logs', Item(l.id, {'saved': l.d['saved'] != true}))),
          ),
      ]),
    );
  }
}

/// Fingerprint / face unlock (Android BiometricPrompt).
class Bio {
  static final _auth = LocalAuthentication();
  static Future<bool> verify(String reason) async {
    try { return await _auth.authenticate(localizedReason: reason, biometricOnly: false); } catch (_) { return false; }
  }
}
