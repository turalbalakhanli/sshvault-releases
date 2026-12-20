import 'dart:async';
import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cryptography/cryptography.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'crypto.dart' as vc;
import 'i18n.dart';

/// One synced record (host, group, key, snippet or forwarding rule). The data map is kept whole,
/// so fields written by another version of the app are never lost on save.
class Item {
  String id;
  final Map<String, dynamic> d;
  Item(this.id, [Map<String, dynamic>? d]) : d = d ?? {};
  String s(String k) => (d[k] ?? '').toString();
  int i(String k, [int def = 0]) => d[k] is num ? (d[k] as num).toInt() : int.tryParse('${d[k] ?? ''}') ?? def;
  List<String> get tags => (d['tags'] is List) ? (d['tags'] as List).map((e) => '$e').toList() : <String>[];
  String get title => s('label').isNotEmpty ? s('label') : (s('name').isNotEmpty ? s('name') : s('host'));
  Item copy() => Item(id, jsonDecode(jsonEncode(d)) as Map<String, dynamic>);
}

const _verifier = 'sshvault-ok';
const storage = FlutterSecureStorage();
const collections = ['hosts', 'groups', 'keys', 'identities', 'snippets', 'forwards', 'vaults', 'logs', 'history'];
const scoped = ['hosts', 'groups', 'keys', 'identities', 'snippets', 'forwards'];

class Sync {
  static final auth = FirebaseAuth.instance;
  static final db = FirebaseFirestore.instance;
  static bool _gsiReady = false;

  static Future<void> signInGoogle() async {
    final gsi = GoogleSignIn.instance;
    if (!_gsiReady) { await gsi.initialize(); _gsiReady = true; }
    final acc = await gsi.authenticate();
    await auth.signInWithCredential(GoogleAuthProvider.credential(idToken: acc.authentication.idToken));
  }

  static Future<void> signOut(String uid) async {
    await storage.delete(key: 'vaultkey:$uid');
    await auth.signOut();
    try { await GoogleSignIn.instance.signOut(); } catch (_) {}
  }

  static Future<Map<String, dynamic>?> getVault(String uid) async {
    final s = await db.collection('users').doc(uid).get();
    return (s.data()?['vault'] as Map?)?.cast<String, dynamic>();
  }

  static Future<SecretKey> createVault(String uid, String password) async {
    final salt = vc.newSalt();
    final key = await vc.deriveKey(password, salt);
    final verifier = await vc.encryptJson(key, _verifier);
    await db.collection('users').doc(uid).set({'vault': {'v': 1, 'salt': salt, 'iter': vc.kdfIter, 'verifier': verifier}}, SetOptions(merge: true));
    return key;
  }

  static Future<bool> _check(Map<String, dynamic> vault, SecretKey key) async {
    try { return await vc.decryptJson(key, vault['verifier']) == _verifier; } catch (_) { return false; }
  }

  static Future<SecretKey?> unlock(Map<String, dynamic> vault, String password) async {
    final key = await vc.deriveKey(password, vault['salt'], (vault['iter'] as num?)?.toInt() ?? vc.kdfIter);
    return await _check(vault, key) ? key : null;
  }

  static Future<void> rememberKey(String uid, SecretKey? key) async {
    if (key == null) return storage.delete(key: 'vaultkey:$uid');
    await storage.write(key: 'vaultkey:$uid', value: base64Encode(await key.extractBytes()));
  }

  static Future<SecretKey?> savedKey(String uid, Map<String, dynamic> vault) async {
    final s = await storage.read(key: 'vaultkey:$uid');
    if (s == null) return null;
    final key = SecretKey(base64Decode(s));
    return await _check(vault, key) ? key : null;
  }

  static CollectionReference<Map<String, dynamic>> _col(String uid, String col) => db.collection('users').doc(uid).collection(col);

  /// Why the server last refused a change or a listen (e.g. the free plan's daily limit); the app shows it.
  static final lastError = ValueNotifier<String?>(null);
  static void reportError(Object e) {
    final s = '$e';
    lastError.value = s.contains('resource-exhausted') || s.contains('RESOURCE_EXHAUSTED')
        ? tr('Firebase-in pulsuz gündəlik limiti dolub: dəyişikliklər serverə yazılmır. Limit hər gün Bakı vaxtı ilə 12:00-da sıfırlanır.')
        : s.contains('permission-denied') ? tr('Server bu dəyişikliyi qəbul etmədi (icazə yoxdur). Proqramı yeniləyin.') : tr('Sinxronizasiya xətası: $s');
  }

  // Logs and history grow without end: only the newest are kept in sync.
  static const _limited = {'logs': 300, 'history': 500};

  static Stream<(List<Item>, bool)> watch(String uid, SecretKey key, String col) {
    final Query<Map<String, dynamic>> q = _limited.containsKey(col) ? _col(uid, col).orderBy('updatedAt', descending: true).limit(_limited[col]!) : _col(uid, col);
    return q.snapshots(includeMetadataChanges: true).handleError((Object e) => reportError(e)).asyncMap((snap) async {
      final items = <Item>[];
      for (final d in snap.docs) {
        final v = d.data();
        if (v['deleted'] == true || v['data'] == null) continue;
        try { items.add(Item(d.id, {...(await vc.decryptJson(key, v['data']) as Map).cast<String, dynamic>(), '_ts': (v['updatedAt'] as Timestamp?)?.millisecondsSinceEpoch ?? DateTime.now().millisecondsSinceEpoch})); } catch (_) {}
      }
      items.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
      return (items, !snap.metadata.isFromCache);
    });
  }

