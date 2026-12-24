import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xterm/xterm.dart';

import 'main.dart' show acc, mute, navKey, toast;
import 'highlight.dart';
import 'prefs.dart';
import 'settings.dart' show ThemeList;
import 'sftp.dart';
import 'ssh.dart';
import 'themes.dart';
import 'sync.dart';
import 'term_keyboard.dart';
import 'screens.dart' show hostAvatar;
import 'i18n.dart';

class Session {
  final Item host;
  final terminal = Terminal(
    maxLines: AppPrefs.instance.scrollback.clamp(500, 200000),
    // long press selects a whole IP address, path, interface name or MAC, not just a part of it
    wordSeparators: {0, for (final c in ' \t"\'`()[]{}<>|;,'.codeUnits) c},
  );
  final bell = ValueNotifier<int>(0);
  Highlighter? _hl;
  bool _userClosed = false;
  int _autoTries = 0;
  bool _wasUp = false;
  Timer? _autoTimer;
  SSHClient? client;
  SSHSession? shell;
  bool connected = false;
  bool ctrl = false;
  String _logId = '';
  String _line = '';
  bool _asked = false;
  Map<String, dynamic>? _override;
  bool _dirty = false;
  final bool telnet;
  Socket? _tsock;
  /// Connection screen state: '' | connecting | ok | failed, the error and a short log with times.
  String phase = '';
  String connError = '';
  final connLog = <String>[];
  void _clog(String d) {
    final s = d.replaceAll(RegExp(r'\x1b\[[0-9;?]*[A-Za-z]'), '').replaceAll('\r', '').trim();
    if (s.isEmpty) return;
    final n = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    for (final l in s.split('\n')) {
      if (l.trim().isNotEmpty) connLog.add('${two(n.hour)}:${two(n.minute)}:${two(n.second)}  ${l.trim()}');
    }
    if (connLog.length > 200) connLog.removeRange(0, connLog.length - 200);
    Sessions.instance.notify();
  }
  void _w(String d) {
    if (phase != 'ok') _clog(d);
    terminal.write(d);
  }
  void _phase(String p, [String err = '']) {
    phase = p;
    connError = err;
    if (p == 'connecting') _clog(tr('Qoşulma başladı'));
    if (p == 'ok') _clog(tr('Qoşuldu'));
    Sessions.instance.notify();
  }
  Session(this.host, {this.telnet = false}) {
    terminal.onOutput = (data) {
      if (!connected) {
        if (data == '\r') {
          _autoTimer?.cancel();
          _autoTimer = null;
          connect();
        }
        return;
      }
      if (ctrl && data.length == 1) {
        final c = data.toUpperCase().codeUnitAt(0);
        if (c >= 64 && c <= 95) data = String.fromCharCode(c - 64);
        ctrl = false;
        Sessions.instance.notify();
      }
      _track(data);
      _send(data);
    };
    terminal.onResize = (w, h, pw, ph) {
      if (_tsock != null) {
        _naws(w, h);
      } else {
        shell?.resizeTerminal(w, h, pw, ph);
      }
    };
    terminal.onBell = () {
      final b = AppPrefs.instance.bell;
      if (b == 'vibrate') HapticFeedback.vibrate();
      if (b == 'visual') bell.value++;
    };
  }
  String _out(String d) => _hl == null ? d : _hl!(d);

  void send(String s) {
    if (connected) _send(s);
  }

  /// Host option "Backspace: Ctrl+H" sends ^H instead of DEL (some switches and old systems want it).
  void _send(String data) {
    if (host.s('backspace') == 'ctrlh') data = data.replaceAll('\x7f', '\b');
    if (_tsock != null) {
      _telnetWrite(data);
    } else {
      shell?.write(utf8.encode(data));
    }
  }

  // ---------- Telnet (RFC 854): plain socket, minimal option negotiation (TTYPE, NAWS, ECHO, SGA) ----------
  int _ts = 0, _tcmd = 0;
  final _sb = <int>[];
  StreamController<List<int>>? _tout;

