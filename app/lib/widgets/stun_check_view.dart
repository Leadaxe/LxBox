import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/diagnostics/diagnostic_check.dart';
import '../services/diagnostics/stun_test.dart';
import '../services/l10n/locale_controller.dart';
import '../services/diagnostics/diagnostics_history.dart';
import 'banner_palette.dart';
import 'diagnostics_history_view.dart';
import 'template_var_list.dart';

/// §774 — поле Server STUN-проверки: комбобокс, как Endpoint у Check. В ▾ —
/// готовые серверы из `diagnostics_targets.json` по подписям, дальше недавние
/// адреса; в поле подставляется адрес. Свой адрес — `host:port`.
class StunServerField extends StatelessWidget {
  const StunServerField({
    super.key,
    required this.value,
    required this.onChanged,
    this.boxedLabel = false,
  });

  final String value;
  final ValueChanged<String> onChanged;

  /// §778 — подпись в рамке, как у поля Through вкладки STUN.
  final bool boxedLabel;

  @override
  Widget build(BuildContext context) {
    final presets = DiagnosticTargets.cached?.stunServers ?? const [];
    final presetValues = {for (final p in presets) p.value};
    final recent = [
      for (final r in StunRecentServers.instance.items)
        if (!presetValues.contains(r)) r,
    ];
    return VarTextField(
      key: const ValueKey('stun-server'),
      value: value,
      label: getLocalText.s("Server"),
      hintText: kDefaultStunServer,
      boxedLabel: boxedLabel,
      suggestions: [for (final p in presets) p.value, ...recent],
      suggestionLabels: [
        for (final p in presets) getLocalText.s(p.label),
        ...recent,
      ],
      errorText: validStunServer(value)
          ? null
          : getLocalText.s("Enter host:port"),
      onChanged: onChanged,
    );
  }
}

/// §774 — ход и итог STUN-проверки: внешний адрес, задержка, NAT, вердикт.
/// Тексты — как у лаунчера.
class StunResultView extends StatelessWidget {
  const StunResultView({super.key, this.progress, this.result});

  /// Последняя фаза идущей проверки; `null` — проверка не идёт.
  final StunProgress? progress;

  /// Итог (успешный); `null` — итога ещё нет.
  final StunResult? result;

  /// §774 — текст отказа проверки: сервер не ответил (бюджет клиента или
  /// таймаут ядра) — своя строка вместо сырого текста; иначе — текст ядра.
  static String errorText(StunResult r) => r.noAnswer
      ? getLocalText.s("No answer from the STUN server.")
      : r.error;

  /// §778 — строка истории вкладки STUN: сервер · путь; итог — адрес и
  /// короткий тип NAT, ошибка — её текст.
  static HistoryRowData historyRow(StunCheckRecord r) {
    final through =
        r.through.isEmpty ? getLocalText.s("Core: routing rules") : r.through;
    final res = r.result;
    if (res == null) {
      return HistoryRowData(
        title: '${r.server} · $through',
        summary: r.error,
        at: r.at,
        outcome: CheckOutcome.error,
      );
    }
    final known = res.natTypeSupported &&
        !(res.partial && res.mapping == NatKind.unknown);
    final verdict = known ? natVerdict(res.mapping, res.filtering) : NatVerdict.unknown;
    final type = switch (verdict) {
      NatVerdict.open => getLocalText.s("Open NAT"),
      NatVerdict.restricted => getLocalText.s("Restricted NAT"),
      NatVerdict.symmetric => getLocalText.s("Symmetric NAT"),
      NatVerdict.unknown => '',
    };
    return HistoryRowData(
      title: '${r.server} · $through',
      summary: type.isEmpty ? res.externalAddr : '${res.externalAddr} · $type',
      at: r.at,
      outcome: !res.partial &&
              (verdict == NatVerdict.open || verdict == NatVerdict.restricted)
          ? CheckOutcome.success
          : CheckOutcome.warning,
    );
  }

  static String natKindText(NatKind k) => switch (k) {
        NatKind.endpointIndependent => getLocalText.s("endpoint-independent"),
        NatKind.addressDependent => getLocalText.s("address-dependent"),
        NatKind.addressAndPortDependent =>
          getLocalText.s("address and port dependent"),
        NatKind.unknown => getLocalText.s("unknown"),
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final r = result;
    final p = progress;
    final caption = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final addr = r?.externalAddr ?? p?.externalAddr ?? '';
    final latency = r?.latencyMs ?? p?.latencyMs ?? 0;
    final rows = <Widget>[
      if (addr.isNotEmpty)
        _row(context, getLocalText.s("External address"), addr, copy: true),
      if (latency > 0)
        _row(context, getLocalText.s("Latency"), '$latency ms'),
    ];
    if (r == null) {
      if (p != null) {
        rows.add(Text(
          switch (p.phase) {
            StunPhase.mapping => getLocalText.s("Checking NAT mapping…"),
            StunPhase.filtering => getLocalText.s("Checking NAT filtering…"),
            _ => getLocalText.s("Checking…"),
          },
          key: const ValueKey('stun-phase'),
          style: caption,
        ));
      }
    } else if (r.partial && r.mapping == NatKind.unknown) {
      // §774 — бюджет вышел до итога mapping: адрес и задержка есть, типа нет.
      rows.add(Text(
        getLocalText.s("NAT type was not determined."),
        key: const ValueKey('stun-partial'),
        style: caption,
      ));
    } else if (!r.natTypeSupported) {
      rows.add(Text(
        getLocalText.s(
            "NAT type was not determined: the server or the path does not support it."),
        style: caption,
      ));
    } else {
      rows.add(_row(context, getLocalText.s("NAT mapping"), natKindText(r.mapping)));
      rows.add(_row(
          context,
          getLocalText.s("NAT filtering"),
          // §774 — фильтрация не дождалась ответа: молчание на её запросы ядро
          // и само считает address and port dependent; вывод ниже — по mapping.
          r.partial
              ? getLocalText.s(
                  "no reply to the filtering test — treated as address and port dependent")
              : natKindText(r.filtering)));
      final (text, sev) = switch (natVerdict(r.mapping, r.filtering)) {
        NatVerdict.open => (
            getLocalText.s("Open NAT: peer-to-peer calls and games work."),
            BannerSeverity.success
          ),
        NatVerdict.restricted => (
            getLocalText.s("Restricted NAT: calls and games usually work."),
            BannerSeverity.success
          ),
        NatVerdict.symmetric => (
            getLocalText.s(
                "Symmetric NAT: peer-to-peer calls and games may fail or go through relays."),
            BannerSeverity.warning
          ),
        NatVerdict.unknown => (
            getLocalText.s("NAT type is unknown."),
            BannerSeverity.info
          ),
      };
      rows.add(Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(
          text,
          key: const ValueKey('stun-verdict'),
          style: theme.textTheme.bodyMedium?.copyWith(
            color: sev == BannerSeverity.info
                ? null
                : bannerIconColor(context, sev),
          ),
        ),
      ));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: rows,
    );
  }

  Widget _row(BuildContext context, String key, String value,
      {bool copy = false}) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          SizedBox(
            width: 130,
            child: Text(
              key,
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
          Expanded(child: SelectableText(value)),
          if (copy)
            IconButton(
              tooltip: getLocalText.s("Copy"),
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.copy, size: 18),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: value));
                ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                  SnackBar(content: Text(getLocalText.s("Copied"))),
                );
              },
            ),
        ],
      ),
    );
  }
}
