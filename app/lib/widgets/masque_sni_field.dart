import 'package:flutter/material.dart';

import '../services/l10n/locale_controller.dart';
import '../services/warp/masque_sni.dart' show kMasqueCoreSni;
import '../services/wireguard/masquerade_source.dart'
    show masqueradeDomainError;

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

/// Имя SNI WARP по MASQUE: список имён страны, свой ввод и кубик. Общее у
/// мастера Get WARP и экрана узла.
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

/// Диалог имени SNI узла. `null` — отмена, пусто — имя убрать.
Future<String?> showMasqueSniDialog(
  BuildContext context, {
  required String current,
  required List<String> pool,
  required String recommended,
  String Function()? random,
}) =>
    showDialog<String>(
      context: context,
      builder: (_) => _SniDialog(current, pool, recommended, random),
    );

class _SniDialog extends StatefulWidget {
  const _SniDialog(this.current, this.pool, this.recommended, this.random);

  final String current;
  final List<String> pool;
  final String recommended;
  final String Function()? random;

  @override
  State<_SniDialog> createState() => _SniDialogState();
}

class _SniDialogState extends State<_SniDialog> {
  late final _name = TextEditingController(text: widget.current);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('SNI'), // l10n-exempt: protocol term
        content: SizedBox(
          width: double.maxFinite,
          child: ListenableBuilder(
            listenable: _name,
            builder: (context, _) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MasqueSniField(
                  controller: _name,
                  pool: widget.pool,
                  recommended: widget.recommended,
                  random: widget.random,
                  hint: kMasqueCoreSni,
                  errorText: _bad
                      ? getLocalText.s("Not a valid domain name.")
                      : null,
                ),
                const SizedBox(height: 8),
                Text(
                  getLocalText.s("Empty: the core uses %s.", kMasqueCoreSni),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(getLocalText.s("Cancel")),
          ),
          ListenableBuilder(
            listenable: _name,
            builder: (context, _) => FilledButton(
              key: const ValueKey('masque-sni-ok'),
              onPressed:
                  _bad ? null : () => Navigator.pop(context, _name.text.trim()),
              child: Text(getLocalText.s("OK")),
            ),
          ),
        ],
      );

  /// Проверка та же, что у домена маскировки; пустое поле годится.
  bool get _bad => masqueradeDomainError('dns', _name.text) != null;
}
