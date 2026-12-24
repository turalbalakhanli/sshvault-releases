// Local RDCleanPath proxy + page server for the embedded RDP view (IronRDP WebAssembly in a WebView).
// The page asks for the RDP server over a WebSocket (DER RDCleanPath PDU); we open TCP, relay the
// X.224 handshake, do TLS, answer with the server's X.224 confirm + certificate, then pipe bytes.
// Pure dart:io so it can be tested without Flutter.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'i18n.dart';

const _version = 3390;

// ---------------- minimal DER ----------------
List<int> _len(int n) {
  if (n < 0x80) return [n];
  final b = <int>[];
  while (n > 0) { b.insert(0, n & 0xff); n >>= 8; }
  return [0x80 | b.length, ...b];
}
List<int> _tlv(int tag, List<int> body) => [tag, ..._len(body.length), ...body];
List<int> _int(int n) {
  final b = <int>[];
  do { b.insert(0, n & 0xff); n >>= 8; } while (n > 0);
  if (b[0] & 0x80 != 0) b.insert(0, 0);
  return _tlv(0x02, b);
}
List<int> _str(String s) => _tlv(0x0c, utf8.encode(s));
List<int> _oct(List<int> b) => _tlv(0x04, b);
List<int> _ctx(int n, List<int> inner) => _tlv(0xa0 | n, inner);

class _Tlv { final int tag, start, end; _Tlv(this.tag, this.start, this.end); }
_Tlv? _read(List<int> b, int off) {
  if (off + 2 > b.length) return null;
  final tag = b[off];
  var len = b[off + 1];
  var p = off + 2;
  if (len & 0x80 != 0) {
    final nb = len & 0x7f;
    if (nb > 4 || p + nb > b.length) return null;
    len = 0;
    for (var i = 0; i < nb; i++) { len = len * 256 + b[p + i]; }
    p += nb;
  }
  if (p + len > b.length) return null;
  return _Tlv(tag, p, p + len);
}

/// Length of the complete DER PDU at the start of [b], or 0 if incomplete.
int pduLength(List<int> b) => _read(b, 0)?.end ?? 0;

class CleanPathRequest { int? version; String? destination, proxyAuth, pcb; Uint8List? x224; }

CleanPathRequest decodeRequest(List<int> b) {
  final seq = _read(b, 0);
  if (seq == null || seq.tag != 0x30) throw const FormatException('bad RDCleanPath PDU');
  final out = CleanPathRequest();
  var p = seq.start;
  while (p < seq.end) {
    final f = _read(b, p);
    if (f == null) throw const FormatException('truncated');
    final inner = _read(b, f.start)!;
    final v = b.sublist(inner.start, inner.end);
    switch (f.tag & 0x1f) {
      case 0: out.version = v.fold<int>(0, (a, x) => a * 256 + x);
      case 2: out.destination = utf8.decode(v);
      case 3: out.proxyAuth = utf8.decode(v);
      case 5: out.pcb = utf8.decode(v);
      case 6: out.x224 = Uint8List.fromList(v);
    }
    p = f.end;
  }
  return out;
}

Uint8List encodeResponse(String serverAddr, List<int> x224, List<List<int>> chain) => Uint8List.fromList(_tlv(0x30, [
      ..._ctx(0, _int(_version)),
      ..._ctx(6, _oct(x224)),
      ..._ctx(7, _tlv(0x30, [for (final c in chain) ..._oct(c)])),
      ..._ctx(9, _str(serverAddr)),
    ]));

Uint8List encodeError({int code = 1, int? wsa, List<int>? x224}) => Uint8List.fromList(_tlv(0x30, [
      ..._ctx(0, _int(_version)),
      ..._ctx(1, _tlv(0x30, [..._ctx(0, _int(code)), if (wsa != null) ..._ctx(2, _int(wsa))])),
      if (x224 != null) ..._ctx(6, _oct(x224)),
    ]));

({String host, int port}) parseDest(String d) {
  d = d.trim().replaceFirst('tcp://', '');
  var m = RegExp(r'^\[([^\]]+)\](?::(\d+))?$').firstMatch(d);
  if (m != null) return (host: m[1]!, port: int.tryParse(m[2] ?? '') ?? 3389);
  m = RegExp(r'^([^:]+)(?::(\d+))?$').firstMatch(d);
  if (m != null) return (host: m[1]!, port: int.tryParse(m[2] ?? '') ?? 3389);
  return (host: d, port: 3389);
}

