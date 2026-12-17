// Update notifications: a periodic background check (WorkManager, every 6 h) and the foreground check both
// show an Android notification once per new version. Tapping it opens the app, which offers the update.
import 'dart:convert';
import 'dart:io';
import 'dart:ui';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:workmanager/workmanager.dart';
import 'i18n.dart';

const manifestUrl = 'https://sshvault-a60bb.web.app/updates/android.json';
final _notifs = FlutterLocalNotificationsPlugin();
bool _inited = false;

bool isNewer(String a, String b) {
  final pa = a.split('.').map((x) => int.tryParse(x) ?? 0).toList(), pb = b.split('.').map((x) => int.tryParse(x) ?? 0).toList();
  for (var i = 0; i < 3; i++) {
    final x = i < pa.length ? pa[i] : 0, y = i < pb.length ? pb[i] : 0;
    if (x != y) return x > y;
  }
  return false;
}

Future<void> initNotifications({void Function()? onTap, bool askPermission = false}) async {
  if (!_inited) {
    _inited = true;
    await _notifs.initialize(
      settings: const InitializationSettings(android: AndroidInitializationSettings('@mipmap/ic_launcher')),
      onDidReceiveNotificationResponse: (_) => onTap?.call(),
    );
  }
  if (askPermission) {
    await _notifs.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.requestNotificationsPermission();
  }
}

Future<Map<String, dynamic>> fetchManifest() async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
  try {
    final res = await (await client.getUrl(Uri.parse('$manifestUrl?t=${DateTime.now().millisecondsSinceEpoch}'))).close();
    return jsonDecode(await res.transform(utf8.decoder).join()) as Map<String, dynamic>;
  } finally {
    client.close();
  }
}

Future<File> _markFile() async => File('${(await getApplicationSupportDirectory()).path}/update_notified');

/// Shows the "update available" notification once per version.
Future<void> notifyUpdate(String version, String notes) async {
  final f = await _markFile();
  if (await f.exists() && (await f.readAsString()) == version) return;
  await initNotifications();
  await _notifs.show(
    id: 7001,
    title: tr('SSH Vault $version mövcuddur'),
    body: notes.isNotEmpty ? notes : tr('Yeniləmək üçün toxunun.'),
    notificationDetails: NotificationDetails(android: AndroidNotificationDetails('updates', tr('Yeniləmələr'),
        channelDescription: tr('Yeni versiya çıxanda bildiriş'), importance: Importance.high, priority: Priority.high, styleInformation: BigTextStyleInformation(notes.isNotEmpty ? notes : tr('Yeniləmək üçün toxunun.')))),
  );
  await f.writeAsString(version);
}

Future<void> checkAndNotify() async {
  final m = await fetchManifest();
  final v = m['version'] as String? ?? '0.0.0';
  if (isNewer(v, (await PackageInfo.fromPlatform()).version)) await notifyUpdate(v, (m['notes'] as String?) ?? '');
}

@pragma('vm:entry-point')
void updateCallbackDispatcher() {
  Workmanager().executeTask((task, input) async {
    DartPluginRegistrant.ensureInitialized();
    try { await checkAndNotify(); } catch (_) {}
    return true;
  });
}

Future<void> scheduleUpdateChecks() async {
  await Workmanager().initialize(updateCallbackDispatcher);
  await Workmanager().registerPeriodicTask('sshvault-update-check', 'update-check',
      frequency: const Duration(hours: 6), constraints: Constraints(networkType: NetworkType.connected), existingWorkPolicy: ExistingPeriodicWorkPolicy.keep);
}
