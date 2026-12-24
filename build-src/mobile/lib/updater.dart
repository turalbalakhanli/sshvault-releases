// In-app updates for the sideloaded APK: checks the manifest on Firebase Hosting, downloads the new APK
// with progress, verifies SHA-256 and opens Android's installer (Android always asks the user to confirm).
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'update_notify.dart';
import 'i18n.dart';

const _manifest = 'https://sshvault-a60bb.web.app/updates/android.json';
const _ch = MethodChannel('sshvault/update');
bool _checking = false;

bool _newer(String a, String b) {
  final pa = a.split('.').map(int.parse).toList(), pb = b.split('.').map(int.parse).toList();
  for (var i = 0; i < 3; i++) {
    final x = i < pa.length ? pa[i] : 0, y = i < pb.length ? pb[i] : 0;
    if (x != y) return x > y;
  }
  return false;
}

bool _promptedThisRun = false;

Future<void> checkForUpdate(BuildContext context, {bool manual = false}) async {
  if (!Platform.isAndroid) {
    // iOS builds are sideloaded IPAs; a new version is installed the same way, not from inside the app
    if (manual && context.mounted) {
      final info = await PackageInfo.fromPlatform();
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Versiya ${info.version}. iPhone-da yeni versiya IPA faylı ilə qurulur.'))));
    }
    return;
  }
  if (_checking) return;
  if (!manual && _promptedThisRun) return;
  _checking = true;
  try {
    final info = await PackageInfo.fromPlatform();
    final client = HttpClient();
    final req = await client.getUrl(Uri.parse('$_manifest?t=${DateTime.now().millisecondsSinceEpoch}'));
    final res = await req.close();
    final m = jsonDecode(await res.transform(utf8.decoder).join()) as Map<String, dynamic>;
    final v = m['version'] as String? ?? '0.0.0';
    if (!_newer(v, info.version)) {
      if (manual && context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Ən son versiyadır (${info.version}).'))));
      return;
    }
    notifyUpdate(v, (m['notes'] as String?) ?? '').catchError((_) {});
    if (!context.mounted) return;
    _promptedThisRun = true;
    final go = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(tr('Yeni versiya: $v')),
        content: Text((m['notes'] as String?)?.isNotEmpty == true ? m['notes'] : tr('Yeniləmə hazırdır.')),
        actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: Text(tr('Sonra'))), FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(tr('Yenilə')))],
      ),
    );
    if (go != true || !context.mounted) return;
    await _downloadAndInstall(context, m);
  } catch (e) {
    if (manual && context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Yeniləməni yoxlamaq olmadı: $e'))));
  } finally {
    _checking = false;
  }
}

Future<void> _downloadAndInstall(BuildContext context, Map<String, dynamic> m) async {
  final progress = ValueNotifier<double>(0);
  final nav = Navigator.of(context, rootNavigator: true);
  showDialog(
    context: context,
    barrierDismissible: false,
    builder: (_) => AlertDialog(
      title: Text(tr('Yüklənir…')),
      content: ValueListenableBuilder<double>(valueListenable: progress, builder: (_, p, __) => Column(mainAxisSize: MainAxisSize.min, children: [LinearProgressIndicator(value: p > 0 ? p : null), const SizedBox(height: 8), Text('${(p * 100).toStringAsFixed(0)}%')])),
    ),
  );
  try {
    final dir = Directory('${(await getTemporaryDirectory()).path}/updates');
    await dir.create(recursive: true);
    final file = File('${dir.path}/sshvault-${m['version']}.apk');
    final res = await (await HttpClient().getUrl(Uri.parse(m['url']))).close();
    if (res.statusCode != 200) throw 'HTTP ${res.statusCode}';
    final total = res.contentLength > 0 ? res.contentLength : (m['size'] as num? ?? 0).toInt();
    final sink = file.openWrite();
    var got = 0;
    final digestSink = _DigestSink();
    final hasher = sha256.startChunkedConversion(digestSink);
    await for (final c in res) {
      sink.add(c);
      hasher.add(c);
      got += c.length;
      if (total > 0) progress.value = got / total;
    }
    await sink.close();
    hasher.close();
    if (m['sha256'] != null && digestSink.value.toString() != m['sha256']) throw tr('Fayl zədəlidir (checksum)');
    nav.pop();
    // Android's installer itself asks for the "install unknown apps" permission when needed.
    await _ch.invokeMethod('install', {'path': file.path});
  } catch (e) {
    if (nav.canPop()) nav.pop();
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Yeniləmə alınmadı: $e'))));
  }
}

class _DigestSink implements Sink<Digest> {
  late Digest value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}
