import 'dart:async';

import 'package:flutter/material.dart';

import '../services/l10n/locale_controller.dart';
import '../services/warp/masque_sni.dart' show kMasqueCoreSni;
import '../services/wireguard/masquerade_source.dart'
    show masqueradeDomainError;
import 'combo_field.dart';

/// §424 — пункт combobox-пресетов визарда WARP. `label` ВСЕГДА равен чистому
/// значению: [DropdownMenu] при выборе пункта пишет в контроллер именно
/// `entry.label`, и любая пометка в нём утекала бы в конфиг
/// (`"server_name": "consumer-masque.cloudflareclient.com (recommended)"`).
/// Пометка живёт только в [DropdownMenuEntry.labelWidget] — виден в меню,
/// в поле не попадает. [mark] — уже локализованная строка «(recommended)».
DropdownMenuEntry<String> warpPresetEntry(
    String value, String recommended, String mark) {
  final marked = recommended.isNotEmpty && value == recommended;
  return DropdownMenuEntry(
    value: value,
    label: value,
    labelWidget: marked ? Text('$value $mark') : null,
  );
}

/// Имя SNI WARP по MASQUE в мастере Get WARP: список имён страны, свой ввод
/// и кубик.
class MasqueSniField extends StatelessWidget {
  const MasqueSniField({
    super.key,
    required this.controller,
    required this.pool,
    required this.recommended,
    required this.hint,
    this.random,
    this.enabled = true,
    this.errorText,
  });

  final TextEditingController controller;
  final List<String> pool;
  final String recommended;
  final String hint;

  /// Случайное имя из списка; `null` — кубика нет.
  final String Function()? random;
  final bool enabled;
  final String? errorText;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (ctx, c) => DropdownMenu<String>(
                controller: controller,
                enabled: enabled,
                width: c.maxWidth,
                requestFocusOnTap: true,
                // Своё имя не подменяется похожим из списка.
                enableSearch: false,
                menuHeight: 280,
                hintText: hint,
                errorText: errorText,
                dropdownMenuEntries: [
                  for (final s in pool)
                    warpPresetEntry(
                        s, recommended, getLocalText.s("(recommended)")),
                ],
              ),
            ),
          ),
          if (random case final random?)
            IconButton(
              icon: const Icon(Icons.casino_outlined),
              tooltip: getLocalText.s("Pick another random domain"),
              onPressed: enabled
                  ? () {
                      final s = random();
                      if (s.isNotEmpty) controller.text = s;
                    }
                  : null,
            ),
        ],
      );
}

/// SNI на экране узла: список имён, свой ввод и кубик, запись сразу. Пусто —
/// имя убрать.
class MasqueSniCombo extends StatelessWidget {
  const MasqueSniCombo({
    super.key,
    required this.value,
    required this.pool,
    required this.recommended,
    required this.onChanged,
    this.random,
  });

  final String value;
  final List<String> pool;
  final String recommended;
  final Future<void> Function(String) onChanged;
  final String Function()? random;

  @override
  Widget build(BuildContext context) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ComboField(
              label: 'SNI', // l10n-exempt: protocol term
              value: value,
              hint: kMasqueCoreSni,
              helper: getLocalText.s("Empty: the core uses %s.", kMasqueCoreSni),
              items: () => [
                for (final s in pool)
                  ComboItem(s,
                      note: s == recommended
                          ? getLocalText.s("recommended")
                          : null,
                      selected: s == value),
              ],
              // Проверка та же, что у домена маскировки; пустое поле годится.
              error: (s) => masqueradeDomainError('dns', s) == null
                  ? null
                  : getLocalText.s("Not a valid domain name."),
              onChanged: onChanged,
            ),
          ),
          if (random case final random? when pool.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.casino_outlined),
              tooltip: getLocalText.s("Pick another random domain"),
              onPressed: () {
                final s = random();
                if (s.isNotEmpty) unawaited(onChanged(s));
              },
            ),
        ],
      );
}
