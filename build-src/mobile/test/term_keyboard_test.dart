import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sshvault_mobile/sync.dart';
import 'package:sshvault_mobile/terminal.dart';
import 'package:xterm/xterm.dart';

TextEditingValue v(String t, {bool composing = false}) =>
    TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length), composing: composing ? TextRange(start: 2, end: t.length) : TextRange.empty);

void main() {
  late Session s;
  late StringBuffer out;
  String? clip;
  Future<void> open(WidgetTester t) async {
    FlutterSecureStorage.setMockInitialValues({});
    clip = null;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') clip = (c.arguments as Map)['text'] as String;
      if (c.method == 'Clipboard.getData') return {'text': clip};
      return null;
    });
    s = Session(Item('h', {'host': 'x', 'label': 'X'}));
    await t.pumpWidget(MaterialApp(home: TerminalScreen(session: s)));
    await t.pump();
    out = StringBuffer();
    s.connected = true;
    s.terminal.onOutput = out.write; // what would be sent to the server
  }

  testWidgets('opens the normal phone keyboard, not a password-style one', (t) async {
    await open(t);
    expect(t.testTextInput.isVisible, true);
    final c = t.testTextInput.setClientArgs!;
    expect(c['enableSuggestions'], true); // false makes Android add VISIBLE_PASSWORD
    expect(c['autocorrect'], false);
    expect((c['inputType'] as Map)['name'], 'TextInputType.url');
  });

  testWidgets('composed words reach the terminal live, corrections as backspaces', (t) async {
    await open(t);
    final k = t.testTextInput;
    k.updateEditingValue(v('  s', composing: true));
    k.updateEditingValue(v('  sh', composing: true));
    k.updateEditingValue(v('  shw', composing: true));
    k.updateEditingValue(v('  show', composing: true)); // swipe / prediction replaced "shw"
    k.updateEditingValue(v('  show '));
    k.updateEditingValue(v('  show'));
    await t.pump();
    expect(out.toString(), 'shw\x7fow \x7f');
  });

  testWidgets('backspace works with nothing typed, Enter once', (t) async {
    await open(t);
    t.testTextInput.updateEditingValue(v(' '));
    await t.pump();
    t.testTextInput.updateEditingValue(v(' '));
    await t.pump();
    expect(out.toString(), '\x7f\x7f');
    out.clear();
    await t.testTextInput.receiveAction(TextInputAction.newline);
    expect(out.toString(), '\r');
    out.clear();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(out.toString(), '\r');
  });

  testWidgets('on-screen Ctrl applies to a composed letter', (t) async {
    await open(t);
    s = Session(Item('h', {'host': 'x', 'label': 'X'}));
    await t.pumpWidget(MaterialApp(home: TerminalScreen(key: UniqueKey(), session: s)));
    await t.pump();
    s.connected = true;
    s.ctrl = true;
    t.testTextInput.updateEditingValue(v('  c', composing: true));
    await t.pump();
    expect(s.ctrl, false);
    expect(t.testTextInput.editingState!['text'], '  '); // the letter is not left behind as a word
  });

  testWidgets('long press selects the whole address and copies it; paste sends it', (t) async {
    await open(t);
    s.terminal.write('ip 10.20.30.40/24 up\r\n');
    await t.pump();
    final box = t.getTopLeft(find.byType(TerminalView));
    final g = await t.startGesture(box + const Offset(60, 8), kind: PointerDeviceKind.touch);
    await t.pump(const Duration(milliseconds: 700));
    await g.up();
    await t.pump();
    expect(find.text('Kopyala'), findsOneWidget);
    await t.tap(find.text('Kopyala'));
    await t.pump();
    expect(clip, '10.20.30.40/24');
    expect(find.text('Kopyala'), findsNothing);
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
    // empty place: only paste is possible
    final g2 = await t.startGesture(box + const Offset(200, 150), kind: PointerDeviceKind.touch);
    await t.pump(const Duration(milliseconds: 700));
    await g2.up();
    await t.pump();
    out.clear();
    clip = 'a\nb';
    await t.tap(find.text('Yapışdır'));
    await t.pump();
    expect(out.toString(), 'a\rb');
  });

  testWidgets('select all copies the text without the empty rows', (t) async {
    await open(t);
    s.terminal.write('one\r\ntwo\r\n');
    await t.pump();
    final g = await t.startGesture(t.getTopLeft(find.byType(TerminalView)) + const Offset(200, 150), kind: PointerDeviceKind.touch);
    await t.pump(const Duration(milliseconds: 700));
    await g.up();
    await t.pump();
    await t.tap(find.text('Hamısını seç'));
    await t.pump();
    await t.tap(find.text('Kopyala'));
    await t.pump();
    expect(clip, 'one\ntwo');
    await t.pump(const Duration(seconds: 5));
  });
}
