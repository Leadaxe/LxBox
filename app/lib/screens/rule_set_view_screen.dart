import 'dart:io';

import 'package:flutter/material.dart';

import '../services/format_utils.dart' show formatBytes;
import '../services/l10n/locale_controller.dart';
import '../services/rule_set_downloader.dart';
import '../services/rule_set_inspection.dart';
import '../vpn/box_vpn_client.dart';
import '../widgets/lx_code_editor.dart';

/// Задача 792 — набор правила для окна просмотра: имя для пользователя и
/// путь файла кэша (null — файл ещё не скачан).
class RuleSetViewRef {
  const RuleSetViewRef({required this.name, required this.path});
  final String name;
  final String? path;

  /// Имя набора по ссылке — последний сегмент пути, иначе ссылка целиком.
  static String nameOfUrl(String url) {
    final segs = Uri.tryParse(url.trim())?.pathSegments ?? const <String>[];
    final last = segs.where((s) => s.isNotEmpty).lastOrNull;
    return last ?? url.trim();
  }

  /// Наборы правила с кастомными ссылками: файл — по `cacheId` ссылки.
  static Future<List<RuleSetViewRef>> forCacheIds(
      List<(String url, String cacheId)> refs) async {
    return [
      for (final r in refs)
        RuleSetViewRef(
          name: nameOfUrl(r.$1),
          path: await RuleSetDownloader.cachedPath(r.$2),
        ),
    ];
  }
}

/// Задача 792 — кнопка «глаз»: один набор открывается сразу, несколько —
/// сначала список имён. Наличие файла проверяется в момент тапа.
Future<void> openRuleSetView(
    BuildContext context, Future<List<RuleSetViewRef>> Function() load) async {
  final refs = await load();
  if (!context.mounted) return;
  final withFile = refs.where((r) => r.path != null).toList();
  if (withFile.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(getLocalText.s('Download the rule sets first'))));
    return;
  }
  RuleSetViewRef? pick;
  if (refs.length == 1) {
    pick = refs.single;
  } else {
    pick = await showModalBottomSheet<RuleSetViewRef>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final r in refs)
              ListTile(
                dense: true,
                leading: const Icon(Icons.visibility_outlined, size: 20),
                title: Text(r.name,
                    maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: r.path == null
                    ? Text(getLocalText.s('Not downloaded'))
                    : null,
                enabled: r.path != null,
                onTap: () => Navigator.of(ctx).pop(r),
              ),
          ],
        ),
      ),
    );
  }
  final p = pick;
  if (p == null || p.path == null || !context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (_) => RuleSetViewScreen(name: p.name, path: p.path!),
  ));
}

/// Задача 792 — содержимое набора правил: сверху имя, формат и размер,
/// счётчики и вердикт; ниже набор JSON-ом, длинные списки обрезаны до 100.
/// Читает ядро (`Libbox.inspectRuleSet`) при открытии.
class RuleSetViewScreen extends StatefulWidget {
  const RuleSetViewScreen(
      {super.key, required this.name, required this.path, this.inspect});

  final String name;
  final String path;

  /// Подмена вызова ядра в тестах.
  final Future<RuleSetInspectResult> Function(String path)? inspect;

  @override
  State<RuleSetViewScreen> createState() => _RuleSetViewScreenState();
}

class _RuleSetViewScreenState extends State<RuleSetViewScreen> {
  RuleSetInspection? _data;
  String? _error;
  int? _size;
  final _json = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _json.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      _size = await File(widget.path).length();
    } catch (_) {
      _size = null;
    }
    final r = await (widget.inspect?.call(widget.path) ??
        BoxVpnClient.I.inspectRuleSet(widget.path));
    if (!mounted) return;
    final json = r.json;
    if (json == null) {
      setState(() => _error = r.error ?? 'error');
      return;
    }
    try {
      final d = RuleSetInspection.parse(json);
      _json.text = d.treeText();
      setState(() => _data = d);
    } on FormatException catch (e) {
      setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          child: _body(context),
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final err = _error;
    if (err != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(Icons.error_outline, color: cs.error, size: 18),
            const SizedBox(width: 6),
            Expanded(
              child: Text(getLocalText.s('Cannot read the rule set'),
                  style: TextStyle(
                      fontWeight: FontWeight.w600, color: cs.error)),
            ),
          ]),
          const SizedBox(height: 6),
          SelectableText(err, style: const TextStyle(fontSize: 12)),
        ],
      );
    }
    final d = _data;
    if (d == null) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 12),
          Text(getLocalText.s('Reading the rule set…'),
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
        ]),
      );
    }
    final format = d.format == 'source'
        ? getLocalText.s('source JSON v%d', d.version)
        : getLocalText.s('format v%d', d.version);
    final size = _size;
    final head = [
      widget.name,
      format,
      if (size != null) formatBytes(size, spaced: true),
    ].join(' · ');
    final compoundLines = d.compoundLines();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(head,
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
        const SizedBox(height: 4),
        Text(d.countsLine(),
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(d.compound ? Icons.join_inner : Icons.merge_type,
              size: 16, color: d.compound ? cs.tertiary : cs.primary),
          const SizedBox(width: 6),
          Expanded(
            child: Text(d.verdictLine(), style: const TextStyle(fontSize: 13)),
          ),
        ]),
        for (final l in compoundLines)
          Padding(
            padding: const EdgeInsets.only(left: 22, top: 2),
            child: Text(l,
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
          ),
        const SizedBox(height: 8),
        Expanded(
          child: LxTextCodeField(
            controller: _json,
            readOnly: true,
            format: false,
          ),
        ),
      ],
    );
  }
}
