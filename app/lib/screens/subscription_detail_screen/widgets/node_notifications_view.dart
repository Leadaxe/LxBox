import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../models/node_warning.dart';
import '../../../services/contract/contract_docs.dart';
import '../../../services/contract/registry.dart';
import '../../../services/contract/registry_warning.dart';
import '../../../services/contract/warning_codes.dart';
import '../../../services/l10n/locale_controller.dart';
import '../../../services/parser/parse_all.dart' show kDuplicatesCollapsedCode;
import '../../../services/url_launcher.dart' as ul;
import '../../../widgets/banner_palette.dart';

/// §479 — уведомления узла: один компонент на три места (секция
/// Notifications во вкладке Diagnostics §501, нижняя шторка из списка и
/// шторка отказа ввода §500). До §479 это были две разные поверхности:
/// плоский список карточек в шторке и строка-простыня наверху экрана узла —
/// одно событие выглядело по-разному в зависимости от того, откуда на него
/// посмотрели.
///
/// Логика заимствована у лаунчера (решение владельца 19.09.2026): шапка со
/// счётчиками по уровням, подразделы Errors → Warnings → Info, запись —
/// короткий заголовок, который разворачивается в разбор. Перенесена логика,
/// а не пиксели: экран телефонный, тултипов нет, и на строку уведомления
/// приходится одна строка высоты, пока её не открыли.
class NodeNotificationsView extends StatelessWidget {
  const NodeNotificationsView(this.warnings, {super.key});

  final List<NodeWarning> warnings;

  @override
  Widget build(BuildContext context) {
    final byLevel = groupWarningsBySeverity(warnings);
    // Уровень без записей раздела не получает — и в счётчике не участвует.
    final present = byLevel.entries.where((e) => e.value.isNotEmpty).toList();
    if (present.isEmpty) return const SizedBox.shrink();

    // Подзаголовок нужен, только когда уровней несколько: над единственной
    // группой он повторял бы шапку со счётчиком.
    final single = present.length == 1;
    // §572 — внутри уровня записи одного кода сворачиваются в группу.
    final items = {
      for (final e in present) e.key: groupWarningsByCode(e.value),
    };
    // Единственную плитку разворачиваем сразу: лишний тап ради одной
    // записи (или одной группы) на телефоне не окупается.
    final soleTile =
        items.values.fold<int>(0, (n, level) => n + level.length) == 1;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          // §572 — счётчики считают записи, а не группы: число совпадает со
          // значками в списках узлов.
          child: _Counters(byLevel),
        ),
        for (final entry in present) ...[
          if (!single)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
              child: _LevelHeader(entry.key),
            ),
          for (final item in items[entry.key]!)
            item.length == 1
                ? _NotificationTile(item.single, initiallyExpanded: soleTile)
                : _NotificationGroupTile(item, initiallyExpanded: soleTile),
        ],
        const SizedBox(height: 4),
      ],
    );
  }
}

/// §589 итер. 3 — коды, которые шторка НЕ сворачивает в группу (§572).
///
/// `duplicates_collapsed` (§589) у каждого выжившего узла свой: имя узла,
/// число повторов и имена слившихся записей. В общей карточке эти
/// подстановки расходятся и становятся «…» — человек не видит, что с чем
/// склеилось, а ради этого шторка и открывается.
const kUngroupedWarningCodes = {kDuplicatesCollapsedCode};

/// §572 — записи одного уровня, собранные по коду (`warningCodeOf`).
///
/// Код, встреченный дважды и больше, даёт одну группу; одиночный код и
/// рукописный класс без кода остаются отдельными элементами. Порядок — по
/// первому вхождению кода, внутри группы — исходный: список уведомлений
/// повторяет порядок разбора, и группировка его не перемешивает.
///
/// Коды из [kUngroupedWarningCodes] не сворачиваются: каждая их запись — свой
/// отдельный факт, и общая карточка с «…» вместо подстановок его теряет.
List<List<NodeWarning>> groupWarningsByCode(List<NodeWarning> level) {
  final out = <List<NodeWarning>>[];
  final byCode = <String, List<NodeWarning>>{};
  for (final w in level) {
    final code = warningCodeOf(w);
    if (code == null || kUngroupedWarningCodes.contains(code)) {
      out.add([w]);
      continue;
    }
    final known = byCode[code];
    if (known != null) {
      known.add(w);
      continue;
    }
    final fresh = [w];
    byCode[code] = fresh;
    out.add(fresh);
  }
  return out;
}