/// Buffered writer for raw sockets (write() may accept only part of the data).
class _Writer {
  final RawSocket s;
  final _q = BytesBuilder(copy: false);
  _Writer(this.s);
  void add(List<int> d) { _q.add(d); flush(); }
  void flush() {
    if (_q.isEmpty) return;
    final b = _q.takeBytes();
    var n = 0;
    try { n = s.write(b); } catch (_) { return; }
    if (n < b.length) { _q.add(b.sublist(n)); s.writeEventsEnabled = true; }
  }
}

class RdpProxy {
  RdpProxy(this.asset);
  /// Loads a page file by name (index.html, rdpview.js).
  final Future<List<int>> Function(String name) asset;
  HttpServer? _srv;
  final _tokens = <String>{};
  final _rnd = Random.secure();
  void Function(String msg) log = (m) {};
  /// Optional platform TLS (Android): connect + X.224 + TLS natively; returns
  /// {port, confirm, chain, serverAddr} with a plaintext bridge on 127.0.0.1:port, or {error, detail}.
  Future<Map?> Function(String host, int port, List<int>? pcb, List<int> x224)? nativeTls;
  /// Details of the last failure, for the error screen.
  String lastError = '';

  int get port => _srv!.port;
  String get wsUrl => 'ws://127.0.0.1:${_srv!.port}/ws';
  String get pageUrl => 'http://127.0.0.1:${_srv!.port}/index.html';