  /// Saves (encrypting on the device) and returns the id. Not awaited: offline writes are queued.
  static Future<String> save(String uid, SecretKey key, String col, Item it) async {
    final ref = it.id.isEmpty ? _col(uid, col).doc() : _col(uid, col).doc(it.id);
    final data = Map<String, dynamic>.from(it.d)..remove('id')..remove('_ts');
    unawaited(ref.set({'data': await vc.encryptJson(key, data), 'deleted': false, 'updatedAt': FieldValue.serverTimestamp()}).catchError((Object e) => reportError(e)));
    return ref.id;
  }

  static void delete(String uid, String col, String id) {
    unawaited(_col(uid, col).doc(id).set({'data': null, 'deleted': true, 'updatedAt': FieldValue.serverTimestamp()}).catchError((Object e) => reportError(e)));
  }
}

/// Live copy of the whole vault for the signed-in user.
class VaultStore extends ChangeNotifier {
  static VaultStore? instance;
  final String uid;
  final SecretKey key;
  final Map<String, List<Item>> all = {for (final c in collections) c: <Item>[]};
  final Map<String, List<Item>> items = {for (final c in collections) c: <Item>[]};
  String vaultId = '';
  bool online = false;
  final _subs = <StreamSubscription>[];

  VaultStore(this.uid, this.key) {
    instance = this;
    for (final c in collections) {
      _subs.add(Sync.watch(uid, key, c).listen((r) {
        final l = r.$1;
        if (c == 'logs' || c == 'history') l.sort((a, b) => (b.i('start') + b.i('time')).compareTo(a.i('start') + a.i('time')));
        all[c] = l;
        apply();
        online = r.$2;
        notifyListeners();
      }));
    }
    storage.read(key: 'vaultId:$uid').then((v) { vaultId = v ?? ''; apply(); notifyListeners(); });
  }

  void apply() {
    if (vaultId.isNotEmpty && all['vaults']!.isNotEmpty && !all['vaults']!.any((v) => v.id == vaultId)) vaultId = '';
    for (final c in collections) {
      items[c] = scoped.contains(c) ? all[c]!.where((x) => x.s('vault') == vaultId).toList() : all[c]!;
    }
  }

  void switchVault(String id) { vaultId = id; storage.write(key: 'vaultId:$uid', value: id); apply(); notifyListeners(); }
  String vaultName(String id) => id.isEmpty ? tr('Şəxsi') : (byId('vaults', id)?.s('name') ?? tr('Seyf'));
  List<Item> get vaults => items['vaults']!;
  List<Item> get logs => items['logs']!;
  List<Item> get history => items['history']!;

  /// For tests: no cloud subscription.
  VaultStore.offline(this.uid, this.key) { instance = this; }

  List<Item> get hosts => items['hosts']!;
  List<Item> get groups => items['groups']!;
  List<Item> get keys => items['keys']!;
  List<Item> get identities => items['identities']!;
  List<Item> get snippets => items['snippets']!;
  List<Item> get forwards => items['forwards']!;

  List<String> groupNames() {
    final s = <String>{for (final g in groups.where((g) => g.s('kind').isEmpty)) g.s('name'), for (final h in hosts) h.s('group').trim()}..remove('');
    return s.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  List<String> snippetPackages() {
    final s = <String>{for (final g in groups.where((g) => g.s('kind') == 'snippet')) g.s('name'), for (final x in snippets) x.s('package').trim()}..remove('');
    return s.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  Item? byId(String col, String id) { for (final x in all[col]!) { if (x.id == id) return x; } return null; }

  /// Merges with the stored record (keeps fields from other app versions); new records join the active vault.
  Future<String> save(String col, Item it) {
    final old = it.id.isEmpty ? null : byId(col, it.id);
    final d = <String, dynamic>{if (old != null) ...old.d, if (old == null && scoped.contains(col)) 'vault': vaultId, if (old == null && col == 'hosts') 'created': DateTime.now().millisecondsSinceEpoch, ...it.d};
    return Sync.save(uid, key, col, Item(it.id, d));
  }
  void delete(String col, String id) => Sync.delete(uid, col, id);

  /// Host data with the keychain key filled in (hosts may reference a key by keyId).
  Map<String, dynamic> resolve(Item host) {
    final r = Map<String, dynamic>.from(host.d);
    if (host.s('authType') == 'identity' && host.s('identityId').isNotEmpty) {
      // a Keychain identity supplies login, password and/or key
      final idn = byId('identities', host.s('identityId'));
      if (idn != null) {
        if (idn.s('username').isNotEmpty) r['username'] = idn.s('username');
        r['password'] = idn.s('password');
        final k = idn.s('keyId').isEmpty ? null : byId('keys', idn.s('keyId'));
        r['privateKey'] = k?.s('privateKey') ?? ''; r['passphrase'] = k?.s('passphrase') ?? ''; r['certificate'] = k?.s('certificate') ?? '';
      }
      return r;
    }
    if (host.s('authType') == 'key' && host.s('keyId').isNotEmpty) {
      final k = byId('keys', host.s('keyId'));
      if (k != null) { r['privateKey'] = k.s('privateKey'); r['passphrase'] = k.s('passphrase'); r['certificate'] = k.s('certificate'); }
    }
    if (host.s('authType') == 'password') r['privateKey'] = '';
    return r;
  }

  @override
  void dispose() {
    for (final s in _subs) { s.cancel(); }
    if (instance == this) instance = null;
    super.dispose();
  }
}