/// §572 — подстановка, которая у записей группы расходится.
const groupDiffersMark = '…'; // l10n-exempt: знак «значения разные», не текст

/// §572 — подстановки для текстов группы одним [RegistryWarning].
///
/// Значение (`path`, `value`, каждый ключ `params`) идёт как есть, если оно
/// одинаково у всех записей группы, и [groupDiffersMark], если различается:
/// разбор один на группу и не должен приписывать ей имя одного случайного
/// поля. Сборка в [RegistryWarning] — чтобы текст собрали те же
/// `message()` / `registryText` / `registryCause` / `registryFix`, что и у
/// одиночной плитки, а не второй шаблонизатор.
///
/// Записи уже замаскированы (§511). `null` — в группе нет ни одного
/// [RegistryWarning]: подстановок нет и у одиночной плитки такого класса.
RegistryWarning? mergeGroupSubstitutions(List<NodeWarning> group) {
  final subs = group.whereType<RegistryWarning>().toList();
  if (subs.isEmpty) return null;
  String? common(Iterable<String?> values) {
    final first = values.first;
    return values.every((v) => v == first) ? first : groupDiffersMark;
  }

  final keys = {for (final r in subs) ...r.params.keys};
  final shownKeys = {for (final r in subs) ...r.displayParams.keys};
  return RegistryWarning(
    code: subs.first.code,
    path: common(subs.map((r) => r.path)),
    value: common(subs.map((r) => r.value)),
    params: {
      for (final k in keys)
        // Ключ, которого у части записей нет, — тоже расхождение.
        k: common(subs.map((r) => r.params[k])) ?? groupDiffersMark,
    },
    displayParams: {
      for (final k in shownKeys)
        k: common(subs.map((r) => r.shownParams[k])) ?? groupDiffersMark,
    },
  );
}

/// Предупреждения по уровням, старшее первым. Порядок ключей — порядок
/// разделов; пустые уровни остаются в карте (счётчик их пропускает сам).
Map<WarningSeverity, List<NodeWarning>> groupWarningsBySeverity(
    List<NodeWarning> warnings) {
  return {
    for (final level in const [
      WarningSeverity.error,
      WarningSeverity.warning,
      WarningSeverity.info,
    ])
      level: warnings.where((w) => w.severity == level).toList(),
  };
}

/// `✖ 1 · ⚠ 2 · ⓘ 3` — нулевые уровни не показываются: «0 ошибок» читается
/// как ошибка, которую не смогли назвать.
class _Counters extends StatelessWidget {
  const _Counters(this.byLevel);

  final Map<WarningSeverity, List<NodeWarning>> byLevel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final parts = <Widget>[];
    for (final e in byLevel.entries) {
      if (e.value.isEmpty) continue;
      final (color, icon) = warningSeverityStyle(context, e.key);
      if (parts.isNotEmpty) {
        parts.add(Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          // l10n-exempt: разделитель счётчиков, не текст
          child: Text('·', style: theme.textTheme.bodySmall),
        ));
      }
      parts.addAll([
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 3),
        Text(
          '${e.value.length}', // l10n-exempt: число рядом со значком уровня
          style: theme.textTheme.bodySmall?.copyWith(color: color),
        ),
      ]);
    }
    return Row(mainAxisSize: MainAxisSize.min, children: parts);
  }
}

/// Подзаголовок уровня — значок, цвет и имя уровня.
class _LevelHeader extends StatelessWidget {
  const _LevelHeader(this.severity);

