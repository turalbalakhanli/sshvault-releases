import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'sync.dart' show storage;

/// App settings kept on this phone (not synced): terminal, SSH, language, host list.
class AppPrefs extends ChangeNotifier {
  static final instance = AppPrefs();
  static const hlDefaults = {'error': 0xFFFF5C57, 'warning': 0xFFF3C969, 'ok': 0xFF5AF78E, 'info': 0xFF57C7FF, 'debug': 0xFFB48EAD, 'net': 0xFFFF9F43};
  String lang = 'az';
  bool autoReconnect = false;
  String bell = 'vibrate'; // off | vibrate | visual
  String termType = 'xterm-256color';
  int scrollback = 10000;
  int keepalive = 15;
  bool detectOs = true;
  bool pqKex = true;
  bool highlight = true;
  Map<String, int> hlColors = Map.of(hlDefaults);
  Map<String, bool> hlOn = {for (final k in hlDefaults.keys) k: true};
  String hostSort = 'az'; // az | za | new | old
  String hostView = 'list'; // list | grid
  bool fullKeyboard = true; // terminal: the phone's normal keyboard (floating mode, swipe typing) or the plain one
  bool themePanel = false; // terminal: theme panel open on wide screens

  Future<void> load() async {
    try {
      final m = jsonDecode(await storage.read(key: 'prefs') ?? '{}') as Map<String, dynamic>;
      lang = m['lang'] as String? ?? lang;
      autoReconnect = m['autoReconnect'] as bool? ?? autoReconnect;
      bell = m['bell'] as String? ?? bell;
      termType = m['termType'] as String? ?? termType;
      scrollback = (m['scrollback'] as num?)?.toInt() ?? scrollback;
      keepalive = (m['keepalive'] as num?)?.toInt() ?? keepalive;
      detectOs = m['detectOs'] as bool? ?? detectOs;
      pqKex = m['pqKex'] as bool? ?? pqKex;
      highlight = m['highlight'] as bool? ?? highlight;
      hlColors = {...hlDefaults, ...((m['hlColors'] as Map?)?.map((k, v) => MapEntry('$k', (v as num).toInt())) ?? {})};
      hlOn = {...hlOn, ...((m['hlOn'] as Map?)?.map((k, v) => MapEntry('$k', v == true)) ?? {})};
      hostSort = m['hostSort'] as String? ?? hostSort;
      hostView = m['hostView'] as String? ?? hostView;
      fullKeyboard = m['fullKeyboard'] as bool? ?? fullKeyboard;
      themePanel = m['themePanel'] as bool? ?? themePanel;
    } catch (_) {}
  }

  void save() {
    storage.write(key: 'prefs', value: jsonEncode({
      'lang': lang, 'autoReconnect': autoReconnect, 'bell': bell, 'termType': termType, 'scrollback': scrollback, 'keepalive': keepalive,
      'detectOs': detectOs, 'pqKex': pqKex, 'highlight': highlight, 'hlColors': hlColors, 'hlOn': hlOn, 'hostSort': hostSort, 'hostView': hostView, 'themePanel': themePanel, 'fullKeyboard': fullKeyboard,
    }));
    notifyListeners();
  }
}
