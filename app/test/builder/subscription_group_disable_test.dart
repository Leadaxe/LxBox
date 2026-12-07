import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/emit_context.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/node_warning.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/singbox_entry.dart';
import 'package:lxbox/models/template_vars.dart';
import 'package:lxbox/services/builder/rule_set_registry.dart';
import 'package:lxbox/services/builder/server_list_build.dart';
import 'package:lxbox/services/node_hash.dart';
import 'package:lxbox/services/parser/singbox_config.dart';

import '../parser/engine_test_setup.dart';

/// §283 — группы, пришедшие в теле подписки (urltest / selector, §322),
/// выключаются тоглом как обычный узел. Причина дефекта: ключи отметок
/// считались картой идентичностей узлов, где групп нет, — тогл группы
/// ничего не записывал, а сборка не умела её пропустить. Ключ группы —
/// сырой тег (`sourceDisableKeys`).
class _FakeCtx extends EmitContext {
  final entries = <SingboxEntry>[];
  final _seen = <String>{};

  @override
  TemplateVars get vars => TemplateVars.empty;

  @override
  String allocateTag(String baseTag) {
    var t = baseTag;
    var i = 1;
    while (!_seen.add(t)) {
      t = '$baseTag-${i++}';
    }
    return t;
  }

  @override
  void addEntry(SingboxEntry entry) => entries.add(entry);

  @override
  void addToSelectorTagList(SingboxEntry entry) {}

  @override
  void addToAutoList(SingboxEntry entry) {}

  @override
  final RuleSetRegistry ruleSets =
      RuleSetRegistry(initialRuleSets: const [], initialRules: const []);
}

Map<String, dynamic> _vless(String tag, String host) => {
      'type': 'vless',
      'tag': tag,
      'server': host,
      'server_port': 443,
      'uuid': '11111111-2222-3333-4444-555555555555',
    };

/// Форма из жалобы: urltest `⚡ Auto` и selector `default`, в составе
/// которого вложенная группа `⚡ Auto` (членом пула быть не может).
List<NodeSpec> _body() => parseSingboxConfigs([
      {
        'outbounds': [
          {
            'type': 'selector',
            'tag': 'default',
            'outbounds': ['⚡ Auto', 'A', 'B'],
          },
          {
            'type': 'urltest',
            'tag': '⚡ Auto',
            'outbounds': ['A', 'B'],
          },
          _vless('A', 'h1.com'),
          _vless('B', 'h2.com'),
        ],
      },
    ]);

SubscriptionServers _sub(List<NodeSpec> nodes, Map<String, DateTime> off) =>
    SubscriptionServers(
      id: 's1',
      name: 'S',
      enabled: true,
      tagPrefix: '',
      detourPolicy: DetourPolicy.defaults,
      url: 'https://example.com/sub',
      disabledHashes: off,
      nodes: nodes,
    );

void main() {
  setUpAll(loadEngineSections);

  test('группы тела получают ключ отметки — сырой тег; узлы — прежний', () {
    final nodes = _body();
    final keys = sourceDisableKeys(nodes);
    final groups = nodes.where((n) => n.isGroup).toList();
    expect(groups.map((g) => keys[g]), unorderedEquals(['default', '⚡ Auto']));
    // Ключи узлов не сдвинулись: старые отметки узлов живут.
    final ids = sourceNodeIdentities(nodes);
    for (final n in nodes.where((n) => !n.isGroup)) {
      expect(keys[n], ids[n]);
    }
  });

  test('выключенная группа не эмитится, члены и соседняя группа целы', () {
    final nodes = _body();
    final ctx = _FakeCtx();
    _sub(nodes, {'⚡ Auto': DateTime.utc(2026, 12, 5)}).build(ctx);
    final tags = ctx.entries.map((e) => e.tag).toList();
    expect(tags, isNot(contains('⚡ Auto')));
    expect(tags, containsAll(['A', 'B', 'default']));
    final def = ctx.entries.firstWhere((e) => e.tag == 'default');
    expect(def.map['outbounds'], ['A', 'B']);
  });

  test('выключенный selector не эмитится', () {
    final ctx = _FakeCtx();
    _sub(_body(), {'default': DateTime.utc(2026, 12, 5)}).build(ctx);
    expect(ctx.entries.map((e) => e.tag), isNot(contains('default')));
    expect(ctx.entries.map((e) => e.tag), contains('⚡ Auto'));
  });

  test('GC на refresh не снимает отметку группы, которая есть в теле', () {
    final nodes = _body();
    final old = DateTime.utc(2026, 1, 1);
    final now = DateTime.utc(2026, 12, 5);
    final next = gcDisabledHashes(
      {'⚡ Auto': old, 'gone': old},
      sourceDisableKeys(nodes).values.toSet(),
      updateIntervalHours: 1,
      now: now,
    );
    expect(next['⚡ Auto'], now);
    expect(next.containsKey('gone'), isFalse);
  });

  test('счётчик «off» считает выключенную группу', () {
    final nodes = _body();
    expect(
        disabledNodeCount(nodes, {'default': DateTime.utc(2026, 12, 5)}), 1);
  });

  test('⚠ у default: выпал один член — вложенная группа ⚡ Auto', () {
    final def = _body().firstWhere((n) => n.isGroup && n.tag == 'default');
    final w = def.warnings.whereType<GroupMemberMissingWarning>().single;
    expect(w.count, 1);
    expect(w.renderEn(),
        '1 group member could not be imported and was left out.');
    expect(const GroupMemberMissingWarning(2).renderEn(),
        '2 group members could not be imported and were left out.');
  });
}