  final WarningSeverity severity;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (color, icon) = warningSeverityStyle(context, severity);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 6),
        Text(
          severityTitle(severity),
          style: theme.textTheme.labelMedium
              ?.copyWith(color: color, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}

/// Имя уровня. `Info` — форма 1 словаря: корневой `Info` уже занят разделом
/// «Protocol and server details» экрана узла («Информация»), а здесь нужно
/// «К сведению» — то же английское слово в другом смысле (§285 collisions).
String severityTitle(WarningSeverity severity) => switch (severity) {
      WarningSeverity.error => getLocalText.s("Errors"),
      WarningSeverity.warning => getLocalText.s("Warnings"),
      WarningSeverity.info => getLocalText.s(1, "Info"),
    };

/// Одно уведомление: заголовок в одну строку и раскрывающийся разбор.
///
/// Заголовок — `message()`: у кода реестра это `title_<lang>` (короткая
/// строка про событие), у рукописного класса — его собственный текст. Он же
/// стоит в строке под узлом: две формулировки одного события расходились бы
/// при первой правке.
class _NotificationTile extends StatelessWidget {
  const _NotificationTile(this.warning, {required this.initiallyExpanded});

  final NodeWarning warning;
  final bool initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (color, icon) = warningSeverityStyle(context, warning.severity);

    final code = warningCodeOf(warning);
    // §511 l1 — значение секретного поля (атрибут `secret` реестра) маскируется
    // здесь, в общем компоненте: карточку открывают список подписки, Servers,
    // Diagnostics и главный экран, а не только лист отказа ввода.
    final w = switch (warning) {
      final RegistryWarning r => r.withSecretValueMasked(),
      final other => other,
    };
    final subst = w is RegistryWarning ? w : null;
    final path = subst?.path;

    return ExpansionTile(
      initiallyExpanded: initiallyExpanded,
      dense: true,
      leading: Icon(icon, size: 18, color: color),
      tilePadding: const EdgeInsets.symmetric(horizontal: 16),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      title: Text(
        w.message(),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodyMedium?.copyWith(color: color),
      ),
      // §561 / задача 570 — отбраковка называет свою запись источника.
      subtitle: warning.ownerName.isEmpty
          ? null
          : Text(
              getLocalText.s("Entry: %s", warning.ownerName),
              key: ValueKey('notification-owner-${warning.ownerName}'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
      children: [
        if (path != null && path.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              path, // l10n-exempt: путь поля в теле узла, wire-имя
              style: _monospace,
            ),
          ),
        // §585 — у рукописного класса без кода реестра свой текст.
        if (warning case final UnknownNodeTypeWarning u)
          Align(
            alignment: Alignment.centerLeft,
            child: Text(u.detailWith(getLocalText),
                style: theme.textTheme.bodySmall),
          ),
        ..._breakdown(context, code, registryFormOf(w),
            notApplied: !warning.applied,
            title: w.message(),
            extraDetail: switch (warning) {
              final UnknownNodeTypeWarning u => u.detailWith(getLocalText),
              _ => null,
            }),
      ],
    );
  }
}

/// §572 — несколько записей одного кода в одном уровне: одна плитка.
///
/// Заголовок — заголовок кода, справа число записей; в раскрытии — строка на
/// запись (что именно у неё случилось) и разбор один раз на всю группу.
/// Узел из Xray-JSON иначе давал семь плиток `json_field_unknown` подряд с
/// одним и тем же разбором под каждой.
class _NotificationGroupTile extends StatelessWidget {
  const _NotificationGroupTile(this.group, {required this.initiallyExpanded});

  final List<NodeWarning> group;
  final bool initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final first = group.first;
    final (color, icon) = warningSeverityStyle(context, first.severity);
    final code = warningCodeOf(first)!;
    final known = ContractRegistry.I.textFor(code) != null;
    // §511 — маска до всего остального: значение уходит и в строку записи,
    // и в подстановки текстов группы.
    final entries = [
      for (final w in group)
        switch (w) {
          final RegistryWarning r => r.withSecretValueMasked(),
          final other => other,
        },
    ];
    final subst = mergeGroupSubstitutions(entries);
    final texts = subst ??
        mergeGroupSubstitutions([for (final w in entries) ?registryFormOf(w)]);
    // Текстов кода нет (реестр не синхронизирован) — заголовком остаётся
    // `message()` первой записи, как у одиночной плитки без текстов.
    final title =
        known && subst != null ? subst.message() : entries.first.message();
    final keyBase = '${first.severity.name}-$code';

    return ExpansionTile(
      initiallyExpanded: initiallyExpanded,
      dense: true,
      leading: Icon(icon, size: 18, color: color),
      tilePadding: const EdgeInsets.symmetric(horizontal: 16),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      title: Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(color: color),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '${group.length}', // l10n-exempt: число записей группы
            key: ValueKey('notification-group-count-$keyBase'),
            style: theme.textTheme.bodySmall?.copyWith(color: color),
          ),
        ],
      ),
      children: [
        for (var i = 0; i < entries.length; i++)
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              _groupRowText(entries[i]),
              key: ValueKey('notification-group-row-$keyBase-$i'),
              style: _monospace,
            ),
          ),
        ..._breakdown(context, code, texts,
            notApplied: group.every((w) => !w.applied), title: title),
      ],
    );
  }
}

