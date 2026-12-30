import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/ai_chat/api_call_class.dart';
import '../../services/ai_chat/batch_parts.dart';
import '../../services/ai_chat/batch_runner.dart';
import '../../services/ai_chat/chat_controller.dart';
import '../../services/ai_chat/data_kinds.dart';
import '../../services/ai_chat/own_model.dart';
import '../../services/ai_chat/risky_calls.dart';
import '../../services/own_access.dart';
import '../../services/ai_chat/secret_labels.dart';
import '../../services/ai_chat/step_guard.dart' show AiGuardPhase;
import '../../services/format_utils.dart' show formatTimeHm;
import '../../services/l10n/locale_controller.dart';
import '../../services/project_links.dart';
import '../../services/url_launcher.dart' as ul;
import 'ai_chat_ask_server.dart';
import 'ai_chat_code_view.dart';
import 'ai_chat_delete_loss.dart';
import 'ai_chat_path_text.dart';
import 'ai_chat_step.dart';
import 'ai_chat_text.dart';

/// Рамка карточки чата.
class AiCardFrame extends StatelessWidget {
  const AiCardFrame({super.key, required this.children, this.danger = false});

  final List<Widget> children;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: danger
            ? Color.alphaBlend(
                cs.error.withValues(alpha: 0.12), cs.surfaceContainerLow)
            : cs.surfaceContainerLow,
        border: Border.all(
            color: danger ? cs.error : cs.outlineVariant,
            width: danger ? 1.5 : 1),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, children: children),
    );
  }
}

Widget _title(BuildContext context, String text, {bool danger = false}) {
  final cs = Theme.of(context).colorScheme;
  return Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(children: [
      if (danger) ...[
        Icon(Icons.warning_amber_rounded, size: 22, color: cs.error),
        const SizedBox(width: 8),
      ],
      Expanded(
        child: Text(text,
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(color: danger ? cs.error : null)),
      ),
    ]),
  );
}

Widget _buttons(List<Widget> children) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Align(
        alignment: AlignmentDirectional.centerEnd,
        child: Wrap(
            spacing: 8, alignment: WrapAlignment.end, children: children),
      ),
    );

/// Название вида данных для человека.
String aiDataTitle(AiDataKind k) => AiDataCard._kind(k).$2;

/// Карточка данных: что бот просит прислать.
class AiDataCard extends StatelessWidget {
  const AiDataCard({super.key, required this.entry, required this.chat});

  final AiDataEntry entry;
  final AiChatController chat;

  static (IconData, String, String) _kind(AiDataKind k) => switch (k) {
        AiDataKind.config => (
            Icons.settings_outlined,
            getLocalText.s("App settings"),
            getLocalText.s("Servers with addresses, rules, subscriptions. Keys, passwords and the secret part of subscription links are cut out; a list of more than 500 servers goes with an open link."),
          ),
        AiDataKind.logs => (
            Icons.article_outlined,
            getLocalText.s("Error log"),
            getLocalText.s("May contain addresses of sites and servers."),
          ),
        AiDataKind.apps => (
            Icons.apps_outlined,
            getLocalText.s("Installed apps"),
            getLocalText.s("Names and package names."),
          ),
        AiDataKind.device => (
            Icons.phone_android_outlined,
            getLocalText.s("Device"),
            getLocalText.s("Model, Android version, L×Box version, battery optimization."),
          ),
        AiDataKind.network => (
            Icons.wifi_outlined,
            getLocalText.s("Network"),
            getLocalText.s("Network type, VPN on or off, IPv4 and IPv6, addresses in the local network, DNS. Wi-Fi names are hidden."),
          ),
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final kinds = [for (final k in AiDataKind.values) if (entry.what.contains(k)) k];
    if (entry.state != AiCardState.waiting) {
      return AiServiceLine(
        text: entry.state == AiCardState.cancelled
            ? getLocalText.s("Not sent: %s", [for (final k in kinds) _kind(k).$2].join(', '))
            : getLocalText.s("Sent: %s", [for (final k in kinds) _kind(k).$2].join(', ')),
        state: entry.state,
        ok: entry.state != AiCardState.cancelled,
      );
    }
    return AiCardFrame(children: [
      _title(context, getLocalText.s("Data request")),
      if (entry.why.isNotEmpty) Text(entry.why),
      for (final k in kinds)
        if (_kind(k) case (final icon, final name, final text))
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(icon, size: 22, color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [Text(name), Text(text, style: small)],
                ),
              ),
            ]),
          ),
      const SizedBox(height: 12),
      Wrap(spacing: 4, children: [
        Text(getLocalText.s("I agree that this data is sent to and processed on the servers of L×Box and AI services."),
            style: small),
        InkWell(
          onTap: () => ul.UrlLauncher.open(
              ProjectLinks.aiPolicyFor(LocaleController.I.effectiveTag)),
          child: Text(getLocalText.s("Learn more"),
              style: small?.copyWith(color: theme.colorScheme.primary)),
        ),
      ]),
      _buttons([
        TextButton(
          onPressed: () => chat.declineData(entry),
          child: Text(getLocalText.s("Decline")),
        ),
        FilledButton(
          onPressed: () => chat.approveData(entry),
          child: Text(getLocalText.s("Send")),
        ),
      ]),
    ]);
  }
}

