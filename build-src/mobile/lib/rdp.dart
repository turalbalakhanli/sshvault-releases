// Embedded RDP on Android: IronRDP (WebAssembly, MIT/Apache-2.0) runs in a WebView served from
// 127.0.0.1; a local RDCleanPath proxy (rdp_proxy.dart) carries the connection to the server.
// No external Remote Desktop app is needed.
import 'dart:convert';
import 'dart:io' show Platform;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'i18n.dart';
import 'main.dart' show toast;
import 'rdp_proxy.dart';
import 'ssh.dart' show Logs;
import 'sync.dart' show Item;
import 'terminal.dart' show askCredentials;

const _ch = MethodChannel('sshvault/update');
RdpProxy? _proxy;
Future<RdpProxy> _ensureProxy() async {
  final p = _proxy ??= RdpProxy((name) async => (await rootBundle.load('assets/rdp/$name')).buffer.asUint8List());
  // Android does the RDP TLS handshake in Kotlin (old Windows servers); iOS uses the Dart TLS path
  if (Platform.isAndroid) {
    p.nativeTls ??= (host, port, pcb, x224) async {
      final r = await _ch.invokeMethod<Map>('rdpTls', {'host': host, 'port': port, 'pcb': pcb == null ? null : Uint8List.fromList(pcb), 'x224': Uint8List.fromList(x224)});
      return r;
    };
  }
  await p.start();
  return p;
}

Future<void> openRdp(BuildContext context, Item host, Map<String, dynamic> h) async {
  var hx = Map<String, dynamic>.from(h);
  if ('${hx['password'] ?? ''}'.isEmpty) {
    final fix = await askCredentials(host, hx);
    if (fix == null) return;
    hx = {...hx, ...fix};
  }
  if (!context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => RdpScreen(host: host, h: hx)));
}

class RdpScreen extends StatefulWidget {
  const RdpScreen({super.key, required this.host, required this.h});
  final Item host;
  final Map<String, dynamic> h;
  @override
  State<RdpScreen> createState() => _RdpScreenState();
}

class _RdpScreenState extends State<RdpScreen> with WidgetsBindingObserver {
  WebViewController? _c;
  String _status = 'Qoşulur…';
  bool _ok = false, _asked = false, _bars = true;
  String _mode = 'touch';
  String? _logId;
  late Map<String, dynamic> _h = widget.h;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  bool get _sharesClip => _h['rdpClipboard'] != false;

  /// Text copied on the phone becomes available on the remote computer (the page cannot read the clipboard itself).
  Future<void> _pushClipboard() async {
    if (!_sharesClip) return;
    final d = await Clipboard.getData('text/plain');
    if (mounted && (d?.text ?? '').isNotEmpty) _cmd('clip:${d!.text}');
  }

  Future<void> _paste() async {
    final d = await Clipboard.getData('text/plain');
    if (!mounted) return;
    if ((d?.text ?? '').isEmpty) return toast(context, tr('Mübadilə buferi boşdur'));
    _cmd('paste:${d!.text}');
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Android lets an app read the clipboard only once its window has the focus again
    if (state == AppLifecycleState.resumed && _ok) Future.delayed(const Duration(milliseconds: 400), _pushClipboard);
  }

  Future<void> _start() async {
    final p = await _ensureProxy();
    final port = _h['port'] is num ? (_h['port'] as num).toInt() : int.tryParse('${_h['port']}') ?? 3389;
    final q = {
      'proxy': p.wsUrl, 'token': p.token(), 'destination': '${_h['host']}:$port',
      'username': '${_h['username'] ?? ''}', 'password': '${_h['password'] ?? ''}', 'domain': '${_h['domain'] ?? ''}',
      'clipboard': _h['rdpClipboard'] != false,
      'i18n': rdpPageTexts(),
    };
    final c = _c ?? WebViewController();
    if (_c == null) {
      await c.setJavaScriptMode(JavaScriptMode.unrestricted);
      await c.setBackgroundColor(const Color(0xFF0B0D10));
      await c.addJavaScriptChannel('SV', onMessageReceived: (m) => _onMsg(m.message));
    }
    await c.loadRequest(Uri.parse('${p.pageUrl}?t=${DateTime.now().millisecondsSinceEpoch}#${Uri.encodeComponent(jsonEncode(q))}'));
    if (mounted) setState(() { _c = c; _status = tr('Qoşulur…'); _ok = false; });
  }

  Future<void> _onMsg(String raw) async {
    final m = jsonDecode(raw) as Map<String, dynamic>;
    final ev = m['ev'];
    if (!mounted) return;
    if (ev == 'mode') { setState(() => _mode = '${m['mode']}'); return; }
    if (ev == 'reshape') { _start(); return; }
    if (ev == 'clip') { if (_sharesClip) Clipboard.setData(ClipboardData(text: '${m['text']}')); return; }
    if (ev == 'paste') { _paste(); return; }
    if (ev == 'status' && m['s'] == 'connected') {
      setState(() { _ok = true; _status = ''; });
      _asked = false;
      _pushClipboard();
      _logId ??= await Logs.start('rdp', widget.host.title, hostId: widget.host.id, user: '${_h['username'] ?? ''}', detail: '${_h['username']}@${_h['host']}:${_h['port'] ?? 3389}');
    } else if (ev == 'error' || ev == 'end') {
      var t = '${m['t'] ?? m['r'] ?? ''}';
      final detail = _proxy?.lastError ?? '';
      if (ev == 'error' && detail.isNotEmpty) t = '$t\n\n$detail';
      setState(() { _ok = false; _status = ev == 'error' ? tr('RDP qoşulmadı: $t') : (t.isEmpty || t == 'closed' ? tr('Seans bağlandı') : tr('Seans bitdi: $t')); });
      if (_logId != null) { Logs.end(_logId!); _logId = null; }
      if (ev == 'error' && !_asked && RegExp(r'parol|Login|logon|denied', caseSensitive: false).hasMatch(t)) {
        _asked = true;
        final fix = await askCredentials(widget.host, _h);
        if (fix != null && mounted) { _h = {..._h, ...fix}; _start(); }
      }
    }
  }

