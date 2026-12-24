// Built-in browser for HTTP / HTTPS hosts (cameras, switches, access points, routers…).
// Pages open inside SSH Vault, not in an external browser. Devices mostly use self-signed
// certificates, so certificate errors are accepted here and shown as a red lock.
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'i18n.dart';
import 'sync.dart' show Item;
import 'terminal.dart' show askCredentials;

const _webPorts = {'http': 80, 'https': 443};
bool isWebHost(Item h) => h.s('protocol') == 'http' || h.s('protocol') == 'https';

String webUrlOf(Item h) {
  final proto = h.s('protocol') == 'https' ? 'https' : 'http';
  final port = h.i('port', _webPorts[proto]!);
  var path = h.s('path').trim();
  if (path.isNotEmpty && !path.startsWith('/')) path = '/$path';
  var host = h.s('host').trim();
  if (host.contains(':') && !host.startsWith('[')) host = '[$host]';
  return '$proto://$host${port == _webPorts[proto] ? '' : ':$port'}${path.isEmpty ? '/' : path}';
}

/// "https://10.0.0.5:8443/login" typed into the host field → protocol, host, port, path.
Map<String, dynamic>? splitWebUrl(String text) {
  final m = RegExp(r'^(https?)://', caseSensitive: false).firstMatch(text.trim());
  if (m == null) return null;
  final u = Uri.tryParse(text.trim());
  if (u == null || u.host.isEmpty) return null;
  final proto = u.scheme.toLowerCase();
  final path = (u.path == '/' ? '' : u.path) + (u.hasQuery ? '?${u.query}' : '') + (u.hasFragment ? '#${u.fragment}' : '');
  return {'protocol': proto, 'host': u.host, 'port': u.hasPort ? u.port : _webPorts[proto], 'path': path};
}

// Fills the device's own login form (visible password box + the text box before it), without submitting it.
const _fillJs = r'''(function (u, p) {
  var docs = [document];
  document.querySelectorAll('iframe,frame').forEach(function (f) { try { if (f.contentDocument) docs.push(f.contentDocument); } catch (e) {} });
  function vis(e) { return e && !e.disabled && !e.readOnly && e.offsetParent !== null; }
  function set(e, v) { if (!e || v == null || v === '') return; var d = Object.getOwnPropertyDescriptor(Object.getPrototypeOf(e), 'value'); if (d && d.set) d.set.call(e, v); else e.value = v; e.dispatchEvent(new Event('input', { bubbles: true })); e.dispatchEvent(new Event('change', { bubbles: true })); }
  for (var i = 0; i < docs.length; i++) {
    var d = docs[i];
    var pw = Array.prototype.slice.call(d.querySelectorAll('input[type=password]')).filter(vis)[0];
    if (!pw) continue;
    var all = Array.prototype.slice.call((pw.form || d).querySelectorAll('input')).filter(function (e) { return vis(e) && /^(text|email|tel|)$/i.test(e.getAttribute('type') || ''); });
    var before = all.filter(function (e) { return e.compareDocumentPosition(pw) & Node.DOCUMENT_POSITION_FOLLOWING; });
    var user = before[before.length - 1] || all[0];
    set(user, u); set(pw, p);
    return 'ok';
  }
  return 'none';
})''';

Future<void> openWeb(BuildContext context, Item host, Map<String, dynamic> h) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => WebScreen(host: host, h: h)));

class WebScreen extends StatefulWidget {
  const WebScreen({super.key, required this.host, required this.h});
  final Item host;
  final Map<String, dynamic> h;
  @override
  State<WebScreen> createState() => _WebScreenState();
}

class _WebScreenState extends State<WebScreen> {
  final _c = WebViewController();
  late final String _home = webUrlOf(widget.host);
  late Map<String, dynamic> _h = widget.h;
  late String _url = _home;
  int _progress = 0;
  bool _back = false, _fwd = false, _desktop = false, _authTried = false;
  String? _error;
  String _filledFor = '';
  static final Set<String> _badCert = {}; // origins whose self-signed certificate was accepted

  String get _user => '${_h['username'] ?? ''}';
  String get _pass => '${_h['password'] ?? ''}';
  String _origin(String u) { final x = Uri.tryParse(u); return x == null || x.host.isEmpty ? '' : '${x.scheme}://${x.host}:${x.port}'; }

