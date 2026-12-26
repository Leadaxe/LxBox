import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show NumberFormat;

import '../../services/ai_chat/link_check.dart';
import '../../services/ai_chat/model_path.dart';
import '../../services/debug/debug_registry.dart';
import '../../services/l10n/locale_controller.dart';
import '../../services/nudges/nudge_nav.dart';

/// Куда ведёт совет: слова кнопки и что она открывает.
typedef AiPathOpen = ({String label, void Function(BuildContext) go});

/// Путь для строки проверки: «через Нидерланды», «без VPN».
String aiPathVia(AiModelPath p) => switch (p.kind) {
      AiPathKind.vpnOff => getLocalText.s("without VPN"),
      AiPathKind.exit =>
        getLocalText.s("via %s", p.exit.isEmpty ? p.directionName : p.exit),
      AiPathKind.direct => getLocalText.s("via %s", 'Direct'), // l10n-exempt: как на главном экране
      AiPathKind.outside => getLocalText.s("past the VPN"),
      AiPathKind.server => getLocalText.s("through the L×Box server"),
      AiPathKind.blocked => getLocalText.s("blocked by a rule"),
      AiPathKind.unknown => getLocalText.s("path unknown"),
    };

/// То же с Направлением: «через Нидерланды · VPN ①».
String aiPathWhole(AiModelPath p) => [
      aiPathVia(p),
      if (p.kind == AiPathKind.exit &&
          p.exit.isNotEmpty &&
          p.directionName.isNotEmpty)
        p.directionName,
      if (p.pool > 0) getLocalText.plural("pool of %d servers", p.pool),
    ].join(' · ');

/// Нет связи с поставщиком [name]: полная фраза для чата. [p] нет — путь ещё
/// не узнали.
String aiNoLinkText(String name, AiModelPath? p) => switch (p?.kind) {
      null || AiPathKind.server =>
        getLocalText.s("No connection to %s.", name),
      AiPathKind.exit when p!.directionName.isNotEmpty && p.exit.isNotEmpty =>
        getLocalText.s("No connection to %1\$s through “%2\$s” (Direction %3\$s). Choose another server.",
            name, p.exit, p.directionName),
      AiPathKind.exit => getLocalText.s("No connection to %1\$s through “%2\$s”. Choose another server.",
          name, p!.exit.isEmpty ? p.directionName : p.exit),
      AiPathKind.unknown =>
        getLocalText.s("No connection to %s through the VPN. Choose another server.", name),
      AiPathKind.direct =>
        getLocalText.s("No connection to %s directly, without the VPN. A routing rule says so: choose a Direction in it.", name),
      AiPathKind.outside =>
        getLocalText.s("No connection to %s directly, without the VPN. The VPN does not carry L×Box now: check the VPN mode and the app list.", name),
      AiPathKind.vpnOff =>
        getLocalText.s("No connection to %s. Try turning on the VPN.", name),
      AiPathKind.blocked => getLocalText.s("A routing rule blocks %s.", name),
    };

/// То же советом: на экране проверки «нет связи» и путь уже сказаны строкой.
String aiNoLinkAdvice(AiModelPath p) => switch (p.kind) {
      AiPathKind.exit when p.directionName.isNotEmpty =>
        getLocalText.s("Choose another server in the Direction %s.", p.directionName),
      AiPathKind.exit || AiPathKind.unknown =>
        getLocalText.s("Choose another server."),
      AiPathKind.direct =>
        getLocalText.s("A routing rule sends it past the VPN: choose a Direction in it."),
      AiPathKind.outside =>
        getLocalText.s("The VPN does not carry L×Box now: check the VPN mode and the app list."),
      AiPathKind.vpnOff => getLocalText.s("Try turning on the VPN."),
      AiPathKind.blocked => getLocalText.s("Change the routing rule."),
      AiPathKind.server => '',
    };

/// Кнопка к совету; `null` — открывать нечего.
AiPathOpen? aiPathOpen(AiModelPath? p) {
  AiPathOpen screen(String label, String route) => (
        label: label,
        go: (context) {
          final s = currentRouteScreen?.call(NudgeLinkAction('route', route));
          if (s == null) return;
          Navigator.of(context)
              .push(MaterialPageRoute<void>(builder: (_) => s));
        },
      );
  return switch (p?.kind) {
    AiPathKind.exit when p!.direction.isNotEmpty => (
        label: getLocalText.s("Open %s", p.directionName),
        // Сервер направления выбирают на главном экране.
        go: (context) {
          DebugRegistry.I.home
            ?..setSelectedGroup(p.direction)
            ..applyGroup(p.direction);
          Navigator.of(context).popUntil((r) => r.isFirst);
        },
      ),
    AiPathKind.direct || AiPathKind.blocked =>
      screen(getLocalText.s("Open rules"), 'routing/rules'),
    AiPathKind.outside =>
      screen(getLocalText.s("Open VPN settings"), 'vpn-settings/mode'),
    _ => null,
  };
}

