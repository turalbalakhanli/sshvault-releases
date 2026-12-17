import 'dart:async';
import 'dart:io' show Platform;
import 'package:cryptography/cryptography.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:material_ui/material_ui.dart';
import 'prefs.dart';
import 'sync.dart';
import 'update_notify.dart';
import 'updater.dart';
import 'screens.dart';
import 'terminal.dart' show TermPrefs;
import 'i18n.dart';

const acc = Color(0xFF2FBF8F);
const bg = Color(0xFF0F1419);
const panel = Color(0xFF161C23);
const mute = Color(0xFF8A96A3);
final navKey = GlobalKey<NavigatorState>();
final messengerKey = GlobalKey<ScaffoldMessengerState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // iOS: options are given here (Android reads google-services.json)
  await Firebase.initializeApp(options: Platform.isIOS ? const FirebaseOptions(
      apiKey: 'AIzaSyADm-PdeICNAKldVD5XcVlrBZMPGGPzvnk', appId: '1:780832706584:ios:25bce0e929fabdbf2d336d', messagingSenderId: '780832706584',
      projectId: 'sshvault-a60bb', storageBucket: 'sshvault-a60bb.firebasestorage.app',
      iosClientId: '780832706584-cak6jc8ah3e4cjded08su2g74lfc55no.apps.googleusercontent.com', iosBundleId: 'az.sshvault.app') : null);
  FirebaseFirestore.instance.settings = const Settings(persistenceEnabled: true, cacheSizeBytes: Settings.CACHE_SIZE_UNLIMITED);
  await TermPrefs.load();
  await AppPrefs.instance.load();
  Sync.lastError.addListener(() {
    final m = Sync.lastError.value;
    if (m != null) messengerKey.currentState?.showSnackBar(SnackBar(content: Text(m), duration: const Duration(seconds: 10)));
    if (m != null) Future.microtask(() => Sync.lastError.value = null);
  });
  // update notifications: background check every 6 h; tapping the notification opens the update dialog
  if (Platform.isAndroid) initNotifications(askPermission: true, onTap: () { final c = navKey.currentContext; if (c != null) checkForUpdate(c, manual: true); }).catchError((_) {});
  if (Platform.isAndroid) scheduleUpdateChecks().catchError((_) {});
  runApp(const App());
  // check for an update right away, on the sign-in / unlock screen too (not only after login)
  WidgetsBinding.instance.addPostFrameCallback((_) => Future.delayed(const Duration(milliseconds: 800), () {
        final c = navKey.currentContext;
        if (c != null && c.mounted) checkForUpdate(c);
      }));
}

class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'SSH Vault',
        navigatorKey: navKey,
        scaffoldMessengerKey: messengerKey,
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          brightness: Brightness.dark,
          scaffoldBackgroundColor: bg,
          colorScheme: const ColorScheme.dark(primary: acc, secondary: acc, surface: panel),
          appBarTheme: const AppBarTheme(backgroundColor: panel, elevation: 0),
          inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder(), isDense: true),
        ),
        home: const AuthGate(),
      );
}

/// Rebuilds every widget (after the language changes), keeping all state.
void rebuildAll() {
  void walk(Element e) { e.markNeedsBuild(); e.visitChildren(walk); }
  WidgetsBinding.instance.rootElement?.visitChildren(walk);
}

Widget logo() => Row(mainAxisSize: MainAxisSize.min, children: [
      Container(width: 34, height: 34, alignment: Alignment.center, decoration: BoxDecoration(borderRadius: BorderRadius.circular(9), gradient: const LinearGradient(colors: [acc, Color(0xFF2A7FD4)])),
          child: const Text('>_', style: TextStyle(color: Color(0xFF04110C), fontWeight: FontWeight.bold))),
      const SizedBox(width: 10),
      const Text('SSH Vault', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
    ]);

class AuthGate extends StatelessWidget {
  const AuthGate({super.key});
  @override
  Widget build(BuildContext context) => StreamBuilder<User?>(
        stream: FirebaseAuth.instance.authStateChanges(),
        builder: (c, s) {
          if (s.connectionState == ConnectionState.waiting) return const Scaffold(body: Center(child: CircularProgressIndicator()));
          final u = s.data;
          return u == null ? const LoginScreen() : VaultGate(key: ValueKey(u.uid), user: u);
        },
      );
}

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginState();
}

class _LoginState extends State<LoginScreen> {
  String err = '';
  bool busy = false;
  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Spacer(),
              logo(),
              const SizedBox(height: 28),
              Text(tr('Xoş gəlmisiniz'), style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              Text(tr('Hostlarınız bütün cihazlarınızda sinxron olur. Parollar və açarlar cihazda şifrələnir.'), style: TextStyle(color: mute, height: 1.4)),
              const Spacer(),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black87, padding: const EdgeInsets.all(14)),
                  icon: const Text('G', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: Color(0xFF4285F4))),
                  label: Text(busy ? tr('Gözləyin…') : tr('Google ilə daxil ol')),
                  onPressed: busy
                      ? null
                      : () async {
                          setState(() { busy = true; err = ''; });
                          try { await Sync.signInGoogle(); } catch (e) { if (mounted) setState(() => err = tr('Giriş alınmadı: $e')); }
                          if (mounted) setState(() => busy = false);
                        },
                ),
              ),
              const SizedBox(height: 10),
              Text(err, style: const TextStyle(color: Colors.redAccent)),
            ]),
          ),
        ),
      );
}

