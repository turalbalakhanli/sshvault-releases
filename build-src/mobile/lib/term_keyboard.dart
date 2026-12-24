// The phone's own keyboard for the terminal.
//
// xterm's built-in text input asks for a "no suggestions" field, which Android turns into a password-style field:
// Samsung Keyboard, Gboard and others then show a reduced keyboard without their toolbar (floating / one-handed
// mode, clipboard, voice) and without swipe typing. Here the terminal is an ordinary URL-type field instead, so the
// keyboard is the one used everywhere else on the phone, but still without autocorrect.
//
// Such keyboards compose words before committing them, so everything they do to the text is mirrored to the
// terminal at once: a changed ending is sent as backspaces plus the new characters.
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:xterm/xterm.dart';

class TermKeyboard extends StatefulWidget {
  final Terminal terminal;
  final FocusNode focusNode;
  /// true = the phone's normal keyboard, false = the plain one (no suggestions, letter by letter)
  final bool full;
  /// An on-screen Ctrl is waiting for the next key.
  final bool Function() ctrlArmed;
  final VoidCallback? onInput;
  final Widget child;
  const TermKeyboard({super.key, required this.terminal, required this.focusNode, required this.child, required this.ctrlArmed, this.full = true, this.onInput});
  @override
  State<TermKeyboard> createState() => TermKeyboardState();
}

class TermKeyboardState extends State<TermKeyboard> with TextInputClient {
  // Kept in front of the typed text so that the keyboard always has something to delete.
  static const _pad = '  ';
  static const _empty = TextEditingValue(text: _pad, selection: TextSelection.collapsed(offset: _pad.length));
  TextInputConnection? _conn;
  TextEditingValue _value = _empty;

  @override
  void initState() {
    super.initState();
    widget.focusNode.addListener(_onFocus);
  }

  @override
  void didUpdateWidget(TermKeyboard old) {
    super.didUpdateWidget(old);
    if (old.focusNode != widget.focusNode) {
      old.focusNode.removeListener(_onFocus);
      widget.focusNode.addListener(_onFocus);
    }
    if (old.full != widget.full) hide();
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_onFocus);
    hide();
    super.dispose();
  }

  void _onFocus() {
    if (!widget.focusNode.hasFocus) {
      hide();
    } else if (widget.focusNode.consumeKeyboardToken()) {
      show();
    }
  }

  void show() {
    if (!widget.focusNode.hasFocus) widget.focusNode.requestFocus();
    if (!(_conn?.attached ?? false)) {
      final ios = defaultTargetPlatform == TargetPlatform.iOS;
      _conn = TextInput.attach(
        this,
        TextInputConfiguration(
          // Android: a URL field has no autocorrect and no automatic spaces but keeps every keyboard feature.
          // iOS: its URL keyboard has no space bar, so a text field is used there.
          inputType: !widget.full ? TextInputType.emailAddress : (ios ? TextInputType.text : TextInputType.url),
          inputAction: TextInputAction.newline,
          keyboardAppearance: Brightness.dark,
          autocorrect: false,
          enableSuggestions: widget.full,
          smartDashesType: SmartDashesType.disabled,
          smartQuotesType: SmartQuotesType.disabled,
          enableIMEPersonalizedLearning: false, // what is typed on servers is not added to the keyboard's dictionary
        ),
      );
      _value = _empty;
      _conn!.setEditingState(_empty);
    }
    _conn!.show();
  }

  void hide() {
    if (_conn?.attached ?? false) _conn!.close();
    _conn = null;
    _value = _empty;
  }

  /// Forget the current word: called after keys that did not come through the keyboard's text (arrows, Tab, Enter…).
  void reset() {
    if (_value.text == _pad && _value.composing.isCollapsed) return;
    _value = _empty;
    if (_conn?.attached ?? false) _conn!.setEditingState(_empty);
  }

  KeyEventResult onKeyEvent(FocusNode _, KeyEvent e) {
    if (e is! KeyUpEvent && !_modifiers.contains(e.logicalKey)) reset();
    return KeyEventResult.ignored; // the terminal handles the key itself
  }

  static final _modifiers = {
    LogicalKeyboardKey.shiftLeft, LogicalKeyboardKey.shiftRight, LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.controlRight,
    LogicalKeyboardKey.altLeft, LogicalKeyboardKey.altRight, LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.metaRight, LogicalKeyboardKey.capsLock,
  };

  @override
  void updateEditingValue(TextEditingValue value) {
    final before = _value.text, after = value.text;
    _value = value;
    if (before == after) {
      // the cursor was moved inside the hidden text: the terminal has its own cursor, so put it back
      if (value.composing.isCollapsed && value.selection.isValid && value.selection.extentOffset != after.length) {
        _value = value.copyWith(selection: TextSelection.collapsed(offset: after.length));
        _conn?.setEditingState(_value);
      }
      return;
    }
    final a = before.runes.toList(), b = after.runes.toList();
    var p = 0;
    while (p < a.length && p < b.length && a[p] == b[p]) {
      p++;
    }
    final armed = widget.ctrlArmed();
    for (var i = p; i < a.length; i++) {
      widget.terminal.keyInput(TerminalKey.backspace);
    }
    if (p < b.length) _insert(String.fromCharCodes(b.sublist(p)));
    widget.onInput?.call();
    final short = b.length < _pad.length || !after.startsWith(_pad);
    if (short || armed || after.contains('\n') || (value.composing.isCollapsed && after.length > 400)) reset();
  }

  void _insert(String s) {
    s = s.replaceAll('\r\n', '\n');
    if (s == '\n') {
      widget.terminal.textInput('\r');
    } else if (s.contains('\n')) {
      // several lines at once: the keyboard's own clipboard
      pasteInto(widget.terminal, s);
    } else {
      widget.terminal.textInput(s);
    }
  }

  @override
  void performAction(TextInputAction action) {
    // iOS also inserts the line break as text, which updateEditingValue sends
    if (defaultTargetPlatform == TargetPlatform.iOS && action == TextInputAction.newline) return;
    widget.terminal.textInput('\r');
    widget.onInput?.call();
    reset();
  }

  @override
  void connectionClosed() {
    _conn = null;
    _value = _empty;
  }

  @override
  TextEditingValue? get currentTextEditingValue => _value;
  @override
  AutofillScope? get currentAutofillScope => null;
  @override
  void updateFloatingCursor(RawFloatingCursorPoint point) {}
  @override
  void showAutocorrectionPromptRect(int start, int end) {}
  @override
  void performPrivateCommand(String action, Map<String, dynamic> data) {}

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Pastes text the way terminals expect it: line ends as Enter, wrapped in bracketed paste when the program asks for it.
void pasteInto(Terminal t, String text) => t.paste(text.replaceAll('\r\n', '\n').replaceAll('\n', '\r'));

/// Selected text without the blank cells at the line ends.
String selectedText(Terminal t, BufferRange r) => t.buffer.getText(r).split('\n').map((l) => l.trimRight()).join('\n').trimRight();