  Future<void> _connectTelnet(Map<String, dynamic> h) async {
    final port = int.tryParse('${h['telnetPort'] ?? ''}') ?? 23;
    _w(tr('\x1b[90mQoşulur: telnet ${h['host']}:$port…\x1b[0m\r\n'));
    try {
      final s = await Socket.connect('${h['host']}', port, timeout: const Duration(seconds: 15));
      _tsock = s;
      _ts = 0;
      _phase('ok');
      connected = true;
      _autoTries = 0;
      _wasUp = true;
      Logs.start('telnet', host.title, hostId: host.id, user: '${h['username'] ?? ''}', detail: 'telnet ${h['host']}:$port').then((id) { if (connected) { _logId = id; } else { Logs.end(id); } });
      Sessions.instance.notify();
      final out = StreamController<List<int>>();
      _tout = out;
      out.stream.transform(const Utf8Decoder(allowMalformed: true)).listen((d) => terminal.write(_out(d)));
      s.listen((b) {
        final data = _telnetParse(b);
        if (data.isNotEmpty) out.add(data);
      }, onDone: _telnetDone, onError: (_) => _telnetDone(), cancelOnError: true);
    } catch (e) {
      connected = false;
      _phase('failed', '$e');
      Logs.start('telnet', host.title, hostId: host.id, error: '$e');
      _w(tr('\r\n\x1b[31mQoşulmaq olmadı: $e\x1b[0m\r\n'));
      if (!_autoRetry(true)) _w(tr('\x1b[33m[Yenidən cəhd üçün Enter]\x1b[0m\r\n'));
      Sessions.instance.notify();
    }
  }

  void _telnetDone() {
    _tsock?.destroy();
    _tsock = null;
    _tout?.close();
    _tout = null;
    _closed();
  }

  List<int> _telnetParse(List<int> b) {
    final out = <int>[];
    for (final c in b) {
      switch (_ts) {
        case 0:
          if (c == 255) {
            _ts = 1;
          } else {
            out.add(c);
          }
        case 1:
          if (c == 255) {
            out.add(255);
            _ts = 0;
          } else if (c >= 251 && c <= 254) {
            _tcmd = c;
            _ts = 2;
          } else if (c == 250) {
            _sb.clear();
            _ts = 3;
          } else {
            _ts = 0;
          }
        case 2:
          _telnetOpt(_tcmd, c);
          _ts = 0;
        case 3:
          if (c == 255) {
            _ts = 4;
          } else {
            _sb.add(c);
          }
        case 4:
          if (c == 240) {
            if (_sb.length >= 2 && _sb[0] == 24 && _sb[1] == 1) _tsock?.add([255, 250, 24, 0, ...ascii.encode(AppPrefs.instance.termType.toUpperCase()), 255, 240]);
            _ts = 0;
          } else {
            _sb.add(c);
            _ts = 3;
          }
      }
    }
    return out;
  }

  void _telnetOpt(int cmd, int opt) {
    if (cmd == 253) { // DO
      if (opt == 24 || opt == 31) {
        _tsock?.add([255, 251, opt]);
        if (opt == 31) _naws(terminal.viewWidth, terminal.viewHeight);
      } else {
        _tsock?.add([255, 252, opt]);
      }
    } else if (cmd == 251) { // WILL
      _tsock?.add([255, opt == 1 || opt == 3 ? 253 : 254, opt]);
    }
  }

  void _naws(int w, int h) {
    List<int> esc(int v) => [for (final x in [(v >> 8) & 255, v & 255]) ...(x == 255 ? [255, 255] : [x])];
    _tsock?.add([255, 250, 31, ...esc(w), ...esc(h), 255, 240]);
  }

  void _telnetWrite(String d) {
    final b = utf8.encode(d);
    final out = <int>[];
    for (var i = 0; i < b.length; i++) {
      final c = b[i];
      if (c == 255) {
        out.addAll([255, 255]);
      } else if (c == 13) {
        out.add(13);
        if (i + 1 >= b.length || b[i + 1] != 10) out.add(0);
      } else {
        out.add(c);
      }
    }
    _tsock?.add(out);
  }

  /// Shell history: remembers typed commands; text the server does not echo (passwords) is skipped.
  String _currentLine() {
    final b = terminal.buffer;
    var y = b.absoluteCursorY;
    var text = b.lines[y].getText().trimRight();
    while (y > 0 && b.lines[y].isWrapped) {
      y--;
      text = b.lines[y].getText().trimRight() + text;
    }
    return text;
  }

  void _track(String d) {
    if (d == '\r') {
      String cmd = '';
      final shown = _currentLine();
      if (!_dirty) {
        cmd = shown.contains(_line) ? _line.trim() : '';
      } else {
        final m = RegExp(r'[$#>%]\s+(.+)$').firstMatch(shown);
        cmd = m?.group(1)?.trim() ?? '';
      }
      _line = '';
      _dirty = false;
      final st = VaultStore.instance;
      if (cmd.isEmpty || cmd.length > 2000 || st == null) return;
      final last = st.history.where((x) => x.s('hostId') == host.id).firstOrNull;
      if (last != null && last.s('command') == cmd) return;
      st.save('history', Item('', {'command': cmd, 'hostId': host.id, 'hostTitle': host.title, 'time': DateTime.now().millisecondsSinceEpoch}));
      return;
    }
    if (d == '\x7f' || d == '\b') {
      if (_line.isNotEmpty) _line = _line.substring(0, _line.length - 1);
      return;
    }
    if (d == '\x03' || d == '\x15') {
      _line = '';
      _dirty = false;
      return;
    }
    if (d.contains('\r')) {
      final parts = d.split('\r');
      for (var i = 0; i < parts.length; i++) {
        if (parts[i].isNotEmpty) _track(parts[i]);
        if (i < parts.length - 1) _track('\r');
      }
      return;
    }
    if (d.codeUnitAt(0) < 32 || d.contains('\x1b')) {
      _dirty = true;
      return;
    }
    _line += d;
  }