  String token() {
    final t = List.generate(24, (_) => _rnd.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    _tokens.add(t);
    Timer(const Duration(minutes: 2), () => _tokens.remove(t));
    return t;
  }

  Future<void> start() async {
    if (_srv != null) return;
    final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _srv = srv;
    srv.listen((req) async {
      try {
        if (WebSocketTransformer.isUpgradeRequest(req)) {
          final ws = await WebSocketTransformer.upgrade(req);
          _session(ws);
          return;
        }
        final name = req.uri.path.replaceFirst('/', '');
        if (name != 'index.html' && name != 'rdpview.js') { req.response.statusCode = 404; await req.response.close(); return; }
        final data = await asset(name);
        req.response.headers.contentType = name.endsWith('.js') ? ContentType('application', 'javascript', charset: 'utf-8') : ContentType.html;
        req.response.headers.set('Cache-Control', 'no-store');
        req.response.add(data);
        await req.response.close();
      } catch (e) {
        log('http error $e');
        try { req.response.statusCode = 500; await req.response.close(); } catch (_) {}
      }
    });
  }

  Future<void> stop() async { await _srv?.close(force: true); _srv = null; }

  void _session(WebSocket ws) {
    final buf = BytesBuilder();
    var started = false;
    final ctl = StreamController<List<int>>();
    ws.listen((d) {
      if (started) { ctl.add(d is String ? utf8.encode(d) : d as List<int>); return; }
      buf.add(d is String ? utf8.encode(d) : d as List<int>);
      final b = buf.toBytes();
      final n = pduLength(b);
      if (n == 0) return;
      started = true;
      CleanPathRequest req;
      try { req = decodeRequest(b.sublist(0, n)); } catch (e) { ws.add(encodeError()); ws.close(); return; }
      if (req.proxyAuth == null || !_tokens.remove(req.proxyAuth)) { log('bad token'); ws.add(encodeError()); ws.close(); return; }
      _handle(ws, req, ctl.stream).catchError((Object e) {
        log('proxy error $e');
        try { ws.add(encodeError()); ws.close(); } catch (_) {}
      });
    }, onDone: () => ctl.close(), onError: (_) => ctl.close());
  }

  Future<void> _handle(WebSocket ws, CleanPathRequest req, Stream<List<int>> fromClient) async {
    if (req.destination == null || req.x224 == null) throw const FormatException('incomplete request');
    final d = parseDest(req.destination!);
    lastError = '';
    if (nativeTls != null) return _handleNative(ws, req, d, fromClient);
    RawSocket raw;
    try {
      raw = await RawSocket.connect(d.host, d.port, timeout: const Duration(seconds: 15));
    } on SocketException catch (e) {
      log('connect failed $e');
      final dns = e.message.contains('lookup') || (e.osError?.message ?? '').contains('No address');
      ws.add(dns ? encodeError(code: 104) : encodeError(code: 103, wsa: 10061));
      await ws.close();
      return;
    }
    raw.setOption(SocketOption.tcpNoDelay, true);
    final serverAddr = '${raw.remoteAddress.address}:${raw.remotePort}';
    final acc = BytesBuilder();
    final cc = Completer<Uint8List>();
    final w = _Writer(raw);
    late StreamSubscription<RawSocketEvent> rsub;
    rsub = raw.listen((ev) {
      if (ev == RawSocketEvent.read) {
        final data = raw.read();
        if (data != null) acc.add(data);
        final b = acc.toBytes();
        if (b.length >= 4 && !cc.isCompleted) {
          if (b[0] != 3) { cc.completeError(const FormatException('not TPKT')); return; }
          final len = (b[2] << 8) | b[3];
          if (b.length >= len) cc.complete(b);
        }
      } else if (ev == RawSocketEvent.write) {
        w.flush();
      } else if (ev == RawSocketEvent.readClosed && !cc.isCompleted) {
        cc.completeError(const SocketException('server closed the connection'));
      }
    });
    if (req.pcb != null && req.pcb!.isNotEmpty) w.add(utf8.encode(req.pcb!));
    w.add(req.x224!);
    final all = await cc.future.timeout(const Duration(seconds: 15));
    final len = (all[2] << 8) | all[3];
    final confirm = all.sublist(0, len);
    // RDP_NEG_FAILURE
    if (confirm.length >= 19 && confirm[11] == 3) { ws.add(encodeError(code: 2, x224: confirm)); raw.close(); await ws.close(); return; }
    final proto = confirm.length >= 19 && confirm[11] == 2 ? confirm[15] | (confirm[16] << 8) : 0;
    if (proto == 0) { lastError = tr('Server yalnız köhnə "RDP Security" rejimini qəbul edir (TLS/NLA söndürülüb)'); ws.add(encodeError(code: 0x4001)); raw.close(); await ws.close(); return; }
    RawSecureSocket sec;
    try {
      sec = await RawSecureSocket.secure(raw, subscription: rsub, host: d.host, onBadCertificate: (_) => true);
    } catch (e) {
      log('tls failed $e');
      lastError = '$e';
      ws.add(encodeError(code: 105)); raw.close(); await ws.close();
      return;
    }
    final cert = sec.peerCertificate;
    ws.add(encodeResponse(serverAddr, confirm, [if (cert != null) cert.der]));
    final sw = _Writer(sec);
    var closed = false;
    void shut() { if (closed) return; closed = true; try { sec.close(); } catch (_) {} ws.close(); }
    sec.listen((ev) {
      if (ev == RawSocketEvent.read) {
        final data = sec.read();
        if (data != null && data.isNotEmpty) ws.add(data);
      } else if (ev == RawSocketEvent.write) {
        sw.flush();
      } else if (ev == RawSocketEvent.readClosed || ev == RawSocketEvent.closed) {
        shut();
      }
    }, onError: (_) => shut(), onDone: shut);
    fromClient.listen(sw.add, onDone: shut, onError: (_) => shut());
    log('connected $serverAddr');
  }

  Future<void> _handleNative(WebSocket ws, CleanPathRequest req, ({String host, int port}) d, Stream<List<int>> fromClient) async {
    final r = await nativeTls!(d.host, d.port, req.pcb == null || req.pcb!.isEmpty ? null : utf8.encode(req.pcb!), req.x224!);
    if (r == null || r['error'] != null) {
      final err = '${r?['error'] ?? 'general'}';
      lastError = '${r?['detail'] ?? ''}';
      log('native $err $lastError');
      ws.add(switch (err) {
        'dns' => encodeError(code: 104),
        'connect' => encodeError(code: 103, wsa: 10061),
        'tls' => encodeError(code: 105),
        'negfail' => encodeError(code: 2, x224: (r?['confirm'] as List?)?.cast<int>()),
        'rdpsec' => encodeError(code: 0x4001),
        _ => encodeError(),
      });
      await ws.close();
      return;
    }
    final local = await Socket.connect(InternetAddress.loopbackIPv4, r['port'] as int);
    local.setOption(SocketOption.tcpNoDelay, true);
    final chain = [for (final c in (r['chain'] as List? ?? const [])) (c as List).cast<int>()];
    ws.add(encodeResponse('${r['serverAddr']}', (r['confirm'] as List).cast<int>(), chain));
    var closed = false;
    void shut() { if (closed) return; closed = true; local.destroy(); ws.close(); }
    local.listen((data) => ws.add(data), onDone: shut, onError: (_) => shut());
    fromClient.listen(local.add, onDone: shut, onError: (_) => shut());
    log('connected ${r['serverAddr']} ${r['protocol']} ${r['cipher']}');
  }
}