/// Служебная строка: что бот сделал сам — чтение, проверка, отправка данных.
class AiServiceLine extends StatefulWidget {
  const AiServiceLine({
    super.key,
    required this.text,
    required this.state,
    this.ok = true,
    this.status,
    this.details,
    this.icon,
  });

  final String text;
  final AiCardState state;

  /// Вместо галочки: ни удача, ни сбой.
  final IconData? icon;
  final bool ok;
  final int? status;

  /// Раскрывается нажатием.
  final Widget? details;

  @override
  State<AiServiceLine> createState() => _AiServiceLineState();
}

class _AiServiceLineState extends State<AiServiceLine> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final color = cs.onSurfaceVariant;
    final text = widget.text;
    final status = widget.status;
    final line = Row(children: [
      SizedBox(
        width: 16,
        height: 16,
        child: widget.state == AiCardState.running
            ? const Padding(
                padding: EdgeInsets.all(2),
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Icon(widget.icon ?? (widget.ok ? Icons.check : Icons.close),
                size: 16,
                color: widget.icon != null
                    ? cs.onSurfaceVariant
                    : widget.ok
                        ? Colors.green
                        : cs.error),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: _withArrow(
          context,
          status == null ? text : '$text · $status',
          theme.textTheme.bodySmall?.copyWith(color: color),
          widget.details == null ? null : _open,
        ),
      ),
    ]);
    final details = widget.details;
    if (details == null) {
      return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: line);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _Unfolds(
        open: _open,
        onTap: () => setState(() => _open = !_open),
        child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4), child: line),
      ),
      if (_open)
        Container(
          margin: const EdgeInsets.only(left: 28, bottom: 8),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(8),
          ),
          child: details,
        ),
    ]);
  }
}

/// Стрелка раскрытия сразу после текста; длинный переносится, она остаётся.
/// [open] нет — раскрывать нечего.
Widget _withArrow(BuildContext context, String text, TextStyle? style, bool? open) =>
    open == null
        ? Text(text, style: style)
        : Text.rich(
            TextSpan(style: style, children: [
              // Неразрывно с последним словом: и на второй строке — за ним.
              TextSpan(text: '$text\u2060'),
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: Padding(
                  padding: const EdgeInsets.only(left: 2),
                  child: Icon(open ? Icons.expand_less : Icons.expand_more,
                      size: 18,
                      color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              ),
            ]),
          );

/// Строка, которая раскрывается нажатием: TalkBack называет её кнопкой и
/// говорит, свёрнута ли она. Чтений подряд бывает много — 36 dp.
class _Unfolds extends StatelessWidget {
  const _Unfolds({required this.open, required this.onTap, required this.child});

  final bool open;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: Semantics(
          button: true,
          expanded: open,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 36),
              child: Align(
                alignment: Alignment.centerLeft,
                heightFactor: 1,
                child: child,
              ),
            ),
          ),
        ),
      );
}

/// «Откатить всё» или ([last]) только последнюю карточку — после
/// подтверждения.
Future<void> _undoAll(BuildContext context, AiChatController chat,
    {bool last = false}) async {
  final since = last ? chat.undoLastSince : chat.undoSince;
  if (since == null) return;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(last
          ? getLocalText.s("Undo these changes?")
          : getLocalText.s("Undo all changes?")),
      content: Text(last
          ? getLocalText.s("Only the changes on this card will be undone: the settings will return to how they were at %s. What you changed yourself after that will be undone too. The VPN may drop for a moment.", formatTimeHm(since))
          : getLocalText.s("The settings will return to how they were before the assistant's first change at %s. What you changed yourself after that will be undone too. The VPN may drop for a moment.", formatTimeHm(since))),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(getLocalText.s("Cancel")),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(last
              ? getLocalText.s("Undo these")
              : getLocalText.s("Undo all")),
        ),
      ],
    ),
  );
  if (ok == true) await (last ? chat.undoLast() : chat.undoAll());
}

/// Продолжает ли [e] пачку, показанную карточкой выше.
bool aiIsLaterPart(AiChatController chat, AiRunEntry e) =>
    e.offset > 0 && !identical(aiPartsOf(chat, e).first, e);

/// Части пачки, к которой относится [e], по порядку.
List<AiRunEntry> aiPartsOf(AiChatController chat, AiRunEntry e) => [
      for (final x in chat.entries)
        if (x is AiRunEntry && x.id == e.id && identical(x.labels, e.labels)) x,
    ];