  void runSnippet(Item sn) {
    final c = sn.s('command');
    send((c.endsWith('\n') ? c : '$c\n').replaceAll('\n', '\r'));
  }

  Future<void> connect() async {
    _userClosed = false;
    final p = AppPrefs.instance;
    _hl = p.highlight ? Highlighter(p.hlColors, p.hlOn) : null;
    final h = {...(VaultStore.instance?.resolve(host) ?? host.d), ...?_override};
    _phase('connecting');
    if (telnet) return _connectTelnet(h);
    _w(tr('\x1b[90mQoşulur: ${h['username']}@${h['host']}:${hostPort(h)}…\x1b[0m\r\n'));
    try {
      final c = await connectClient(h);
      client = c;
      final s = await c.shell(
        pty: SSHPtyConfig(type: p.termType, width: terminal.viewWidth, height: terminal.viewHeight),
      );
      shell = s;
      _phase('ok');
      connected = true;
      _asked = false;
      _autoTries = 0;
      _wasUp = true;
      // the log entry (public IP lookup + sync) must not hold up the terminal
      Logs.start('ssh', host.title, hostId: host.id, user: '${h['username']}', detail: '${h['username']}@${h['host']}:${hostPort(h)}').then((id) { if (connected) { _logId = id; } else { Logs.end(id); } });
      Sessions.instance.notify();
      final dec = const Utf8Decoder(allowMalformed: true);
      s.stdout.cast<List<int>>().transform(dec).listen((d) => terminal.write(_out(d)));
      s.stderr.cast<List<int>>().transform(dec).listen((d) => terminal.write(_out(d)));
      if (p.detectOs) Future.delayed(const Duration(milliseconds: 1500), () => _detectOs(c));
      s.done.then((_) => _closed());
      c.done.then((_) => _closed(), onError: (_) => _closed());
      final sn = VaultStore.instance?.byId('snippets', host.s('startup'));
      if (sn != null) Future.delayed(const Duration(milliseconds: 600), () => runSnippet(sn));
    } catch (e) {
      connected = false;
      // Login refused: ask for an identity or login + password, optionally save it on the host, and retry.
      if (e is SSHAuthFailError && !_asked) {
        _asked = true;
        final fix = await askCredentials(host, h);
        if (fix != null) {
          _w(tr('\x1b[33mGiriş alınmadı, yeni məlumatla yenidən cəhd edilir…\x1b[0m\r\n'));
          _override = fix;
          return connect();
        }
      }
      _phase('failed', '$e');
      Logs.start('ssh', host.title, hostId: host.id, user: '${h['username']}', error: '$e');
      _w(tr('\r\n\x1b[31mQoşulmaq olmadı: $e\x1b[0m\r\n'));
      if (!_autoRetry(e is! SSHAuthFailError)) _w(tr('\x1b[33m[Yenidən cəhd üçün Enter]\x1b[0m\r\n'));
      Sessions.instance.notify();
    }
  }

  void _closed() {
    if (!connected) return;
    connected = false;
    Logs.end(_logId);
    _logId = '';
    if (!_autoRetry(true)) _w(tr('\r\n\x1b[33m[Bağlantı bağlandı — yenidən qoşulmaq üçün Enter]\x1b[0m\r\n'));
    Sessions.instance.notify();
  }

  /// Auto-reconnect (Settings): retries with a growing pause, at most 10 times in a row.
  bool _autoRetry(bool allowed) {
    if (!allowed || _userClosed || !AppPrefs.instance.autoReconnect || _autoTries >= 10 || !_wasUp || !Sessions.instance.list.contains(this)) return false;
    _autoTries++;
    final wait = (3 * _autoTries).clamp(3, 30);
    _w(tr('\r\n\x1b[33m[Bağlantı kəsildi — $wait san sonra avtomatik yenidən qoşulur, dayandırmaq üçün sessiyanı bağlayın]\x1b[0m\r\n'));
    _autoTimer?.cancel();
    _autoTimer = Timer(Duration(seconds: wait), () {
      _autoTimer = null;
      if (!connected && !_userClosed) connect();
    });
    return true;
  }

