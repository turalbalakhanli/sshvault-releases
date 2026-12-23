import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:cryptography/cryptography.dart';
import 'package:dartssh2/dartssh2.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'main.dart' show navKey;
import 'prefs.dart';
import 'sync.dart';
import 'i18n.dart';

String hostTitle(Map<String, dynamic> h) => (h['label'] ?? '').toString().isNotEmpty ? h['label'] : (h['host'] ?? '').toString();
int hostPort(Map<String, dynamic> h) => h['port'] is num ? (h['port'] as num).toInt() : int.tryParse('${h['port']}') ?? 22;

/// Opens an authenticated SSH connection for resolved host data (see VaultStore.resolve).
Future<SSHClient> connectClient(Map<String, dynamic> h) async {
  final host = '${h['host']}'.trim(), port = hostPort(h), user = '${h['username'] ?? 'root'}';
  final pw = '${h['password'] ?? ''}', pk = '${h['privateKey'] ?? ''}', pass = '${h['passphrase'] ?? ''}';
  final socket = await SSHSocket.connect(host, port, timeout: const Duration(seconds: 15));
  final c = SSHClient(
    socket,
    username: user,
    onPasswordRequest: () => pw,
    onUserInfoRequest: (req) => req.prompts.map((_) => pw).toList(),
    identities: pk.trim().isNotEmpty ? identitiesFor(pk, pass, '${h['certificate'] ?? ''}') : null,
    onVerifyHostKey: (type, fp) => KnownHosts.verify(host, port, type, fp),
    keepAliveInterval: AppPrefs.instance.keepalive > 0 ? Duration(seconds: AppPrefs.instance.keepalive) : null,
    algorithms: AppPrefs.instance.pqKex ? legacyAlgorithms : classicAlgorithms,
  );
  try {
    await c.authenticated;
  } catch (e) {
    c.close();
    rethrow;
  }
  return c;
}

/// Private key identities; with an OpenSSH certificate the key is offered as "<algo>-cert-v01@openssh.com".
List<SSHIdentity> identitiesFor(String pem, String pass, String cert) {
  final keys = SSHKeyPair.fromPem(pem, pass.isEmpty ? null : pass);
  final parts = cert.trim().split(RegExp(r'\s+'));
  if (parts.length < 2 || !parts[0].endsWith('-cert-v01@openssh.com')) return keys;
  final blob = base64Decode(parts[1]);
  return [for (final k in keys) _CertIdentity(k, blob), ...keys];
}

class _CertBlob implements SSHHostKey {
  final Uint8List blob;
  _CertBlob(this.blob);
  @override
  Uint8List encode() => blob;
}

class _CertIdentity extends SSHIdentity {
  final SSHKeyPair key;
  final Uint8List blob;
  _CertIdentity(this.key, this.blob);
  @override
  String get type => key.type == 'ssh-rsa' ? 'ssh-rsa-cert-v01@openssh.com' : '${key.type}-cert-v01@openssh.com';
  @override
  SSHHostKey toPublicKey() => _CertBlob(blob);
  @override
  FutureOr<SSHSignature> sign(Uint8List data) => key.sign(data);
}

// ---------- known hosts (per device, in secure storage) ----------
class KnownHost {
  final String host, fingerprint, type;
  final int added;
  KnownHost(this.host, this.fingerprint, this.type, this.added);
}

class KnownHosts {
  static Future<List<KnownHost>> list() async {
    final all = await storage.readAll();
    final out = <KnownHost>[];
    all.forEach((k, v) {
      if (!k.startsWith('kh:')) return;
      try {
        final j = jsonDecode(v) as Map;
        out.add(KnownHost(k.substring(3), '${j['fp']}', '${j['type'] ?? ''}', (j['added'] as num?)?.toInt() ?? 0));
      } catch (_) {
        out.add(KnownHost(k.substring(3), v, '', 0)); // stored by v1.0/1.1 as the bare fingerprint
      }
    });
    out.sort((a, b) => a.host.compareTo(b.host));
    return out;
  }

  static Future<void> remove(String host) => storage.delete(key: 'kh:$host');