/// Пачка вызовов: чтения, сделанные без вопроса, — служебными строками,
/// остальное — одной карточкой, удаления в ней красным блоком на своём месте.
class AiRunCard extends StatelessWidget {
  const AiRunCard({super.key, required this.parts, required this.chat});

  /// Часть за частью: следующая появляется, когда выполнена прошлая.
  final List<AiRunEntry> parts;
  final AiChatController chat;

  static bool _risky(AiCall c) => AiBatchRunner.isDangerous([c]);

  /// Опасное, что спросят отдельно: блоком с кнопками.
  static bool _red(AiRunEntry e) => e.dangerous && !e.disabled;

  /// Опасное вперемешку с обычным: VPN выключают ради удаления. Ответ — обо
  /// всём сразу, кнопки под карточкой.
  static bool _mixed(AiRunEntry e) =>
      _red(e) && e.calls.any((c) => AiBatchRunner.needsCard([c]) && !_risky(c));

  /// Пачка последней частью не кончается: что будет потом.
  static String? _then(AiRunEntry e) {
    if (e.rest.isEmpty ||
        e.state != AiCardState.waiting && e.state != AiCardState.running) {
      return null;
    }
    final next = aiBatchParts(e.rest).first;
    if (next.any((c) => c.method == 'DELETE')) {
      return getLocalText.s("A deletion comes next, it will be asked about separately.");
    }
    return AiBatchRunner.isDangerous(next)
        ? getLocalText.s("A change that needs attention comes next, it will be asked about separately.")
        : getLocalText.plural("Then %d more to do.", e.rest.length);
  }

  /// Можно ли вернуть потерянное — пока решают. Об отменённом и уже
  /// возвращённом не говорится, о сделанном сказано у «Откатить всё».
  static String? _return(AiRunEntry e) {
    if (e.state == AiCardState.cancelled || e.undone) return null;
    if (!e.undoReturns) return getLocalText.s("This cannot be undone.");
    return e.state == AiCardState.done
        ? null
        : getLocalText.s("You can bring it back with “Undo all”.");
  }

  /// Что «Откатить всё» сделает с удалённым; `null` — удалённого нет или
  /// вернуть из него нечего.
  String? _undoNote() {
    final gone = [
      for (final e in parts)
        for (final (i, c) in e.calls.indexed)
          if (_risky(c) && (e.results[i]?.ok ?? false) && e.results[i]?.disable == null)
            c,
    ];
    final back = gone.where((c) => aiUndoReturns(c.method, c.path)).length;
    if (back == 0) return null;
    return back == gone.length
        ? getLocalText.s("It brings back what was deleted too.")
        : getLocalText.s("It brings back everything except what cannot be brought back.");
  }

