import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sshvault_mobile/sync.dart';
import 'package:sshvault_mobile/terminal.dart';
void main() {
  testWidgets('pinch zooms terminal font', (t) async {
    FlutterSecureStorage.setMockInitialValues({});
    final s = Session(Item('h', {'host': 'x', 'label': 'X'}));
    await t.pumpWidget(MaterialApp(home: TerminalScreen(session: s)));
    await t.pump();
    final before = TermPrefs.size;
    final c = t.getCenter(find.byType(Listener).first);
    final g1 = await t.startGesture(c - const Offset(40, 0), pointer: 1);
    final g2 = await t.startGesture(c + const Offset(40, 0), pointer: 2);
    await g1.moveBy(const Offset(-40, 0)); await g2.moveBy(const Offset(40, 0)); await t.pump();
    await g1.up(); await g2.up(); await t.pump();
    print('before $before after ${TermPrefs.size}');
    expect(TermPrefs.size, greaterThan(before));
  });
}