  Future<void> _detectOs(SSHClient c) async {
    try {
      final out = await c.run('cat /etc/os-release 2>/dev/null; echo __UNAME__; uname -sr 2>/dev/null', stderr: false).timeout(const Duration(seconds: 8));
      final os = parseOs(utf8.decode(out, allowMalformed: true));
      final st = VaultStore.instance;
      if (os == null || st == null || host.id.isEmpty) return;
      final cur = st.byId('hosts', host.id);
      if (cur == null || (cur.s('os') == os.$1 && cur.s('osName') == os.$2)) return;
      st.save('hosts', Item(host.id, {'os': os.$1, 'osName': os.$2}));
    } catch (_) {}
  }

  void close() {
    _userClosed = true;
    _autoTimer?.cancel();
    _autoTimer = null;
    final was = connected;
    connected = false;
    if (was) {
      Logs.end(_logId);
      _logId = '';
    }
    try {
      shell?.close();
      client?.close();
      _tsock?.destroy();
      _tsock = null;
    } catch (_) {}
  }
}

/// Remembers when a host was last opened ("Son açılan birinci" sorting).
void touchHost(Item h) {
  if (h.id.isEmpty) return;
  VaultStore.instance?.save('hosts', Item(h.id, {'lastUsed': DateTime.now().millisecondsSinceEpoch}));
}

class Sessions extends ChangeNotifier {
  static final instance = Sessions();
  final list = <Session>[];
  Session start(Item h, {bool telnet = false}) {
    touchHost(h);
    final s = Session(h, telnet: telnet);
    list.add(s);
    notifyListeners();
    // connect after the view is laid out so the pty gets the real size
    Future.delayed(const Duration(milliseconds: 120), s.connect);
    return s;
  }

  void close(Session s) {
    s.close();
    list.remove(s);
    notifyListeners();
  }

  void closeAll() {
    for (final s in [...list]) {
      close(s);
    }
  }

  void notify() => notifyListeners();
}

class TerminalScreen extends StatefulWidget {
  final Session session;
  const TerminalScreen({super.key, required this.session});
  @override
  State<TerminalScreen> createState() => _TerminalScreenState();
}

class _TerminalScreenState extends State<TerminalScreen> {
  final controller = TerminalController();
  final _pts = <int, Offset>{};
  double _pinchDist = 0, _pinchSize = 0;
  double _dist() {
    final p = _pts.values.take(2).toList();
    return (p[0] - p[1]).distance;
  }

  void _pinchStart() {
    if (_pts.length >= 2) {
      _press?.cancel();
      _tap = false;
      _pinchDist = _dist();
      _pinchSize = fontSize;
    } else {
      _pinchDist = 0;
    }
  }

  void _pinchUpdate() {
    if (_pts.length < 2 || _pinchDist < 10) return;
    final v = ((_pinchSize * _dist() / _pinchDist) * 2).round() / 2; // half-point steps
    final nv = v.clamp(6.0, 32.0);
    if (nv != fontSize) setState(() => fontSize = nv);
  }

  // ---- keyboard, long press = select + copy / paste ----
  final _focus = FocusNode();
  final _scroll = ScrollController();
  final _kb = GlobalKey<TermKeyboardState>();
  Timer? _press;
  Offset _downAt = Offset.zero;
  bool _tap = false, _held = false, _hadSelection = false;
  Offset? _menuAt; // copy / paste menu, in terminal coordinates

  void _down(PointerDownEvent e) {
    if (e.kind == PointerDeviceKind.mouse || _pts.length > 1) return;
    _downAt = e.localPosition;
    _tap = true;
    _held = false;
    _hadSelection = controller.selection != null || _menuAt != null;
    if (_menuAt != null) setState(() => _menuAt = null);
    _press?.cancel();
    _press = Timer(kLongPressTimeout, () {
      if (!_tap) return;
      _tap = false;
      _held = true;
      HapticFeedback.selectionClick();
    });
  }

  void _move(PointerMoveEvent e) {
    if (_tap && (e.localPosition - _downAt).distance > kTouchSlop) {
      _tap = false;
      _press?.cancel();
    }
  }

  void _up(PointerUpEvent e) {
    _press?.cancel();
    if (_held) {
      _held = false;
      setState(() => _menuAt = e.localPosition);
    } else if (_tap && !_hadSelection) {
      _kb.currentState?.show();
    }
    _tap = false;
  }

  void _toBottom() {
    if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
  }

  void _closeMenu() {
    controller.clearSelection();
    if (mounted) setState(() => _menuAt = null);
  }