  @override
  void initState() {
    super.initState();
    _setup();
  }

  Future<void> _setup() async {
    await _c.setJavaScriptMode(JavaScriptMode.unrestricted);
    await _c.enableZoom(true);
    final p = _c.platform;
    if (p is AndroidWebViewController) {
      await p.setMixedContentMode(MixedContentMode.alwaysAllow);
      await p.setMediaPlaybackRequiresUserGesture(false); // camera live views
    }
    await _c.setNavigationDelegate(NavigationDelegate(
      onProgress: (v) { if (mounted) setState(() => _progress = v); },
      onPageStarted: (u) { if (mounted) setState(() { _url = u; _error = null; }); },
      onPageFinished: (u) async {
        if (!mounted) return;
        _url = u;
        _back = await _c.canGoBack();
        _fwd = await _c.canGoForward();
        if (mounted) setState(() => _progress = 100);
        if (_filledFor != u && (_user.isNotEmpty || _pass.isNotEmpty)) {
          _filledFor = u;
          Future.delayed(const Duration(milliseconds: 400), () => _fill(false));
        }
      },
      onUrlChange: (c) { if (c.url != null && mounted) setState(() => _url = c.url!); },
      onSslAuthError: (e) {
        _badCert.add(_origin(_url));
        if (mounted) setState(() {});
        e.proceed();
      },
      onHttpAuthRequest: (req) async {
        if (!_authTried && _user.isNotEmpty) {
          _authTried = true;
          return req.onProceed(WebViewCredential(user: _user, password: _pass));
        }
        final fix = await askCredentials(widget.host, {..._h});
        if (fix == null) return req.onCancel();
        _h = {..._h, ...fix};
        req.onProceed(WebViewCredential(user: _user, password: _pass));
      },
      onWebResourceError: (e) {
        if (e.isForMainFrame == false || e.errorType == WebResourceErrorType.unknown && e.errorCode == -3) return;
        if (!mounted) return;
        setState(() { _error = '${e.description} (${e.errorCode})'; _progress = 100; });
      },
    ));
    await _c.loadRequest(Uri.parse(_home));
  }

  Future<void> _fill(bool manual) async {
    if (_user.isEmpty && _pass.isEmpty) { if (manual) _toast(tr('Bu host üçün login və parol yazılmayıb')); return; }
    try {
      final r = await _c.runJavaScriptReturningResult('$_fillJs(${jsonEncode(_user)}, ${jsonEncode(_pass)})');
      if (manual) _toast('$r'.contains('ok') ? tr('Giriş məlumatları dolduruldu') : tr('Səhifədə parol sahəsi tapılmadı'));
    } catch (_) { if (manual) _toast(tr('Səhifədə parol sahəsi tapılmadı')); }
  }