  @override
  Widget build(BuildContext context) {
    final e = parts.first;
    if (!e.changes && e.state != AiCardState.waiting) {
      return Column(children: [
        for (final (i, c) in e.calls.indexed)
          // Согласие спрашивает карточка: для человека это не ошибка.
          if (!(e.results[i]?.needsConsent ?? false))
            AiServiceLine(
              text: aiPresent(e.labels, c.label),
              state: e.state == AiCardState.running && e.results[i] == null
                  ? AiCardState.running
                  : AiCardState.done,
              ok: e.results[i]?.ok ?? false,
              status: e.results[i]?.status,
              details: AiStepDetails(entry: e, index: i, chat: chat),
            ),
      ]);
    }
    final small = Theme.of(context)
        .textTheme
        .bodySmall
        ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
    final last = parts.last;
    final ended =
        last.state == AiCardState.done || last.state == AiCardState.cancelled;
    final undo = parts.any(chat.offersUndo);
    return AiCardFrame(children: [
      _title(
          context,
          parts.any((e) => e.changes)
              ? getLocalText.s("Changes")
              : getLocalText.s("Checks")),
      for (final e in parts) ..._part(context, e),
      if (ended && last.rest.isNotEmpty)
        ..._rows(_skipped(last), 0, last.rest.length),
      if (_then(last) case final text?)
        Padding(
            padding: const EdgeInsets.only(top: 8), child: Text(text, style: small)),
      if (!_red(last) || _mixed(last)) ..._answer(context, last),
      if (undo) ...[
        _buttons([
          if (parts.any(chat.offersUndoLast))
            TextButton(
              onPressed: chat.canUndo
                  ? () => _undoAll(context, chat, last: true)
                  : null,
              child: Text(getLocalText.s("Undo these")),
            ),
          TextButton.icon(
            icon: const Icon(Icons.undo, size: 18),
            label: Text(getLocalText.s("Undo all")),
            onPressed: chat.canUndo ? () => _undoAll(context, chat) : null,
          ),
        ]),
        if (_undoNote() case final text?)
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Text(text, textAlign: TextAlign.end, style: small),
          ),
      ],
    ]);
  }

  /// До этих вызовов дело не дошло.
  static AiRunEntry _skipped(AiRunEntry e) =>
      AiRunEntry(e.id, e.rest, '', e.labels, AiCardState.cancelled)
        ..offset = e.offset + e.calls.length;

  /// Строки вызовов с [from] до [to]. Ключ — номер в пачке: раскрытая строка
  /// остаётся собой, когда карточка дописывается.
  List<Widget> _rows(AiRunEntry e, int from, int to) => [
        for (var i = from; i < to; i++)
          _CallRow(
              key: ValueKey(e.offset + i),
              index: i,
              call: e.calls[i],
              entry: e,
              chat: chat),
      ];

  List<Widget> _part(BuildContext context, AiRunEntry e) {
    if (!_red(e)) return _rows(e, 0, e.calls.length);
    if (!_mixed(e)) {
      return [
        _block(context, e, 0, e.calls.length, [
          ..._loss(context, e),
          ..._answer(context, e),
        ]),
      ];
    }
    final out = <Widget>[];
    final end = e.calls.lastIndexWhere(_risky);
    for (var i = 0; i < e.calls.length;) {
      var to = i + 1;
      while (to < e.calls.length && _risky(e.calls[to]) == _risky(e.calls[i])) {
        to++;
      }
      if (_risky(e.calls[i])) {
        out.add(_block(
            context, e, i, to, [if (to > end) ..._loss(context, e)]));
      } else {
        out.addAll(_rows(e, i, to));
      }
      i = to;
    }
    return out;
  }

  Widget _block(BuildContext context, AiRunEntry e, int from, int to,
          List<Widget> tail) =>
      Padding(
        key: ValueKey('red ${e.offset + from}'),
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: AiCardFrame(danger: true, children: [
          _title(
            context,
            e.calls.sublist(from, to).any((c) => c.method == 'DELETE')
                ? getLocalText.s("Deletion")
                : getLocalText.s("Needs attention"),
            danger: true,
          ),
          ..._rows(e, from, to),
          ...tail,
        ]),
      );

  /// Что пропадёт и вернётся ли оно. Что пропадёт — только пока решают; о
  /// сделанном говорит строка у «Откатить всё», здесь — лишь когда её нет.
  List<Widget> _loss(BuildContext context, AiRunEntry e) {
    final asks = e.state == AiCardState.waiting;
    final back = asks || _undoNote() == null ? _return(e) : null;
    final lost = [
      if (asks) ...[
        for (final c in e.calls) ?aiDeleteLoss(c),
        if (e.lost.isNotEmpty) aiPresent(e.labels, e.lost),
      ],
    ].join('\n');
    if (lost.isEmpty && back == null) return const [];
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme.bodyMedium;
    return [
      const Divider(),
      if (lost.isNotEmpty) ...[
        Text(getLocalText.s("What will be lost"),
            style: const TextStyle(fontWeight: FontWeight.w500)),
        Text(lost,
            style: text?.copyWith(color: cs.onSurfaceVariant)),
      ],
      if (back != null)
        Text(back,
            style: text?.copyWith(
                color: e.undoReturns ? cs.onSurfaceVariant : cs.error)),
    ];
  }

  /// Вопрос о части [e] и кнопки — или что ответили.
  List<Widget> _answer(BuildContext context, AiRunEntry e) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    if (e.state == AiCardState.cancelled) {
      return [
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(getLocalText.s("Cancelled"),
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: cs.onSurfaceVariant)),
        ),
      ];
    }
    if (e.state != AiCardState.waiting) return const [];
    // Три кнопки с обычными полями в строку на узком экране не входят.
    const tight = EdgeInsets.symmetric(horizontal: 12);
    return [
      if (e.canDisable)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text([
            getLocalText.s("You can disable it instead and enable it again later."),
            if (e.calls.length > 1)
              getLocalText.s("The other changes will be applied."),
          ].join(' ')),
        ),
      if (e.noRollback && e.changes)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
              getLocalText.s("If the connection to the assistant is lost after this, the changes will not be undone automatically."),
              style: theme.textTheme.bodyMedium?.copyWith(color: cs.error)),
        ),
      _buttons([
        TextButton(
          onPressed: () => chat.cancelRun(e),
          child: Text(getLocalText.s("Cancel")),
        ),
        if (e.canDisable)
          OutlinedButton(
            style: OutlinedButton.styleFrom(padding: tight),
            onPressed: () => chat.disableRun(e),
            child: Text(getLocalText.s("Disable")),
          ),
        FilledButton(
          style: _red(e)
              ? FilledButton.styleFrom(
                  backgroundColor: cs.error,
                  foregroundColor: cs.onError,
                  padding: e.canDisable ? tight : null)
              : null,
          onPressed: () => chat.approveRun(e),
          child: Text(e.deletesOnly
              ? getLocalText.s("Delete")
              : e.changes
                  ? getLocalText.s("Apply all")
                  : getLocalText.s("Allow")),
        ),
      ]),
    ];
  }
}