  Future<void> _copy() async {
    final r = controller.selection;
    if (r != null) await Clipboard.setData(ClipboardData(text: selectedText(s.terminal, r)));
    _closeMenu();
    if (mounted && r != null) toast(context, tr('Kopyalandı'));
  }

  Future<void> _paste() async {
    final d = await Clipboard.getData('text/plain');
    _closeMenu();
    if (!mounted) return;
    if ((d?.text ?? '').isEmpty) return toast(context, tr('Mübadilə buferi boşdur'));
    if (s.connected) pasteInto(s.terminal, d!.text!);
    _kb.currentState?.reset();
    _toBottom();
  }

  void _selectAll() {
    final b = s.terminal.buffer;
    // up to the last line with text, so that the empty rest of the screen is not copied
    var last = b.lines.length - 1;
    while (last > 0 && b.lines[last].getText().trim().isEmpty) {
      last--;
    }
    controller.setSelection(b.createAnchorFromOffset(const CellOffset(0, 0)), b.createAnchorFromOffset(CellOffset(s.terminal.viewWidth, last)), mode: SelectionMode.line);
    setState(() {});
  }

  Widget _copyMenu(BoxConstraints box) {
    const h = 46.0;
    final at = _menuAt!;
    final above = at.dy - h - 28;
    Widget b(IconData i, String t, VoidCallback? f) => TextButton.icon(onPressed: f, icon: Icon(i, size: 18), label: Text(t), style: TextButton.styleFrom(foregroundColor: Colors.white, disabledForegroundColor: mute, padding: const EdgeInsets.symmetric(horizontal: 10)));
    return Positioned(
      top: (above >= 4 ? above : at.dy + 28).clamp(4.0, (box.maxHeight - h - 4).clamp(4.0, double.infinity)),
      left: 8,
      right: 8,
      child: Align(
        alignment: Alignment((at.dx / box.maxWidth * 2 - 1).clamp(-1.0, 1.0), 0),
        child: Material(
          color: const Color(0xFF252D38),
          elevation: 6,
          borderRadius: BorderRadius.circular(10),
          child: SizedBox(
            height: h,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                b(Icons.copy, tr('Kopyala'), controller.selection == null ? null : _copy),
                b(Icons.content_paste, tr('Yapışdır'), _paste),
                b(Icons.select_all, tr('Hamısını seç'), _selectAll),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  double get fontSize => TermPrefs.size;
  set fontSize(double v) {
    TermPrefs.size = v;
    TermPrefs.save();
  }

  Session get s => widget.session;

  @override
  void initState() {
    super.initState();
    Sessions.instance.addListener(_r);
  }

  void _r() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    Sessions.instance.removeListener(_r);
    _press?.cancel();
    _focus.dispose();
    _scroll.dispose();
    controller.dispose();
    super.dispose();
  }

  final _scaffold = GlobalKey<ScaffoldState>();
  bool _wide(BuildContext c) => MediaQuery.of(c).size.width >= 640;

  /// Themes on the right: a side panel on wide screens (stays open), a drawer on phones.
  void _themes() {
    if (_wide(context)) {
      setState(() => AppPrefs.instance.themePanel = !AppPrefs.instance.themePanel);
      AppPrefs.instance.save();
    } else {
      _scaffold.currentState?.openEndDrawer();
    }
  }

  Widget _themePanel({required bool drawer}) => SafeArea(
    child: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 4, 4),
          child: Row(
            children: [
              const Icon(Icons.palette_outlined, size: 18, color: acc),
              const SizedBox(width: 8),
              Expanded(
                child: Text(tr('Temalar'), style: TextStyle(fontWeight: FontWeight.bold)),
              ),
              IconButton(icon: const Icon(Icons.close), tooltip: tr('Gizlət'), onPressed: () => drawer ? Navigator.pop(context) : _themes()),
            ],
          ),
        ),
        Expanded(child: ThemeList(compact: true, onPick: () => setState(() {}))),
      ],
    ),
  );

