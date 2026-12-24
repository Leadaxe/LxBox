import 'package:flutter/material.dart';

import '../models/node_warning.dart';
import '../services/l10n/locale_controller.dart';
import '../services/tun_route_exclude.dart';
import 'banner_palette.dart';
import 'var_values_model.dart';

/// §691 — под полем «Bypass the tunnel»: строки, которые сборка пропустит, со
/// знаком предупреждения и причиной. Пересчитывается на каждую правку поля и
/// адресов TUN; всё применяется — ничего не занимает.
class TunExcludeNotes extends StatelessWidget {
  const TunExcludeNotes({super.key, required this.model});

  final VarValuesModel model;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([
          for (final n in const [
            'tun_route_exclude',
            'tun_address',
            'tun_address6',
            'ipv6_enabled',
          ])
            model.notifier(n),
        ]),
        builder: _build,
      );

  Widget _build(BuildContext context, Widget? _) {
    final own = [
      model.get('tun_address'),
      if (model.get('ipv6_enabled') == 'true') model.get('tun_address6'),
    ];
    final lines = {
      for (final l in model.get('tun_route_exclude').split('\n'))
        if (l.trim().isNotEmpty) l.trim(),
    };
    final notes = [
      for (final l in lines)
        if (tunExcludeProblem(l, own) case final p?) (l, p),
    ];
    if (notes.isEmpty) return const SizedBox.shrink();
    final (color, icon) =
        warningSeverityStyle(context, WarningSeverity.warning);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (line, problem) in notes)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(icon, size: 18, color: color),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(line, style: const TextStyle(fontSize: 13)),
                        Text(
                          switch (problem) {
                            TunExcludeCoversTunnel(:final address) =>
                              getLocalText.s("Not applied: it includes the tunnel's own address %s", address),
                            TunExcludeNotRange() =>
                              getLocalText.s("Not applied: not an address range, e.g. 192.168.0.0/16"),
                          },
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: color),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