/// Чем занято приложение после изменений; `null` — ничем.
String? aiGuardStatus(AiGuardPhase p) => switch (p) {
      AiGuardPhase.idle => null,
      AiGuardPhase.inLine => getLocalText.s(
          "Waiting until another conversation finishes changing the settings…"),
      AiGuardPhase.checking =>
        getLocalText.s("Checking the connection to the assistant…"),
      AiGuardPhase.waitingNetwork =>
        getLocalText.s("Waiting for the network to check the connection…"),
      AiGuardPhase.restoring => getLocalText.s("Undoing the changes…"),
    };

/// Почему писать в разговор больше нельзя.
String aiReadOnlyText(AiReadOnly why) => switch (why) {
      AiReadOnly.old =>
        getLocalText.s("The last message is more than 30 days old. This conversation can only be read."),
      AiReadOnly.gone =>
        getLocalText.s("The server no longer keeps this conversation. It can only be read."),
      AiReadOnly.code =>
        getLocalText.s("This conversation was held with another promo code or key. It can only be read."),
      AiReadOnly.broken =>
        getLocalText.s("The file of this conversation is damaged and cannot be read."),
    };

String aiAsksFirstText() =>
    getLocalText.s("Your own model will ask before every change. You can change this in the chat settings.");

String aiSavedText(AiSavedEntry e) => switch (e.until) {
      _ when e.elsewhere =>
        getLocalText.s("Another conversation has changed the settings since. “Undo all” is there now."),
      null => getLocalText.s("Settings saved. You can bring them back with Undo all."),
      final at =>
        getLocalText.s("The settings were kept until %s.", formatTimeHm(at)),
    };

String aiUndoneText(AiUndoneEntry e) => [
      e.all
          ? getLocalText.s("All changes were undone.")
          : e.last
          ? getLocalText.s("The changes from the last card were undone.")
          : e.deleted
          ? getLocalText.s("The connection to the assistant was lost, the changes made in a deleted conversation were undone.")
          : getLocalText.s("The connection to the assistant was lost, the changes were undone."),
      if (e.note.isNotEmpty) e.note,
    ].join(' ');

/// Строка в переписке: изменения отменены.
class AiUndoneLine extends StatelessWidget {
  const AiUndoneLine({super.key, required this.entry});

  final AiUndoneEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final gray = theme.colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.undo, size: 16, color: gray),
        const SizedBox(width: 8),
        Expanded(
          child: Text(aiUndoneText(entry),
              style: theme.textTheme.bodySmall?.copyWith(color: gray)),
        ),
      ]),
    );
  }
}

class _CallRow extends StatefulWidget {
  const _CallRow({
    super.key,
    required this.index,
    required this.call,
    required this.entry,
    required this.chat,
  });

  final int index;
  final AiCall call;
  final AiRunEntry entry;
  final AiChatController chat;

  AiCallResult? get result => entry.results[index];
  AiSecretLabels get labels => entry.labels;
  AiCardState get state => entry.state;

  /// Изменение отменено откатом: галочка говорила бы «действует».
  bool get undone => entry.undone;

  @override
  State<_CallRow> createState() => _CallRowState();
}

class _CallRowState extends State<_CallRow> {
  bool _open = false;