  void _snippets() {
    final list = VaultStore.instance?.snippets ?? [];
    showModalBottomSheet(
      context: context,
      builder: (c) => SafeArea(
        child: list.isEmpty
            ? Padding(
                padding: EdgeInsets.all(24),
                child: Text(tr('Snippet yoxdur. Menyudan "Snippetlər" bölməsində əlavə edin.'), style: TextStyle(color: mute)),
              )
            : ListView(
                shrinkWrap: true,
                children: [
                  for (final sn in list)
                    ListTile(
                      leading: const Icon(Icons.code, color: acc),
                      title: Text(sn.title),
                      subtitle: Text(
                        sn.s('command').split('\n').first,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontFamily: 'monospace', color: mute),
                      ),
                      onTap: () {
                        Navigator.pop(c);
                        s.runSnippet(sn);
                      },
                    ),
                ],
              ),
      ),
    );
  }

  Widget _key(String label, VoidCallback onTap, {bool on = false}) => InkWell(
    onTap: () {
      HapticFeedback.selectionClick();
      _kb.currentState?.reset();
      onTap();
    },
    child: Container(
      constraints: const BoxConstraints(minWidth: 44),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: on ? acc.withValues(alpha: .3) : null,
        border: const Border(right: BorderSide(color: Color(0xFF26303B))),
      ),
      child: Text(
        label,
        style: TextStyle(fontWeight: FontWeight.w600, color: on ? acc : null),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final keys = <Widget>[
      _key('⌨', () => MediaQuery.of(context).viewInsets.bottom > 0 ? _kb.currentState?.hide() : _kb.currentState?.show()),
      _key('Esc', () => s.send('\x1b')),
      _key('Tab', () => s.send('\t')),
      _key('Ctrl', () {
        s.ctrl = !s.ctrl;
        setState(() {});
      }, on: s.ctrl),
      _key('↑', () => s.send('\x1b[A')),
      _key('↓', () => s.send('\x1b[B')),
      _key('←', () => s.send('\x1b[D')),
      _key('→', () => s.send('\x1b[C')),
      _key('^C', () => s.send('\x03')),
      _key('^D', () => s.send('\x04')),
      _key('|', () => s.send('|')),
      _key('/', () => s.send('/')),
      _key('-', () => s.send('-')),
      _key('~', () => s.send('~')),
      _key('Home', () => s.send('\x1b[H')),
      _key('End', () => s.send('\x1b[F')),
      _key('PgUp', () => s.send('\x1b[5~')),
      _key('PgDn', () => s.send('\x1b[6~')),
    ];
    final wide = _wide(context);
    final panelOpen = wide && AppPrefs.instance.themePanel;
    return Scaffold(
      key: _scaffold,
      backgroundColor: (terminalThemes[TermPrefs.theme] ?? terminalThemes.values.first).background,
      endDrawer: wide ? null : Drawer(width: 300, backgroundColor: const Color(0xFF161C23), child: _themePanel(drawer: true)),
      appBar: AppBar(
        title: Text(s.host.title),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(18),
          child: Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(s.connected ? tr('Qoşulub') : tr('Bağlıdır'), style: TextStyle(fontSize: 12, color: s.connected ? acc : mute)),
          ),
        ),
        actions: [
          IconButton(
            icon: Icon(Icons.palette_outlined, color: panelOpen ? acc : null),
            tooltip: tr('Temalar'),
            onPressed: _themes,
          ),
          IconButton(icon: const Icon(Icons.code), tooltip: tr('Snippetlər'), onPressed: _snippets),
          IconButton(
            icon: const Icon(Icons.folder_open),
            tooltip: tr('Fayllar (SFTP)'),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SftpScreen(host: s.host))),
          ),
          IconButton(
            icon: const Icon(Icons.content_paste),
            tooltip: tr('Yapışdır'),
            onPressed: _paste,
          ),
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == '-') setState(() => fontSize = (fontSize - 1).clamp(6, 32));
              if (v == '+') setState(() => fontSize = (fontSize + 1).clamp(6, 32));
              if (v == 'r') {
                s.close();
                s.connect();
              }
              if (v == 't') _themes();
            },
            itemBuilder: (_) => [PopupMenuItem(value: '+', child: Text(tr('Şrifti böyüt'))), PopupMenuItem(value: '-', child: Text(tr('Şrifti kiçilt'))), PopupMenuItem(value: 't', child: Text(tr('Temalar'))), PopupMenuItem(value: 'r', child: Text(tr('Yenidən qoşul')))],
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Row(
                children: [
                  Expanded(
                    child: LayoutBuilder(builder: (context, box) => Stack(
                      children: [
                        Positioned.fill(
                          child:
                              // Pinch with two fingers to zoom the font. Raw pointer events, so the terminal's own
                              // scroll and selection gestures keep working.
                              Listener(
                                onPointerDown: (e) {
                                  _pts[e.pointer] = e.position;
                                  _pinchStart();
                                  _down(e);
                                },
                                onPointerMove: (e) {
                                  _move(e);
                                  if (!_pts.containsKey(e.pointer)) return;
                                  _pts[e.pointer] = e.position;
                                  _pinchUpdate();
                                },
                                onPointerUp: (e) {
                                  _pts.remove(e.pointer);
                                  _pinchStart();
                                  _up(e);
                                },
                                onPointerCancel: (e) {
                                  _press?.cancel();
                                  _tap = _held = false;
                                  _pts.remove(e.pointer);
                                  _pinchStart();
                                },
                                child: TermKeyboard(
                                  key: _kb,
                                  terminal: s.terminal,
                                  focusNode: _focus,
                                  full: AppPrefs.instance.fullKeyboard,
                                  ctrlArmed: () => s.ctrl,
                                  onInput: _toBottom,
                                  child: TerminalView(
                                    s.terminal,
                                    controller: controller,
                                    focusNode: _focus,
                                    scrollController: _scroll,
                                    autofocus: true,
                                    hardwareKeyboardOnly: true, // text from the phone keyboard comes through TermKeyboard
                                    onKeyEvent: (n, e) => _kb.currentState?.onKeyEvent(n, e) ?? KeyEventResult.ignored,
                                    textStyle: TerminalStyle(fontSize: fontSize),
                                    theme: terminalThemes[TermPrefs.theme] ?? terminalThemes.values.first,
                                  ),
                                ),
                              ),
                        ),
                        // visual bell: a short flash over the terminal
                        Positioned.fill(
                          child: IgnorePointer(
                            child: ValueListenableBuilder<int>(
                              valueListenable: s.bell,
                              builder: (_, n, _) => n == 0
                                  ? const SizedBox()
                                  : TweenAnimationBuilder<double>(
                                      key: ValueKey(n),
                                      tween: Tween(begin: .25, end: 0),
                                      duration: const Duration(milliseconds: 300),
                                      builder: (_, v, _) => Container(color: Colors.white.withValues(alpha: v)),
                                    ),
                            ),
                          ),
                        ),
                        if (_menuAt != null) _copyMenu(box),
                        // connection screen while connecting or after a failed attempt
                        if (s.phase == 'connecting' || s.phase == 'failed')
                          Positioned.fill(
                            child: ConnectView(
                              session: s,
                              onRetry: () { s.close(); s.connect(); },
                              onClose: () { Sessions.instance.close(s); Navigator.pop(context); },
                            ),
                          ),
                      ],
                    )),
                  ),
                  if (panelOpen)
                    Container(
                      width: 280,
                      decoration: const BoxDecoration(
                        color: Color(0xFF161C23),
                        border: Border(left: BorderSide(color: Color(0xFF26303B))),
                      ),
                      child: _themePanel(drawer: false),
                    ),
                ],
              ),
            ),
            Container(
              color: const Color(0xFF161C23),
              height: 46,
              child: ListView(scrollDirection: Axis.horizontal, children: keys),
            ),
          ],
        ),
      ),
    );
  }
}