  static Future<bool> verify(String host, int port, String type, Uint8List fp) async {
    final id = 'kh:[$host]:$port';
    final f = fp.map((x) => x.toRadixString(16).padLeft(2, '0')).join(':');
    final raw = await storage.read(key: id);
    String? known = raw;
    if (raw != null && raw.startsWith('{')) { try { known = (jsonDecode(raw) as Map)['fp']; } catch (_) {} }
    if (known == f) return true;
    final ctx = navKey.currentContext;
    if (ctx == null) return false;
    final ok = await showDialog<bool>(
      context: ctx,
      barrierDismissible: false,
      builder: (d) => AlertDialog(
        title: Text(known != null ? tr('⚠ Host açarı dəyişib!') : tr('Yeni host')),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(known != null ? tr('Serverin açarı əvvəlkindən fərqlidir. Bu, hücum əlaməti ola bilər.') : tr('$host serverinə ilk dəfə qoşulursunuz. Barmaq izini yoxlayın:')),
          const SizedBox(height: 10),
          SelectableText('$type\n$f', style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: Text(tr('Rədd et'))), TextButton(onPressed: () => Navigator.pop(d, true), child: Text(tr('Qəbul et')))],
      ),
    );
    if (ok == true) await storage.write(key: id, value: jsonEncode({'fp': f, 'type': type, 'added': DateTime.now().millisecondsSinceEpoch}));
    return ok == true;
  }
}

// ---------- connection log (synced through the vault) ----------
class Logs {
  static String? _ip;
  static Future<String> _publicIp() async {
    if (_ip != null) return _ip!;
    try {
      final c = HttpClient()..connectionTimeout = const Duration(seconds: 5);
      final r = await (await c.getUrl(Uri.parse('https://api.ipify.org'))).close();
      _ip = (await r.transform(utf8.decoder).join()).trim();
    } catch (_) { _ip = ''; }
    return _ip!;
  }

  /// Records the start of a session; returns the log id for [end].
  static Future<String> start(String kind, String title, {String hostId = '', String user = '', String detail = '', String error = ''}) async {
    final st = VaultStore.instance;
    if (st == null) return '';
    final now = DateTime.now().millisecondsSinceEpoch;
    return st.save('logs', Item('', {'start': now, 'end': error.isEmpty ? 0 : now, 'kind': kind, 'title': title, 'hostId': hostId, 'user': user, 'detail': detail, 'error': error,
      'email': FirebaseAuth.instance.currentUser?.email ?? '', 'ip': await _publicIp(), 'device': Platform.isIOS ? 'iPhone' : 'Android', 'os': Platform.isIOS ? 'iOS' : 'Android', 'saved': false}));
  }

  static void end(String id) {
    final st = VaultStore.instance;
    final old = id.isEmpty ? null : st?.byId('logs', id);
    if (old == null) return;
    st!.save('logs', Item(id, {'end': DateTime.now().millisecondsSinceEpoch}));
  }
}

// ---------- port forwarding ----------
class _Fwd {
  final SSHClient client;
  ServerSocket? server;
  SSHRemoteForward? remote;
  SSHDynamicForward? dynamic;
  final sockets = <Socket>[];
  String logId = '';
  _Fwd(this.client);
}

void _pipe(Socket s, SSHForwardChannel ch) {
  ch.stream.listen(s.add, onDone: () => s.destroy(), onError: (_) => s.destroy());
  s.listen(ch.sink.add, onDone: () => ch.sink.close(), onError: (_) => ch.destroy());
}

class Forwards extends ChangeNotifier {
  static final instance = Forwards();
  final _active = <String, _Fwd>{};
  bool isOn(String id) => _active.containsKey(id);

  Future<String?> start(Item rule, Map<String, dynamic> host) async {
    if (isOn(rule.id)) return null;
    try {
      final c = await connectClient(host);
      final f = _Fwd(c);
      final type = rule.s('type'), bindHost = rule.s('bindHost').isEmpty ? '127.0.0.1' : rule.s('bindHost'), bindPort = rule.i('bindPort');
      if (type == 'dynamic') {
        f.dynamic = await c.forwardDynamic(bindHost: bindHost, bindPort: bindPort);
      } else if (type == 'remote') {
        f.remote = await c.forwardRemote(host: bindHost, port: bindPort);
        if (f.remote == null) throw Exception(tr('Server uzaq portu açmağa icazə vermədi'));
        f.remote!.connections.listen((ch) async {
          try { final s = await Socket.connect(rule.s('destHost'), rule.i('destPort')); f.sockets.add(s); _pipe(s, ch); } catch (_) { ch.destroy(); }
        });
      } else {
        f.server = await ServerSocket.bind(bindHost, bindPort);
        f.server!.listen((s) async {
          f.sockets.add(s);
          try { _pipe(s, await c.forwardLocal(rule.s('destHost'), rule.i('destPort'))); } catch (_) { s.destroy(); }
        });
      }
      c.done.then((_) => stop(rule.id), onError: (_) => stop(rule.id));
      _active[rule.id] = f;
      f.logId = await Logs.start('forward', rule.s('label').isEmpty ? '$bindPort' : rule.s('label'), hostId: rule.s('hostId'), detail: '$type $bindPort → ${rule.s('destHost')}:${rule.s('destPort')}');
      notifyListeners();
      return null;
    } catch (e) {
      return '$e';
    }
  }