  void _toast(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m), duration: const Duration(seconds: 2)));

  Future<void> _setDesktop(bool v) async {
    _desktop = v;
    final p = _c.platform;
    await _c.setUserAgent(v ? 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36' : null);
    if (p is AndroidWebViewController) await p.setUseWideViewPort(v);
    await _c.reload();
    if (mounted) setState(() {});
  }

  String _hint(String d) {
    if (d.contains('REFUSED')) return tr('Cihaz bu portda cavab vermir. Port və ya HTTP/HTTPS seçimini yoxlayın.');
    if (RegExp('TIMED_OUT|UNREACHABLE|HOST_LOOKUP|TIMEOUT').hasMatch(d)) return tr('Cihaza çatmaq olmur. Şəbəkəni (VPN, VLAN) yoxlayın.');
    if (RegExp('SSL|CIPHER|VERSION').hasMatch(d)) return tr('Cihaz köhnə TLS (1.0/1.1) və ya köhnə şifrələmə işlədir, bunu daxili brauzer dəstəkləmir. Mümkünsə cihazın proqram təminatını yeniləyin və ya HTTP ilə yoxlayın.');
    return '';
  }

  @override
  Widget build(BuildContext context) {
    final https = _url.startsWith('https:');
    final bad = _badCert.contains(_origin(_url));
    return PopScope(
      canPop: !_back,
      onPopInvokedWithResult: (did, _) { if (!did) _c.goBack(); },
      child: Scaffold(
        appBar: AppBar(
          titleSpacing: 0,
          title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(widget.host.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            Row(children: [
              Tooltip(
                message: !https ? tr('Şifrələnməmiş əlaqə (HTTP)') : bad ? tr('Cihazın sertifikatı etibarlı deyil (öz-özünə imzalı). Yalnız öz şəbəkənizdəki cihazlarda davam edin.') : tr('Şifrəli əlaqə (HTTPS)'),
                child: Icon(https && !bad ? Icons.lock_outline : Icons.lock_open, size: 13, color: !https ? Colors.grey : bad ? Colors.redAccent : const Color(0xFF3FB97A)),
              ),
              const SizedBox(width: 4),
              Expanded(child: Text(_url, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Colors.grey))),
            ]),
          ]),
          actions: [
            IconButton(icon: const Icon(Icons.arrow_back), tooltip: tr('Geri'), onPressed: _back ? () => _c.goBack() : null),
            IconButton(icon: const Icon(Icons.arrow_forward), tooltip: tr('İrəli'), onPressed: _fwd ? () => _c.goForward() : null),
            IconButton(icon: Icon(_progress < 100 ? Icons.close : Icons.refresh), tooltip: _progress < 100 ? tr('Dayandır') : tr('Yenilə'),
                onPressed: () => _progress < 100 ? _c.runJavaScript('window.stop()') : _c.reload()),
            PopupMenuButton<String>(
              onSelected: (v) async {
                switch (v) {
                  case 'home': _c.loadRequest(Uri.parse(_home));
                  case 'fill': _fill(true);
                  case 'pass':
                    if (_pass.isEmpty) return _toast(tr('Parol yoxdur'));
                    await Clipboard.setData(ClipboardData(text: _pass));
                    _toast(tr('Parol kopyalandı'));
                  case 'url':
                    await Clipboard.setData(ClipboardData(text: _url));
                    _toast(tr('Kopyalandı'));
                  case 'desk': _setDesktop(!_desktop);
                  case 'close': if (context.mounted) Navigator.of(context).pop();
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(value: 'home', child: ListTile(leading: const Icon(Icons.home_outlined), title: Text(tr('Əsas səhifə')))),
                PopupMenuItem(value: 'fill', child: ListTile(leading: const Icon(Icons.password), title: Text(tr('Login və parolu səhifəyə doldur')))),
                PopupMenuItem(value: 'pass', child: ListTile(leading: const Icon(Icons.copy), title: Text(tr('Parolu kopyala')))),
                PopupMenuItem(value: 'url', child: ListTile(leading: const Icon(Icons.link), title: Text(tr('Ünvanı kopyala')))),
                CheckedPopupMenuItem(value: 'desk', checked: _desktop, child: Text(tr('Kompüter görünüşü'))),
                PopupMenuItem(value: 'close', child: ListTile(leading: const Icon(Icons.close), title: Text(tr('Bağla')))),
              ],
            ),
          ],
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(2),
            child: _progress < 100 ? LinearProgressIndicator(value: _progress / 100, minHeight: 2) : const SizedBox(height: 2),
          ),
        ),
        body: Stack(children: [
          WebViewWidget(controller: _c),
          if (_error != null)
            Positioned.fill(
              child: Container(
                color: const Color(0xF00B0D10),
                padding: const EdgeInsets.all(28),
                alignment: Alignment.center,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.wifi_off, size: 40, color: Colors.redAccent),
                  const SizedBox(height: 12),
                  Text(tr('Səhifə açılmadı: $_url'), textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.grey, fontSize: 13)),
                  if (_hint(_error!).isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_hint(_error!), textAlign: TextAlign.center)),
                  const SizedBox(height: 16),
                  Wrap(spacing: 8, children: [
                    FilledButton(onPressed: () { setState(() => _error = null); _c.reload(); }, child: Text(tr('Yenidən cəhd et'))),
                    OutlinedButton(onPressed: () { setState(() => _error = null); _c.loadRequest(Uri.parse(_home)); }, child: Text(tr('Əsas səhifə'))),
                  ]),
                ]),
              ),
            ),
        ]),
      ),
    );
  }
}