  /// Текст ошибки из ответа обработчика.
  static String? _errorOf(int status, Object? body) {
    if (status < 400) return null;
    final e = body is Map ? body['error'] : null;
    if (e is Map && e['message'] != null) return '${e['message']}';
    return e == null ? 'HTTP $status' : '$e';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final c = widget.call;
    final access = aiOwnAccess(c);
    final r = widget.result;
    final gray = theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant);
    final uses = <String>{
      for (final u in widget.labels.usesOf(c.api, c.body))
        u.host.isEmpty
            ? getLocalText.s("uses key: %s", aiSecretName(u.secret))
            : getLocalText.s("uses key: %1\$s → %2\$s", aiSecretName(u.secret), u.host),
      if (access.contains(OwnAccess.remoteLogin) ||
          access.contains(OwnAccess.runsProgram))
        getLocalText.s("adds remote access to this phone or a program to run"),
      if (access.contains(OwnAccess.ownFolder))
        getLocalText
            .s("lets a server write files into a folder of its choice on this phone"),
    };
    final errors = <String>[
      if (r != null && !r.skipped)
        ?_errorOf(r.disable?.status ?? r.status, r.disable?.body ?? r.body),
      if (r?.rebuild case final b?) ?_errorOf(b.status, b.body),
    ];
    final any = AiStepDetails.any(widget.entry, widget.index);
    final row = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
              width: 26,
              child: Text('${widget.entry.offset + widget.index + 1}',
                  style: TextStyle(color: cs.onSurfaceVariant))),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(c.label.isEmpty
                    ? '${c.method} ${c.path}'
                    : aiPresent(widget.labels, c.label)),
                _withArrow(
                  context,
                  // Выключили вместо удаления — так и написано.
                  r?.disable != null
                      ? [
                          getLocalText.s("Disabled"),
                          ['PATCH', aiPresent(widget.labels, c.path)].join(' '),
                          r!.disable!.status,
                        ].join(' · ')
                      : '${c.method} ${aiPresent(widget.labels, c.api)}'
                          '${r == null || r.skipped ? '' : ' · ${r.status}'}',
                  gray,
                  any ? _open : null,
                ),
                for (final u in uses) Text(u, style: gray?.copyWith(color: cs.error)),
                for (final x in errors)
                  Text(aiPresent(widget.labels, x),
                      style: gray?.copyWith(color: cs.error)),
              ],
            ),
          ),
          if (r != null)
            r.skipped
                ? Icon(Icons.remove, size: 20, color: cs.onSurfaceVariant)
                : widget.undone && r.ok
                    ? Icon(Icons.undo, size: 20, color: cs.onSurfaceVariant)
                    : Icon(r.ok ? Icons.check : Icons.close,
                        size: 20, color: r.ok ? Colors.green : cs.error)
          else if (widget.state == AiCardState.cancelled)
            Icon(Icons.remove, size: 20, color: cs.onSurfaceVariant)
          else if (widget.state == AiCardState.running)
            const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2)),
        ]);
    if (!any) {
      return Padding(
          padding: const EdgeInsets.symmetric(vertical: 5), child: row);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _Unfolds(
        open: _open,
        onTap: () => setState(() => _open = !_open),
        child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 5), child: row),
      ),
      if (_open)
        Padding(
          padding: const EdgeInsets.only(left: 26, bottom: 6),
          child: AiStepDetails(
              entry: widget.entry,
              index: widget.index,
              chat: widget.chat,
              path: false),
        ),
    ]);
  }
}

/// Плашка: лимит, нет связи, код отозван.
class AiNoticeCard extends StatelessWidget {
  const AiNoticeCard({super.key, required this.entry, required this.chat});

  final AiNoticeEntry entry;
  final AiChatController chat;