/// Terminal look, stored on this device.
class TermPrefs {
  static String theme = 'SSH Vault';
  static double size = 13;
  static Future<void> load() async {
    theme = await storage.read(key: 'termTheme') ?? theme;
    size = double.tryParse(await storage.read(key: 'termSize') ?? '') ?? size;
  }

  static void save() {
    storage.write(key: 'termTheme', value: theme);
    storage.write(key: 'termSize', value: '$size');
  }
}

/// Asks how to log in after the server refused: a Keychain identity, or a login + password.
/// Returns connection overrides, or null when cancelled. "Yadda saxla" stores the choice on the host.
Future<Map<String, dynamic>?> askCredentials(Item host, Map<String, dynamic> h) async {
  final ctx = navKey.currentContext;
  final st = VaultStore.instance;
  if (ctx == null || st == null) return null;
  final user = TextEditingController(text: '${h['username'] ?? ''}'), pass = TextEditingController();
  String idSel = '';
  bool remember = true;
  final had = '${h['password'] ?? ''}'.isNotEmpty || '${h['privateKey'] ?? ''}'.trim().isNotEmpty;
  final ok = await showDialog<bool>(
    context: ctx,
    builder: (d) => StatefulBuilder(
      builder: (d, set) => AlertDialog(
        title: Text(tr('Giriş alınmadı')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(had ? tr('Server bu login/parolu qəbul etmədi.') : tr('Bu hostda parol və ya kimlik yoxdur.'), style: const TextStyle(color: mute, fontSize: 13)),
              const SizedBox(height: 12),
              if (st.identities.isNotEmpty) ...[
                DropdownButtonFormField<String>(
                  initialValue: '',
                  isExpanded: true,
                  decoration: InputDecoration(labelText: tr('Keychain-dən kimlik')),
                  items: [
                    DropdownMenuItem(value: '', child: Text(tr('— əl ilə daxil et —'))),
                    for (final i in st.identities) DropdownMenuItem(value: i.id, child: Text('${i.title} (${i.s('username')})')),
                  ],
                  onChanged: (v) => set(() => idSel = v ?? ''),
                ),
                const SizedBox(height: 12),
              ],
              if (idSel.isEmpty) ...[
                TextField(
                  controller: user,
                  autocorrect: false,
                  decoration: InputDecoration(labelText: tr('İstifadəçi adı')),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: pass,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  autofocus: true,
                  decoration: InputDecoration(labelText: tr('Parol')),
                ),
              ],
              CheckboxListTile(contentPadding: EdgeInsets.zero, value: remember, onChanged: (v) => set(() => remember = v ?? false), title: Text(tr('Bu host üçün yadda saxla'))),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: Text(tr('Ləğv et'))),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(tr('Qoşul'))),
        ],
      ),
    ),
  );
  if (ok != true) return null;
  if (idSel.isNotEmpty) {
    final idn = st.byId('identities', idSel)!;
    if (remember && host.id.isNotEmpty) st.save('hosts', Item(host.id, {'authType': 'identity', 'identityId': idSel, 'username': idn.s('username'), 'password': ''}));
    return st.resolve(Item(host.id, {...host.d, 'authType': 'identity', 'identityId': idSel}));
  }
  if (remember && host.id.isNotEmpty) st.save('hosts', Item(host.id, {'authType': 'password', 'identityId': '', 'username': user.text.trim(), 'password': pass.text}));
  return {'username': user.text.trim(), 'password': pass.text, 'privateKey': ''};
}