  void stop(String id) {
    final f = _active.remove(id);
    if (f == null) return;
    Logs.end(f.logId);
    try { f.server?.close(); f.remote?.close(); f.dynamic?.close(); for (final s in f.sockets) { s.destroy(); } f.client.close(); } catch (_) {}
    notifyListeners();
  }
}

// ---------- keys ----------
/// Generates an Ed25519 key in OpenSSH format. Returns (privatePem, publicLine).
Future<(String, String)> generateEd25519(String comment) async {
  final kp = await Ed25519().newKeyPair();
  final seed = Uint8List.fromList(await kp.extractPrivateKeyBytes());
  final pub = Uint8List.fromList((await kp.extractPublicKey()).bytes);
  final pair = OpenSSHEd25519KeyPair(pub, Uint8List.fromList([...seed, ...pub]), comment);
  return (pair.toPem(), '${pair.type} ${base64Encode(pair.toPublicKey().encode())} $comment');
}

/// Public key line (authorized_keys format) of a private key.
String publicKeyOf(String pem, String passphrase, [String comment = '']) {
  final k = SSHKeyPair.fromPem(pem, passphrase.isEmpty ? null : passphrase).first;
  return '${k.type} ${base64Encode(k.toPublicKey().encode())}${comment.isNotEmpty ? ' $comment' : ''}';
}

/// The same list without post-quantum key exchange (Settings › SSH).
final classicAlgorithms = SSHAlgorithms(
  kex: [for (final k in legacyAlgorithms.kex) if (k != SSHKexType.mlkem768x25519) k],
  hostkey: legacyAlgorithms.hostkey, cipher: legacyAlgorithms.cipher, mac: legacyAlgorithms.mac,
);

/// Modern algorithms first, then the SHA-1 / CBC ones that older devices
/// (network switches, routers, old OpenSSH) still require.
const legacyAlgorithms = SSHAlgorithms(
  kex: [
    // Fast exchanges first: on network switches (Cisco, Huawei, HP/Aruba…) P-256 and the fixed 2048-bit group14
    // are much quicker than P-521 or group exchange, on the phone and on the switch's CPU.
    SSHKexType.mlkem768x25519, SSHKexType.x25519Rfc, SSHKexType.x25519,
    SSHKexType.nistp256, SSHKexType.nistp384, SSHKexType.nistp521,
    SSHKexType.dh14Sha256, SSHKexType.dh14Sha1,
    SSHKexType.dhGexSha256, SSHKexType.dhGexSha1, SSHKexType.dh1Sha1,
  ],
  hostkey: [
    SSHHostkeyType.ed25519, SSHHostkeyType.rsaSha512, SSHHostkeyType.rsaSha256,
    SSHHostkeyType.ecdsa521, SSHHostkeyType.ecdsa384, SSHHostkeyType.ecdsa256,
    SSHHostkeyType.rsaSha1,
  ],
  cipher: [
    SSHCipherType.chacha20poly1305, SSHCipherType.aes128gcm, SSHCipherType.aes256gcm,
    SSHCipherType.aes128ctr, SSHCipherType.aes192ctr, SSHCipherType.aes256ctr,
    SSHCipherType.aes128cbc, SSHCipherType.aes192cbc, SSHCipherType.aes256cbc,
  ],
  mac: [
    SSHMacType.hmacSha256Etm, SSHMacType.hmacSha512Etm, SSHMacType.hmacSha256,
    SSHMacType.hmacSha512, SSHMacType.hmacSha1, SSHMacType.hmacMd5,
  ],
);
