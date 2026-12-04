import 'package:intl/intl.dart' show NumberFormat;

import 'locale_controller.dart';

/// Число с разделителями разрядов по языку интерфейса.
String groupDigits(int n) =>
    NumberFormat.decimalPattern(LocaleController.I.effectiveTag).format(n);

/// Задача 792 — счётчик «N штук»: [plural] — форма словаря
/// (`getLocalText.plural`); у английского ключа форм нет, поэтому при 1
/// берётся [one] (`getLocalText.s('1 domain')`). Число — с разделителями
/// разрядов. Ключи остаются литералами на месте вызова — по ним ui_check
/// находит использование строки.
String countLabel(int n, String plural, String one) =>
    (n == 1 && LocaleController.I.effectiveTag == 'en' ? one : plural)
        .replaceFirst('$n', groupDigits(n));