/// Shown over the terminal while a host connects: avatar, name, address, a progress line from "connect" to
/// "terminal", the connection log on request, and Close (Retry after a failure).
class ConnectView extends StatefulWidget {
  final Session session;
  final VoidCallback onRetry, onClose;
  const ConnectView({super.key, required this.session, required this.onRetry, required this.onClose});
  @override
  State<ConnectView> createState() => _ConnectViewState();
}

class _ConnectViewState extends State<ConnectView> {
  bool logs = false;
  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    final h = s.host;
    final failed = s.phase == 'failed';
    const red = Color(0xFFC2453D);
    final addr = s.telnet ? 'Telnet ${h.s('host')}:${h.i('telnetPort', 23)}' : 'SSH ${h.s('host')}:${h.i('port', 22)}';
    final btnStyle = FilledButton.styleFrom(backgroundColor: const Color(0xFF252D38), foregroundColor: Colors.white);
    return Container(
      color: const Color(0xFF12161C),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(20),
      child: SingleChildScrollView(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              hostAvatar(h),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(h.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15, color: Colors.white)),
                const SizedBox(height: 2),
                Text(addr, style: const TextStyle(color: mute, fontSize: 12)),
              ])),
              FilledButton.icon(style: btnStyle, onPressed: () => setState(() => logs = !logs), icon: const Icon(Icons.history, size: 18), label: Text(logs ? tr('Logları gizlət') : tr('Logları göstər'))),
            ]),
            const SizedBox(height: 18),
            Row(children: [
              SizedBox(
                width: 34,
                height: 34,
                child: Stack(alignment: Alignment.center, children: [
                  if (!failed) const SizedBox(width: 34, height: 34, child: CircularProgressIndicator(strokeWidth: 3, color: acc)),
                  CircleAvatar(radius: 13, backgroundColor: failed ? red : acc, child: Icon(Icons.power, size: 15, color: failed ? Colors.white : Colors.black)),
                ]),
              ),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(minHeight: 4, value: failed ? 1 : null, color: failed ? red : acc, backgroundColor: const Color(0xFF2B3440)),
                ),
              ),
              const CircleAvatar(radius: 14, backgroundColor: Color(0xFF252D38), child: Icon(Icons.terminal, size: 15, color: mute)),
            ]),
            if (failed) Padding(padding: const EdgeInsets.only(top: 14), child: Text(tr('Qoşulmaq olmadı: ${s.connError}'), style: const TextStyle(color: Color(0xFFFF8A80), fontSize: 13))),
            const SizedBox(height: 16),
            Row(children: [
              if (failed) ...[
                FilledButton.icon(onPressed: widget.onRetry, icon: const Icon(Icons.refresh, size: 18), label: Text(tr('Yenidən cəhd et'))),
                const SizedBox(width: 8),
              ],
              FilledButton(style: btnStyle, onPressed: widget.onClose, child: Text(tr('Bağla'))),
            ]),
            if (logs)
              Container(
                margin: const EdgeInsets.only(top: 16),
                padding: const EdgeInsets.all(10),
                constraints: const BoxConstraints(maxHeight: 220),
                decoration: BoxDecoration(color: const Color(0xFF1D232C), borderRadius: BorderRadius.circular(8), border: Border.all(color: const Color(0xFF2B3440))),
                child: SingleChildScrollView(reverse: true, child: SelectableText(s.connLog.join('\n'), style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5, color: mute, height: 1.45))),
              ),
          ]),
        ),
      ),
    );
  }
}