  void _cmd(String c) => _c?.runJavaScript('window.SVcmd && SVcmd(${jsonEncode(c)})');

  bool? _wasLandscape;
  bool _locked = false; // orientation chosen with the rotate button

  void _rotate() {
    final land = MediaQuery.of(context).orientation == Orientation.landscape;
    _locked = true;
    SystemChrome.setPreferredOrientations(land
        ? const [DeviceOrientation.portraitUp]
        : const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
  }

  void _unlockRotation() {
    _locked = false;
    SystemChrome.setPreferredOrientations(const []);
  }

  void _menu(String v) {
    if (v == 'full') { setState(() => _bars = false); SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky); }
    else if (v == 'reconnect') { _start(); }
    else if (v == 'auto') { _unlockRotation(); }
    else if (v == 'paste') { _paste(); }
    else { _cmd(v); }
  }

  List<PopupMenuEntry<String>> _items(BuildContext _) => [
        PopupMenuItem(value: 'copy', child: Text(tr('Kopyala'))),
        PopupMenuItem(value: 'paste', child: Text(tr('Yapışdır'))),
        const PopupMenuItem(value: 'cad', child: Text('Ctrl+Alt+Del')),
        PopupMenuItem(value: 'win', child: Text(tr('Windows düyməsi'))),
        PopupMenuItem(value: 'mode:mouse', child: Text(tr('Siçan rejimi (touchpad)'))),
        PopupMenuItem(value: 'mode:touch', child: Text(tr('Toxunma rejimi'))),
        PopupMenuItem(value: 'zoom:reset', child: Text(tr('Böyütməni sıfırla'))),
        if (_locked) PopupMenuItem(value: 'auto', child: Text(tr('Ekran dönməsini telefona burax'))),
        if (_bars) PopupMenuItem(value: 'full', child: Text(tr('Tam ekran'))),
        PopupMenuItem(value: 'reconnect', child: Text(tr('Yenidən qoşul'))),
      ];

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cmd('close');
    if (_logId != null) Logs.end(_logId!);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations(const []);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final land = MediaQuery.of(context).orientation == Orientation.landscape;
    if (_wasLandscape != land) {
      // landscape = full screen (no app bar, system bars hidden); portrait brings the bars back
      _wasLandscape = land;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() => _bars = !land);
        SystemChrome.setEnabledSystemUIMode(land ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
      });
    }
    final rotateBtn = IconButton(tooltip: land ? tr('Şaquli ekran') : tr('Üfüqi ekran (tam ekran)'), icon: Icon(land ? Icons.stay_current_portrait : Icons.screen_rotation_outlined), onPressed: _rotate);
    final modeBtn = IconButton(
      tooltip: _mode == 'mouse' ? tr('Toxunma rejiminə keç') : tr('Siçan rejiminə keç'),
      icon: Icon(_mode == 'mouse' ? Icons.mouse_outlined : Icons.touch_app_outlined),
      onPressed: () => _cmd(_mode == 'mouse' ? 'mode:touch' : 'mode:mouse'),
    );
    return Scaffold(
      backgroundColor: const Color(0xFF0B0D10),
      appBar: _bars
          ? AppBar(
              title: Text(widget.host.title, overflow: TextOverflow.ellipsis),
              actions: [
                rotateBtn,
                modeBtn,
                IconButton(tooltip: tr('Klaviatura'), icon: const Icon(Icons.keyboard_outlined), onPressed: () => _cmd('kbd')),
                PopupMenuButton<String>(onSelected: _menu, itemBuilder: _items),
              ],
            )
          : null,
      body: SafeArea(
        top: _bars, bottom: _bars, left: _bars, right: _bars,
        child: Stack(children: [
          if (_c != null) Positioned.fill(child: WebViewWidget(controller: _c!)),
          if (!_ok && _status.isNotEmpty && !_status.startsWith(tr('Qoşulur')))
            Positioned.fill(child: Container(color: const Color(0xD90B0D10), alignment: Alignment.center, padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(tr(_status), textAlign: TextAlign.center, style: const TextStyle(fontSize: 15)),
                const SizedBox(height: 16),
                FilledButton(onPressed: _start, child: Text(tr('Yenidən qoşul'))),
              ]))),
          if (!_bars)
            Positioned(top: 6, left: 6, child: Opacity(opacity: 0.85, child: Container(
              decoration: BoxDecoration(color: const Color(0xCC1B1F25), borderRadius: BorderRadius.circular(24)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(tooltip: tr('Geri'), icon: const Icon(Icons.arrow_back), onPressed: () => Navigator.of(context).maybePop()),
                rotateBtn,
                modeBtn,
                if (!land) IconButton(tooltip: tr('Tam ekrandan çıx'), icon: const Icon(Icons.fullscreen_exit), onPressed: () {
                  setState(() => _bars = true); SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
                }),
                PopupMenuButton<String>(icon: const Icon(Icons.more_vert), onSelected: _menu, itemBuilder: _items),
              ]),
            ))),
        ]),
      ),
    );
  }
}