  static String _limitText(AiNoticeEntry e) {
    final at = e.retryAt;
    if (at == null) return e.message;
    final time = formatTimeHm(at);
    if (e.kind == AiNoticeKind.hourLimit) {
      return getLocalText.s("You have sent %1\$d messages in an hour. You can write again at %2\$s.", e.limit ?? 100, time);
    }
    final now = DateTime.now();
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    return at.isBefore(tomorrow)
        ? getLocalText.s("The assistant has reached its limit for today. It will be back at %s.", time)
        : getLocalText.s("The assistant has reached its limit for today. It will be back tomorrow at %s.", time);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final e = entry;
    final closed = chat.closed && identical(chat.entries.lastOrNull, e);
    final red = e.kind == AiNoticeKind.revoked;
    final (icon, text) = switch (e.kind) {
      AiNoticeKind.offline => (
          Icons.cloud_off_outlined,
          e.compress
              ? getLocalText.s("No connection to the chat server. It is not known yet whether the conversation is compressed.")
              : getLocalText.s("No connection to the chat server. Your message is not lost."),
        ),
      AiNoticeKind.upstream => (
          Icons.cloud_off_outlined,
          getLocalText.s("The assistant did not answer. Your message is not lost."),
        ),
      AiNoticeKind.interrupted => (
          Icons.info_outline,
          getLocalText.s("The app was closed while the assistant was working."),
        ),
      AiNoticeKind.hourLimit ||
      AiNoticeKind.dayLimit =>
        (Icons.hourglass_empty, _limitText(e)),
      AiNoticeKind.codeLimit => (
          Icons.hourglass_empty,
          getLocalText.s("The limit of this promo code is used up."),
        ),
      AiNoticeKind.revoked => (
          Icons.key_off_outlined,
          getLocalText.s("Your promo code was revoked. The chat is closed on this device."),
        ),
      AiNoticeKind.ownModel when e.noConnection => (
          Icons.cloud_off_outlined,
          aiNoLinkText(_provider, e.path),
        ),
      AiNoticeKind.ownModel => (
          Icons.error_outline,
          [
            e.message,
            if (e.detail.isNotEmpty)
              e.model.isEmpty ? e.detail : '${e.model}: ${e.detail}',
          ].join('\n'),
        ),
      AiNoticeKind.message => (Icons.info_outline, e.message),
      AiNoticeKind.undoFailed => (
          Icons.cloud_off_outlined,
          getLocalText.s("The connection to the assistant was lost, and the changes could not be undone."),
        ),
      AiNoticeKind.undoAllFailed || AiNoticeKind.undoLastFailed => (
          Icons.info_outline,
          getLocalText.s("The changes could not be undone."),
        ),
      AiNoticeKind.stillOffline => (
          Icons.cloud_off_outlined,
          getLocalText.s("The changes were undone, but there is still no connection to the assistant."),
        ),
      AiNoticeKind.undoAsk => (
          Icons.cloud_off_outlined,
          getLocalText.s("There is no connection to the assistant after its changes. The settings have changed since then: undoing will remove those edits too."),
        ),
      AiNoticeKind.undoAskPlain => (
          Icons.cloud_off_outlined,
          getLocalText.s("There is no connection to the assistant after its changes."),
        ),
    };
    final action = closed
        ? (getLocalText.s("Turn on the chat again"), chat.enterAnotherCode)
        : switch (e.kind) {
            AiNoticeKind.offline ||
            AiNoticeKind.stillOffline ||
            AiNoticeKind.upstream ||
            AiNoticeKind.codeLimit ||
            AiNoticeKind.ownModel =>
              (getLocalText.s("Try again"), chat.retry),
            AiNoticeKind.interrupted =>
              (getLocalText.s("Continue"), chat.retry),
            AiNoticeKind.hourLimit || AiNoticeKind.dayLimit when !chat.locked =>
              (getLocalText.s("Try again"), chat.retry),
            AiNoticeKind.undoFailed =>
              (getLocalText.s("Try again"), chat.undoStep),
            AiNoticeKind.undoAllFailed =>
              (getLocalText.s("Try again"), chat.undoAll),
            AiNoticeKind.undoLastFailed =>
              (getLocalText.s("Try again"), chat.undoLast),
            AiNoticeKind.undoAsk ||
            AiNoticeKind.undoAskPlain =>
              (getLocalText.s("Undo changes"), chat.undoStep),
            _ => null,
          };
    final fg = red ? cs.onErrorContainer : cs.onSurface;
    // Кнопок бывает несколько, одна под другой.
    final link = TextButton.styleFrom(
      padding: EdgeInsets.zero,
      minimumSize: const Size(64, 40),
      alignment: AlignmentDirectional.centerStart,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: red ? cs.errorContainer : cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 22, color: fg),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(text, style: TextStyle(color: fg)),
            if (e.kind == AiNoticeKind.ownModel && !e.noConnection)
              if (e.path case final p?)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(getLocalText.s("Request path: %s", aiPathWhole(p)),
                      style: Theme.of(context)
                          .textTheme
                          .bodySmall
                          ?.copyWith(color: cs.onSurfaceVariant)),
                ),
            // Один вопрос вместо прочих кнопок: они останутся после «Не сейчас».
            if (e.askServer) ...[
              const SizedBox(height: 12),
              AiAskServer(
                name: chat.ownModel?.serverService?.name ?? '',
                onYes: chat.busy ? null : () => unawaited(chat.goViaServer(e)),
                onNo: chat.busy ? null : () => chat.notViaServer(e),
              ),
            ],
            if (e.kind == AiNoticeKind.ownModel)
              if (e.retryAt case final at?) _RetryIn(at),
            if (e.noConnection)
              if (aiPathOpen(e.path) case final o?)
                TextButton(
                  style: link,
                  onPressed: () => o.go(context),
                  child: Text(o.label),
                ),
            if (action != null && !e.askServer)
              TextButton(
                style: link.copyWith(
                    foregroundColor: red
                        ? WidgetStatePropertyAll(cs.onErrorContainer)
                        : null),
                onPressed: chat.busy ? null : action.$2,
                child: Text(action.$1),
              ),
            if (e.kind == AiNoticeKind.stillOffline && chat.canUndoEarlier)
              TextButton(
                style: link,
                onPressed: () => _undoAll(context, chat),
                child: Text(getLocalText.s("Undo all")),
              ),
            if (e.modelLimit &&
                chat.ownOn &&
                chat.ownModel!.provider.limitsPage.isNotEmpty) ...[
              TextButton(
                style: link,
                onPressed: () => ul.UrlLauncher.open(
                    chat.ownModel!.provider.limitsPage),
                child: Text(getLocalText.s(
                    "Your limits at %s", chat.ownModel!.provider.name)),
              ),
            ],
            if (e.kind == AiNoticeKind.ownModel && chat.ownOn && !e.askServer)
              TextButton(
                style: link,
                onPressed: chat.busy
                    ? null
                    : chat.hasPromo
                        ? chat.backToRegular
                        : () => _enterPromo(context),
                child: Text(chat.hasPromo
                    ? getLocalText.s("Use the promo code")
                    : getLocalText.s("Enter promo code")),
              ),
          ]),
        ),
      ]),
    );
  }

  String get _provider =>
      (chat.ownModel?.provider ?? aiProviders.first).title;

  /// Промокод открывает обычный режим: вопрос уходит уже в нём.
  Future<void> _enterPromo(BuildContext context) async {
    final entered = await Navigator.of(context).push<bool>(
        MaterialPageRoute(builder: (_) => AiChatPromoScreen(chat: chat)));
    if (entered == true) await chat.retry();
  }
}