class VaultGate extends StatefulWidget {
  final User user;
  const VaultGate({super.key, required this.user});
  @override
  State<VaultGate> createState() => _VaultGateState();
}

class _VaultGateState extends State<VaultGate> {
  Map<String, dynamic>? vault;
  SecretKey? key;
  bool loading = true;
  String err = '';
  final p1 = TextEditingController(), p2 = TextEditingController();
  bool remember = true, busy = false;
  SecretKey? bioKey;

  Future<void> _bio() async {
    if (bioKey != null && await Bio.verify(tr('SSH Vault seyfini açın')) && mounted) setState(() => key = bioKey);
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      vault = await Sync.getVault(widget.user.uid);
      if (vault != null) {
        final k = await Sync.savedKey(widget.user.uid, vault!);
        if (k != null && await storage.read(key: 'bio:${widget.user.uid}') == '1') {
          bioKey = k;
          WidgetsBinding.instance.addPostFrameCallback((_) => _bio());
        } else {
          key = k;
        }
      }
    } catch (e) {
      err = tr('Bulud əlçatan deyil: $e');
    }
    if (mounted) setState(() => loading = false);
  }

  Future<void> _go() async {
    final isNew = vault == null;
    if (p1.text.length < 8) return setState(() => err = tr('Ən azı 8 simvol olmalıdır.'));
    if (isNew && p1.text != p2.text) return setState(() => err = tr('Parollar uyğun gəlmir.'));
    setState(() { busy = true; err = tr('Açar hazırlanır…'); });
    final k = isNew ? await Sync.createVault(widget.user.uid, p1.text) : await Sync.unlock(vault!, p1.text);
    if (k == null) return setState(() { busy = false; err = tr('Master parol yanlışdır.'); });
    await Sync.rememberKey(widget.user.uid, remember ? k : null);
    setState(() { key = k; busy = false; });
  }

  @override
  Widget build(BuildContext context) {
    if (loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (key != null) return HomeScreen(user: widget.user, vkey: key!);
    final isNew = vault == null;
    return Scaffold(
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(28), children: [
          const SizedBox(height: 30),
          logo(),
          const SizedBox(height: 28),
          Text(isNew ? tr('Master parol yaradın') : tr('Seyfi açın'), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          Text(isNew ? tr('Bu parol host parollarınızı və açarlarınızı şifrələyir. Onu heç kim bərpa edə bilməz. Kompüterdə də eyni paroldan istifadə edəcəksiniz.') : tr('${widget.user.email}\nKompüterdə yaratdığınız master parolu daxil edin.'),
              style: const TextStyle(color: mute, height: 1.4)),
          const SizedBox(height: 20),
          TextField(controller: p1, obscureText: true, decoration: InputDecoration(labelText: tr('Master parol')), onSubmitted: (_) => isNew ? null : _go()),
          if (isNew) ...[const SizedBox(height: 10), TextField(controller: p2, obscureText: true, decoration: InputDecoration(labelText: tr('Təkrar')), onSubmitted: (_) => _go())],
          CheckboxListTile(contentPadding: EdgeInsets.zero, value: remember, onChanged: (v) => setState(() => remember = v ?? true), title: Text(tr('Bu cihazda yadda saxla')), controlAffinity: ListTileControlAffinity.leading),
          FilledButton(onPressed: busy ? null : _go, child: Text(isNew ? tr('Yarat') : tr('Aç'))),
          if (bioKey != null) OutlinedButton.icon(onPressed: _bio, icon: const Icon(Icons.fingerprint), label: Text(tr('Barmaq izi ilə aç'))),
          TextButton(onPressed: () => Sync.signOut(widget.user.uid), child: Text(tr('Çıxış'))),
          Text(err, style: const TextStyle(color: Colors.redAccent)),
        ]),
      ),
    );
  }
}

void toast(BuildContext c, String msg) => ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(msg)));

Future<bool> confirm(BuildContext c, String title, String text, {String ok = 'Sil'}) async =>
    await showDialog<bool>(context: c, builder: (d) => AlertDialog(title: Text(title), content: text.isEmpty ? null : Text(text), actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: Text(tr('Ləğv et'))),
          TextButton(onPressed: () => Navigator.pop(d, true), child: Text(tr(ok))),
        ])) ==
    true;

Future<String?> promptText(BuildContext c, String title, String value, {String hint = ''}) {
  final t = TextEditingController(text: value);
  return showDialog<String>(
    context: c,
    builder: (d) => AlertDialog(
      title: Text(title),
      content: TextField(controller: t, autofocus: true, decoration: InputDecoration(hintText: hint), onSubmitted: (v) => Navigator.pop(d, v.trim())),
      actions: [TextButton(onPressed: () => Navigator.pop(d), child: Text(tr('Ləğv et'))), TextButton(onPressed: () => Navigator.pop(d, t.text.trim()), child: const Text('OK'))],
    ),
  );
}
