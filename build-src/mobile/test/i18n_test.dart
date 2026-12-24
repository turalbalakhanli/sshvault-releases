import 'package:flutter_test/flutter_test.dart';
import 'package:sshvault_mobile/i18n.dart';
import 'package:sshvault_mobile/prefs.dart';

void main() {
  test('translations', () {
    AppPrefs.instance.lang = 'ru';
    expect(tr('Ayarlar'), 'Настройки');
    expect(tr('5 host'), 'Хостов: 5');
    expect(tr('Giriş alınmadı: parol yanlışdır'), 'Вход не выполнен: неверный пароль');
    expect(tr('\x1b[33m[Yenidən cəhd üçün Enter]\x1b[0m\r\n'), '\x1b[33m[Enter — повторить]\x1b[0m\r\n');
    expect(tr('Xəta: '), 'Ошибка: ');
    expect(tr('root@10.0.0.1 üçün parol'), 'Пароль для root@10.0.0.1');
    AppPrefs.instance.lang = 'tr';
    expect(tr('Yeni host'), 'Yeni sunucu');
    AppPrefs.instance.lang = 'az';
    expect(tr('Yeni host'), 'Yeni host');
  });
}
