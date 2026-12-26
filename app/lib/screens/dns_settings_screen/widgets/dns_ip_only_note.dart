import 'package:flutter/material.dart';

import '../../../services/l10n/locale_controller.dart';

/// 692 — почему правило DNS не попадёт в конфиг: в его списке одни IP-адреса.
/// Вид — как у причины в строке DNS-сервера (`MergedServerTile`).
class DnsIpOnlyNote extends StatelessWidget {
  const DnsIpOnlyNote({super.key, this.inRouting = false});

  /// Список уже стоит в правиле маршрутизации — совета добавить его туда нет.
  final bool inRouting;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.error;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.warning_amber_rounded, size: 12, color: color),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            inRouting
                ? getLocalText.s(
                    "This list has only IP addresses; they do not suit DNS.")
                : getLocalText.s(
                    "This list has only IP addresses; they do not suit DNS. Add it to the routing rules."),
            style: TextStyle(fontSize: 11, color: color),
          ),
        ),
      ],
    );
  }
}