/// Срок повтора идёт вниз на глазах.
class _RetryIn extends StatefulWidget {
  const _RetryIn(this.at);

  final DateTime at;

  @override
  State<_RetryIn> createState() => _RetryInState();
}

class _RetryInState extends State<_RetryIn> {
  late final _tick = Timer.periodic(const Duration(seconds: 1), (t) {
    if (!widget.at.isAfter(DateTime.now())) t.cancel();
    setState(() {});
  });

  @override
  void initState() {
    super.initState();
    _tick;
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(aiRetryText(widget.at)),
      );
}

String aiCompressedText(AiCompressOutcome o) => switch (o) {
      AiCompressOutcome.done => getLocalText.s("Conversation compressed"),
      AiCompressOutcome.short =>
        getLocalText.s("The conversation is short already"),
      AiCompressOutcome.already =>
        getLocalText.s("The conversation is compressed already"),
      AiCompressOutcome.busy => getLocalText.s("Answer the assistant first"),
      AiCompressOutcome.failed =>
        getLocalText.s("Could not compress. The conversation has not changed."),
    };

String aiTeamName() => getLocalText.s("L×Box team");

/// Сообщение от команды: пришло само, поэтому с подписью и временем.
class AiTeamCard extends StatelessWidget {
  const AiTeamCard({
    super.key,
    required this.entry,
    required this.when,
    this.buttons,
    this.name,
    this.about,
    this.fresh = false,
  });

  /// О чём это, строкой над словами.
  final String? about;

  /// `null` — [aiTeamName].
  final String? name;

  /// Точка: этого человек ещё не видел.
  final bool fresh;

  final AiMessageEntry entry;
  final String when;
  final Widget? buttons;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AiCardFrame(children: [
      Wrap(
        spacing: 12,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            Text(name ?? aiTeamName(), style: theme.textTheme.titleSmall),
            if (fresh)
              const Padding(
                padding: EdgeInsetsDirectional.only(start: 8),
                child: Icon(Icons.circle, size: 10, color: Colors.orange),
              ),
          ]),
          Text(when,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ],
      ),
      if (about case final a?)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(a,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ),
      const SizedBox(height: 6),
      AiChatText(aiPresent(entry.labels, entry.text)),
      ?buttons,
    ]);
  }
}

/// Слова человека.
class AiUserBubble extends StatelessWidget {
  const AiUserBubble(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      constraints:
          BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.78),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: cs.primaryContainer,
        borderRadius: const BorderRadiusDirectional.only(
          topStart: Radius.circular(18),
          topEnd: Radius.circular(18),
          bottomStart: Radius.circular(18),
          bottomEnd: Radius.circular(4),
        ),
      ),
      child: SelectableText(text,
          style: TextStyle(color: cs.onPrimaryContainer, fontSize: 15)),
    );
  }
}

/// «Как вам разговор?» — через полчаса тишины, один раз за разговор.
class AiRatingCard extends StatefulWidget {
  const AiRatingCard({super.key, required this.entry, required this.chat});

  final AiRatingEntry entry;
  final AiChatController chat;

  @override
  State<AiRatingCard> createState() => _AiRatingCardState();
}

class _AiRatingCardState extends State<AiRatingCard> {
  bool _sending = false;

  /// Нажатие и есть оценка: слов карточка не спрашивает.
  Future<void> _rate(bool good) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _sending = true);
    final ok = await widget.chat.rate(widget.entry, good: good);
    if (mounted) setState(() => _sending = false);
    if (!ok) {
      messenger.showSnackBar(SnackBar(
          content: Text(getLocalText.s("The rating was not sent. Try again later."))));
    }
  }

  Widget _choice(bool good, IconData icon, String label, bool free) =>
      OutlinedButton.icon(
          icon: Icon(icon, size: 18),
          label: Text(label),
          onPressed: free ? () => unawaited(_rate(good)) : null);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (widget.entry.good case final good?) {
      final gray = theme.colorScheme.onSurfaceVariant;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(children: [
          Icon(good ? Icons.thumb_up : Icons.thumb_down, size: 16, color: gray),
          const SizedBox(width: 8),
          Expanded(
            child: Text(getLocalText.s("Thank you, the rating is sent"),
                style: theme.textTheme.bodySmall?.copyWith(color: gray)),
          ),
        ]),
      );
    }
    final free =
        !_sending && !widget.chat.busy && widget.chat.readOnly == null;
    return AiCardFrame(children: [
      Text(getLocalText.s("How was the conversation?")),
      const SizedBox(height: 10),
      Wrap(spacing: 10, runSpacing: 8, children: [
        _choice(true, Icons.thumb_up_outlined, getLocalText.s("Good"), free),
        _choice(false, Icons.thumb_down_outlined, getLocalText.s("Bad"), free),
      ]),
    ]);
  }
}