/// Строки «Проверить»: сервер L×Box и, со своей моделью, она сама.
class AiLinkCheckView extends StatelessWidget {
  const AiLinkCheckView({
    super.key,
    required this.check,
    this.provider = '',
    this.failure,
  });

  final AiLinkCheck check;
  final String provider;

  /// Причина отказа модели словами сервера.
  final String Function(AiModelProbe)? failure;

  /// Число и единица не расходятся по строкам.
  static String _sec(Duration d) => getLocalText
      .s("%s s", NumberFormat('0.0', LocaleController.I.effectiveTag)
          .format(d.inMilliseconds / 1000))
      .replaceAll(' ', '\u00A0');

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: check,
      builder: (context, _) {
        final server = check.server, model = check.model;
        final m = getLocalText.s("%s model", provider);
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (check.running || server != null)
            server == null
                ? _line(context, null, getLocalText.s("L×Box server: checking…"))
                : _line(
                    context,
                    server.ok,
                    [
                      !server.ok
                          ? getLocalText.s("L×Box server: no connection")
                          : server.backup
                              ? getLocalText.s("L×Box server: connected by the backup address")
                              : getLocalText.s("L×Box server: connected"),
                      if (server.ok) _sec(server.took),
                      if (check.serverPath case final p?) aiPathVia(p),
                    ].join(' · ')),
          if (check.withModel && server != null)
            if (!server.ok)
              _line(context, false,
                  getLocalText.s("%s: not checked, no connection to the L×Box server", m),
                  skipped: true)
            else if (model == null)
              _line(context, null, getLocalText.s("%s: checking…", m))
            else
              _model(context, m, model),
        ]);
      });

  Widget _model(BuildContext context, String m, AiModelProbe r) {
    final path = check.modelPath;
    final via = [if (path != null) aiPathVia(path)];
    final took = [if (r.took case final t?) _sec(t)];
    if (r.lostPath != null) {
      return _line(context, false,
          [getLocalText.s("%s: no connection", m), ...via].join(' · '),
          note: path == null ? null : aiNoLinkAdvice(path),
          open: aiPathOpen(path));
    }
    final tools = r.reply.check?['tools'];
    if (tools == null) {
      // До модели не дошло: отказал или пропал сервер чата.
      final refused = r.reply.error['model_status'] != null;
      return _line(
          context,
          false,
          [
            refused
                ? getLocalText.s("%s: refused", m)
                : getLocalText.s("%s: could not be checked", m),
            if (refused) ...[...took, ...via],
          ].join(' · '),
          note: failure?.call(r));
    }
    return _line(context, tools == true,
        [getLocalText.s("%s: answers", m), ...took, ...via].join(' · '),
        // Какая ответила: при автоматическом выборе это видно только здесь.
        note: [
          if (r.reply.check?['model'] case final String name) name,
          if (tools != true)
            getLocalText.s("It cannot perform actions."),
        ].join('\n'));
  }

  /// [ok] нет — ещё идёт.
  Widget _line(BuildContext context, bool? ok, String text,
      {String? note, AiPathOpen? open, bool skipped = false}) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          width: 20,
          height: 20,
          child: ok == null
              ? const Padding(
                  padding: EdgeInsets.all(2),
                  child: CircularProgressIndicator(strokeWidth: 2))
              : Icon(
                  skipped
                      ? Icons.remove_circle_outline
                      : ok
                          ? Icons.check_circle_outline
                          : Icons.error_outline,
                  size: 20,
                  color: skipped
                      ? cs.onSurfaceVariant
                      : ok
                          ? cs.primary
                          : cs.error),
        ),
        const SizedBox(width: 10),
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(text),
            if (note != null && note.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(note,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: cs.onSurfaceVariant)),
              ),
            if (open != null)
              TextButton(
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(64, 40),
                  alignment: AlignmentDirectional.centerStart,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () => open.go(context),
                child: Text(open.label),
              ),
          ]),
        ),
      ]),
    );
  }
}