/// §572 — строка записи в группе: запись источника (§561 / задача 570 — у
/// отбраковок разных записей подзаголовка `Entry:` у группы нет, запись
/// называет строка) и путь поля (с `= value`, если значение есть); нет ни
/// того, ни другого — собственный текст записи.
String _groupRowText(NodeWarning w) {
  final parts = [
    if (w.ownerName.isNotEmpty) getLocalText.s("Entry: %s", w.ownerName),
    if (w case RegistryWarning(:final path?, :final value)
        when path.isNotEmpty)
      value == null || value.isEmpty
          ? path // l10n-exempt: путь поля в теле узла, wire-имя
          : '$path = $value', // l10n-exempt: путь и значение поля, wire
  ];
  return parts.isEmpty ? w.message() : parts.join(' · ');
}

const _monospace = TextStyle(fontSize: 12, fontFamily: 'monospace');

String _filledOr(String title, String text) =>
    RegExp(r'\{\w+\}').hasMatch(text) ? title : text;

/// Разбор кода: `What happened` / `Why it happens` / `What you can do` и
/// ссылка `Details`. Общий у одиночной плитки и группы (§572): у группы
/// [subst] — подстановки после [mergeGroupSubstitutions].
///
/// У рукописного класса подстановки собирает [registryFormOf]. Чего класс не
/// знает, того в тексте не показываем: вместо «что произошло» с незаполненным
/// местом стоит его собственный текст, он же [title].
///
/// §577 — [notApplied]: правило реестра не применено к авторскому телу.
/// Текст реестра «что произошло» утверждает, что поле изменено, поэтому
/// вместо него — общая строка; причина и что делать — из реестра.
///
/// §614 — [title] и [extraDetail] (свой текст рукописного класса) идут
/// только в буфер кнопки копирования; на экране они стоят выше разбора.
List<Widget> _breakdown(
    BuildContext context, String? code, RegistryWarning? subst,
    {bool notApplied = false, required String title, String? extraDetail}) {
  final theme = Theme.of(context);
  final path = subst?.path;
  final value = subst?.value;
  // Показ человеку — с подписями поверх контрактных параметров.
  final params = subst?.shownParams ?? const <String, String>{};
  // Код есть у класса, а текстов может не быть: реестр не синхронизирован,
  // либо код в нём рукописный без описания. Ссылку даём только когда
  // страница про этот код действительно есть — то есть реестр его знает.
  if (code == null || ContractRegistry.I.textFor(code) == null) {
    return [
      _CopyButton(notificationCopyText(
        code: code,
        title: title,
        detail: extraDetail ?? '',
        path: path,
        value: value,
        params: params,
      )),
    ];
  }
  final lang = registryLangForTag(LocaleController.I.effectiveTag);
  final detail = notApplied
      ? getLocalText
          .s("The node is written by hand, so the app changed nothing in it.")
      : _filledOr(
          title,
          registryText(code, lang, path: path, value: value, params: params));
  final cause =
      registryCause(code, lang, path: path, value: value, params: params);
  final fix = registryFix(code, lang, path: path, value: value, params: params);
  return [
    if (detail.isNotEmpty)
      _Block(
        title: getLocalText.s("What happened"),
        child: Text(detail, style: theme.textTheme.bodySmall),
      ),
    if (cause != null)
      _Block(
        title: getLocalText.s("Why it happens"),
        child: Text(cause, style: theme.textTheme.bodySmall),
      ),
    if (fix.isNotEmpty)
      _Block(
        title: getLocalText.s("What you can do"),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final step in fix)
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // l10n-exempt: маркер списка, не текст
                    Text('•  ', style: theme.textTheme.bodySmall),
                    Expanded(
                      child: Text(step, style: theme.textTheme.bodySmall),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    Row(
      children: [
        TextButton.icon(
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            minimumSize: const Size(0, 32),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          icon: const Icon(Icons.open_in_new, size: 16),
          onPressed: () => ul.UrlLauncher.open(contractWarningDocUrl(code)),
          label: Text(getLocalText.s("Details")),
        ),
        _CopyButton(notificationCopyText(
          code: code,
          title: title,
          detail: [
            if (extraDetail != null && extraDetail.isNotEmpty) extraDetail,
            if (detail.isNotEmpty) detail,
          ].join('\n'),
          cause: cause,
          fix: fix,
          path: path,
          value: value,
          params: params,
        )),
      ],
    ),
  ];
}

/// §614 — plain text уведомления для буфера: код, заголовок, три секции
/// разбора и параметры записи. Пустые части опускаются. Значение секретного
/// поля сюда приходит уже замаскированным (§511).
String notificationCopyText({
  String? code,
  required String title,
  String detail = '',
  String? cause,
  List<String> fix = const [],
  String? path,
  String? value,
  Map<String, String> params = const {},
}) {
  final sections = <String>[
    [if (code != null && code.isNotEmpty) code, title].join('\n'),
    if (detail.isNotEmpty) '${getLocalText.s("What happened")}:\n$detail',
    if (cause != null && cause.isNotEmpty)
      '${getLocalText.s("Why it happens")}:\n$cause',
    if (fix.isNotEmpty)
      '${getLocalText.s("What you can do")}:\n'
          '${fix.map((step) => '- $step').join('\n')}',
  ];
  // l10n-exempt: имена параметров — wire-ключи реестра
  final paramLines = <String>[
    if (path != null && path.isNotEmpty) 'path = $path',
    if (value != null && value.isNotEmpty) 'value = $value',
    for (final e in params.entries) '${e.key} = ${e.value}',
  ];
  if (paramLines.isNotEmpty) {
    sections.add('${getLocalText.s("Params")}:\n${paramLines.join('\n')}');
  }
  return sections.join('\n\n');
}

/// §614 — копирование уведомления в буфер (тот же механизм, что у кнопок
/// Copy в остальном приложении: `Clipboard.setData` + снек «Copied»).
class _CopyButton extends StatelessWidget {
  const _CopyButton(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      key: const ValueKey('notification-copy'),
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        minimumSize: const Size(0, 32),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      icon: const Icon(Icons.copy, size: 16),
      onPressed: () async {
        await Clipboard.setData(ClipboardData(text: text));
        if (!context.mounted) return;
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(content: Text(getLocalText.s("Copied"))));
      },
      label: Text(getLocalText.s("Copy")),
    );
  }
}

class _Block extends StatelessWidget {
  const _Block({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          Align(alignment: Alignment.centerLeft, child: child),
        ],
      ),
    );
  }
}
