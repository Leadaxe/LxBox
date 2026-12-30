import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import '../contract_paths.dart';
import 'package:lxbox/models/auto_select.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/dns_ref.dart';
import 'package:lxbox/models/link_group.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/parser_config.dart' show SelectableRule;
import 'package:lxbox/models/record_codec.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/codec/source_replace_record.dart';
import 'package:lxbox/models/source_chain.dart';
import 'package:lxbox/models/source_dialect.dart';
import 'package:lxbox/services/json_clone.dart';
import 'package:lxbox/services/lx_backup.dart';
import 'package:lxbox/services/node_link_address.dart';
import 'package:lxbox/services/lx_backup_import.dart';
import 'package:lxbox/services/parser/json_comments.dart';
import 'package:lxbox/services/record_vars.dart';

import '../parser/engine_test_setup.dart';

// Конформанс-раннер корпуса LX Backup (SPEC 103, фаза 4), сторона LxBox.
// Тот же набор гоняет Go (core/backup/corpus_test.go).
//
// Перенос настроек между приложениями имеет смысл ровно настолько, насколько
// обе стороны одинаково понимают битую ссылку, непереносимую переменную и
// чужой блок extensions. Расхождение здесь = пользователь получит на телефоне
// не то, что видел на десктопе.
//
// §438 — кейсы лежат в двух форматах (`lx_backup: 1` и `2`). Раннер формат не
// выбирает: импорт опознаёт его сам, дальше одно слияние на оба.


/// Кейсы, которые сторона пока не проходит по известной причине: имя кейса →
/// причина пропуска. Ожидание кейса не подгоняется — запись снимается вместе
/// с работой, которая его закрывает.
const Map<String, String> _pendingCases = {
};


void main() {
  if (corpusSuiteUnavailable('test/contract/backup_corpus_test.dart')) return;

  // §480 — секции движка грузятся и здесь. Раннер строит члена папки из его
  // ссылки (`FolderMember.raw` → `parseAll`), а разбор без загруженного
  // реестра не даёт НИ ОДНОГО узла: состав папки выходил списком пустых
  // имён, то есть кейс жаловался на слияние, к которому отношения не имел.
  // Та же грабля, что у `direction_corpus`; соседние backup-тесты реестр
  // грузят с самого начала.
  setUpAll(loadEngineSections);

  final root = Directory('$kVendorRoot/corpus/backup');
  if (!root.existsSync()) return; // контракт не синхронизирован

  // §407 — предсостояние (`<case>.pre.backup.json`) кейсом НЕ является:
  // раннер обязан отсеять его из списка, иначе погонит его отдельным
  // прогоном и будет искать несуществующий `<case>.pre.expected.json`
  // (`contract/corpus/README.md`, «Предсостояние кейса»).
  final cases = root
      .listSync()
      .whereType<File>()
      .where((f) =>
          f.path.endsWith('.backup.json') && !f.path.endsWith('.pre.backup.json'))
      .map((f) =>
          f.path.substring(0, f.path.length - '.backup.json'.length))
      .toList()
    ..sort();

  group('contract corpus: LX Backup', () {
    for (final base in cases) {
      final name = base.substring(root.path.length + 1);
      test(name, skip: _pendingCases[name], () async {
        final raw = File('$base.backup.json').readAsStringSync();
        // Кейс формата новее ЧИТАЕМОГО (`lx_backup` выше
        // kLxBackupVersion) сторона ПРОПУСКАЕТ по маркеру, как чужой
        // extension, без override-файлов (`contract/corpus/README.md`).
        final marker = jsonDecode(raw);
        if (marker is Map &&
            marker['lx_backup'] is num &&
            (marker['lx_backup'] as num) > kLxBackupVersion) {
          markTestSkipped('формат lx_backup ${marker['lx_backup']} новее '
              'читаемого $kLxBackupVersion');
          return;
        }
        // Per-app override читается ТАК ЖЕ, как в URI- и body-раннерах
        // (contract/corpus/README «Нормативность expected»): он означает
        // задокументированное by-design различие сторон, а его отсутствие —
        // что нормативна общая база и правка канона у лаунчера обязана
        // доехать до нас красным тестом.
        final overrideFile = File('$base.expected.lxbox.json');
        final baseFile = File('$base.expected.json');
        final expectedFile =
            overrideFile.existsSync() ? overrideFile : baseFile;
        final expected =
            jsonDecode(expectedFile.readAsStringSync()) as Map<String, dynamic>;

        // §407 — ПРЕДСОСТОЯНИЕ. Слияние нельзя проверить импортом в пустоту:
        // там слияние и замена дают один и тот же итог. Порядок строгий —
        // пустое состояние → импорт `pre` → импорт самого кейса → сверка.
        //
        // Предупреждения предсостояния в сверку НЕ идут: оно декорация сцены,
        // а не предмет кейса.
        // SPEC 129 §9.1, D-118 — фикстура объявлений шаблона приёмника
        // (`<case>.template.json`: `dns_options.servers` и `presets`), одна
        // на ОБА импорта — предсостояния и кейса. Нормы
        // Н2/Н4/Н8 зависят от умолчаний шаблона, а у сторон они разные
        // (у LxBox `google_dot.outbound` = `vpn-1`), поэтому раннер
        // нормализует по фикстуре кейса, а не по своему шаблону. Нет
        // фикстуры — объявлений нет, нормализации нет.
        final templateFile = File('$base.template.json');
        final template = templateFile.existsSync()
            ? jsonDecode(templateFile.readAsStringSync())
                as Map<String, dynamic>
            : null;
        final recordVars = template == null
            ? RecordVarDecls.none
            : RecordVarDecls.fromJson(template);
        // Пресеты фикстуры — пресеты приёмника (контракт 1.1.290).
        final state = _State(recordVars, [
          for (final p in template?['presets'] as List? ?? const [])
            SelectableRule.fromJson(
                {...(p as Map).cast<String, dynamic>(), 'preset_id': p['id']}),
        ]);
        final preFile = File('$base.pre.backup.json');
        if (preFile.existsSync()) {
          // Предсостояние импортируется в ПУСТОЕ состояние без целей сцены,
          // как у Go-раннера (`ImportOptions{RecordVars}` без
          // `KnownOutbounds`): у пустого приёмника проверять цели нечем.
          // С целями сцены `v10_dns_template_vars` выключил бы `google_dot`
          // предсостояния (`vpn-1` привозит только сам кейс).
          state.import(preFile.readAsStringSync(), sceneTargets: const {});
        }
        final file = state.import(raw);

        // Коды предупреждений — часть контракта: они отвечают на вопрос
        // «что не применилось», и расхождение означает, что одна из сторон
        // молчит о потере.
        final gotCodes = file.warnings.map((w) => w.code).toSet().toList()..sort();
        final wantCodes =
            ((expected['warnings'] as List?) ?? const []).cast<String>().toList()
              ..sort();
        expect(gotCodes, wantCodes, reason: 'коды предупреждений');

        _checkWarningReasons(file, expected);
        _checkRules(state, expected);

        final wantVars = (expected['vars'] as Map?)?.cast<String, dynamic>();
        if (wantVars != null) {
          expect(file.vars, wantVars.map((k, v) => MapEntry(k, '$v')));
        }

        if (expected['route_final_applied'] == false) {
          expect(file.routeFinal, isNull);
        }

        _checkDirections(file, expected);
        _checkChains(state, expected);
        _checkDetours(state, expected);
        _checkGroups(state, expected);

        // §393 B12 — отметки выключенных узлов (§4 BACKUP.md). Паритет с
        // Go-раннером (`corpus_test.go:checkDisabledHashes`): ожидание —
        // плоский список ключей, которые обязаны найтись хоть у одной
        // подписки. Ключ для формата обмена непрозрачен.
        final wantHashes =
            ((expected['disabled_hashes'] as List?) ?? const []).cast<String>();
        if (wantHashes.isNotEmpty) {
          final found = <String>{
            for (final s in file.subscriptions) ...s.disabled.keys,
          };
          for (final want in wantHashes) {
            expect(found, contains(want),
                reason: 'отметка выключенной ноды $want не перенесена');
          }
        }

        _checkFolders(state, expected);
        _checkSubscriptions(state, expected);

        // §407 (BACKUP.md §9 п.2) — КОРНЕВЫЕ одиночные узлы в порядке
        // состояния: совпавшие по телу держат локальную позицию, новые встают
        // в конец. Дедуп по телу проверяется именно ОТСУТСТВИЕМ второй записи
        // в этом списке, а не наличием первой.
        final wantRootServers = (expected['root_servers'] as List?)?.cast<String>();
        if (wantRootServers != null) {
          expect([
            for (final l in state.lists)
              if (l is UserServer) l.name,
          ], wantRootServers, reason: 'корневые одиночные узлы: состав и порядок');
        }

        _checkDns(state, expected);

        // §722 (контракт 1.1.165) — источник своего сервера и члена папки
        // после импорта: текст в своём диалекте, документ — документом.
        // Сравнение по значению; `tag` голого тела несёт запись (импорт
        // кладёт в тело тег записи), он не сравнивается. `origin_kind` —
        // хранимый вид записи.
        _checkOriginRaw(state, expected);
        _checkOriginKind(state, expected);

        // Фича 565 фаза B (§74) — свёртка `replace` в состоянии и в
        // повторном экспорте. `replace_tags` (дериватив legacy `fold`) не
        // сверяется: legacy-форма у LxBox не читается (решение владельца
        // 26.09.2026, контракт 1.1.79).
        await _checkReplaces(state, expected);

        // §401 — упразднённый механизм `extensions` (схема 0.10.x): импортёр
        // обязан отбросить его и назвать ОДНИМ warning'ом на файл, а не
        // провозить до следующего экспорта (BACKUP_PRINCIPLES.md П3).
        if (expected['extensions_dropped'] == true) {
          expect(
              file.warnings.where((w) => w.code == kWarnExtensionsDropped),
              hasLength(1),
              reason: 'карман extensions обязан дать ровно один warning '
                  'на файл с перечнем затронутых записей');
        }
      });
    }
  });
}

/// Состояние раннера — то же, что у приложения: списки источников,
/// Направления, цепочки, правила и DNS. Собирается оно ТЕМ ЖЕ планом импорта,
/// которым его собирает приложение (`planLxBackupImport`,
/// `LxBackupImportService`): расхождение раннера и приложения означало бы, что
/// зелёный корпус ничего не гарантирует. Раннер отличается только тем, что
/// держит состояние в памяти, а не в storage, и шаблона у его приёмника нет:
/// служебные теги — умолчания LxBox, пресеты не проверяются.
///
/// §441 — объявления переменных записей приёмника — фикстура кейса
/// ([recordVars]); DNS сливает тот же план импорта.
class _State {
  _State(this.recordVars, this.presets);

  final RecordVarDecls recordVars;
  final List<SelectableRule> presets;
  List<ServerList> lists = [];
  List<Direction> directions = [];
  List<SourceChain> chains = [];
  List<LinkGroup> groups = [];
  List<CustomRule> rules = [];
  List<DnsServerRef> dnsServers = [];
  List<DnsRuleRef> dnsRules = [];
  String dnsFinal = '';
  String dnsStrategy = '';
  String dnsResolver = '';

  LxBackupFile import(
    String raw, {
    Set<String> sceneTargets = const {'proxy', 'direct'},
  }) {
    // Цели сцены корпуса — те же, что у Go-раннера (`KnownOutbounds: proxy,
    // direct`); у импорта предсостояния их нет.
    final plan = planLxBackupImport(
      raw,
      LxImportReceiver(
        lists: lists,
        directions: directions,
        chains: chains,
        groups: groups,
        // §640 — правила сцены: файл без ключа `rules` их не трогает.
        rules: rules,
        receiverTargets: sceneTargets,
        dns: LxDns(
          servers: dnsServers,
          rules: dnsRules,
          finalServer: dnsFinal,
          strategy: dnsStrategy,
          defaultDomainResolver: dnsResolver,
        ),
        recordVars: recordVars,
        selectableRules: presets,
      ),
    );
    lists = plan.lists;
    directions = plan.directions;
    chains = plan.chains;
    groups = plan.groups;
    // `rules[]` — единственная секция полной замены (BACKUP.md §9 п. 7).
    rules = plan.rules;
    final file = plan.file;
    final applied = plan.dns;
    if (applied != null) {
      dnsServers = applied.servers;
      dnsRules = applied.rules;
      dnsFinal = applied.dnsFinal;
      dnsStrategy = applied.strategy;
      dnsResolver = applied.defaultDomainResolver;
    }
    return file;
  }
}

/// §438 — причины у кодов, где причина нормирована перечнем
/// (`backup_section_record_dropped`: с контракта 1.1.85 только `not_allowed`).
/// Множество кодов их не различает, и сторона, отбросившая запись «не по той
/// причине», показала бы пользователю неверное объяснение потери.
void _checkWarningReasons(LxBackupFile file, Map<String, dynamic> expected) {
  final want = (expected['warning_reasons'] as Map?)?.cast<String, dynamic>();
  if (want == null) return;
  for (final entry in want.entries) {
    final got = <String>{
      for (final w in file.warnings)
        if (w.code == entry.key) w.reason,
    };
    expect(got, isNot(contains('')),
        reason: '${entry.key}: предупреждение без reason, а перечень причин '
            'нормирован');
    // Множество различных причин, без повторов (README корпуса, 1.0.2).
    expect(got, (entry.value as List).cast<String>().toSet(),
        reason: '${entry.key}: причины');
  }
}

/// ОСЬ ПОРЯДКА корневых правил. §575 — правил узла больше нет (контракт
/// 1.1.85, секции упразднены).
void _checkRules(_State state, Map<String, dynamic> expected) {
  final wantRules =
      ((expected['rules'] as List?) ?? const []).cast<Map<String, dynamic>>();
  final indexed = <(int, int, CustomRule)>[];
  var seq = 0;
  for (final r in state.rules) {
    indexed.add((r.orderNum ?? 1 << 30, seq++, r));
  }
  indexed.sort((a, b) {
    final byNum = a.$1.compareTo(b.$1);
    return byNum != 0 ? byNum : a.$2.compareTo(b.$2);
  });
  final axis = [for (final e in indexed) e.$3];

  expect(axis, hasLength(wantRules.length), reason: 'число правил на оси');
  for (var i = 0; i < wantRules.length; i++) {
    final want = wantRules[i];
    final got = axis[i];
    expect(got.name, want['name'], reason: 'имя правила #$i');
    expect(got.enabled, want['enabled'],
        reason: 'состояние правила ${want['name']}');
    // ## 12 (D-100) — `refs` в ожиданиях необязателен: нет ключа — не
    // проверяем; есть — все наборы правила по порядку.
    final wantRefs = want['refs'];
    if (wantRefs is List) {
      // §757 — все ссылки дерева pre-order.
      expect(got.allRefs, wantRefs.cast<String>(),
          reason: 'refs правила ${want['name']}');
    }
    // §757 (§180) — настройки наборов правила: `update_interval_hours`
    // (нет ключа — значение по умолчанию); `srs_mode` и `download_detour`
    // сторона игнорирует молча.
    final wantRuleSet = want['rule_set'];
    if (wantRuleSet is Map) {
      final wantHours = wantRuleSet['update_interval_hours'];
      final gotHours = switch (got) {
        CustomRuleTree(:final updateIntervalHours) => updateIntervalHours,
        CustomRulePreset(:final updateIntervalHours) => updateIntervalHours,
        _ => null,
      };
      expect(gotHours, wantHours is num ? wantHours.toInt() : kDefaultSrsTtlHours,
          reason: 'update_interval_hours правила ${want['name']}');
    }
    // §438 — цель как вид: тег | `reject` | `drop`. У preset цели нет —
    // она из шаблона, и ожидание её не несёт.
    final wantOutbound = want['outbound'];
    if (wantOutbound is String && wantOutbound.isNotEmpty) {
      expect(_outboundView(got), wantOutbound,
          reason: 'цель правила ${want['name']}');
    }
    // Контракт 1.1.231 — цель на сервер папки.
    if (want['outbound_server'] case final Map<String, dynamic> server) {
      expect(_outboundView(got), _folderServerTag(state, server),
          reason: 'цель правила ${want['name']}');
    }
    // Тело правила deep-equal: у json-правила — его текст (объект или массив
    // частей), у остальных — `body` записи хранения.
    if (want.containsKey('body')) {
      final gotBody = got is CustomRuleJson
          ? jsonDecode(got.json)
          : ruleToRecord(got)['body'];
      expect(gotBody, _deepEqualsJson(want['body']),
          reason: 'тело правила ${want['name']}');
    }
    // §438 — переменные ЭТОГО правила (preset), не глобальные `vars`.
    // Контракт 1.1.216 — у правила из частей `vars.out` — Направление
    // частей с `@outbound`; без `@outbound` в частях его нет.
    final wantVars = want['vars'];
    final gotVars = switch (got) {
      CustomRulePreset(:final varsValues) => varsValues,
      CustomRuleJson(:final out) => {if (out.isNotEmpty) kRulePartOutVar: out},
      _ => null,
    };
    if (wantVars is Map) {
      expect(gotVars, wantVars.map((k, v) => MapEntry('$k', '$v')),
          reason: 'переменные правила ${want['name']}');
    } else if (got is CustomRuleJson) {
      expect(ruleToRecord(got).containsKey('vars'), isFalse,
          reason: 'переменные правила ${want['name']}');
    }
  }
}

/// Финальный тег сервера папки `{folder, tag}` после импорта.
String _folderServerTag(_State state, Map<String, dynamic> want) {
  final folder = state.lists
      .whereType<FolderServers>()
      .singleWhere((l) => l.name == want['folder']);
  final node = folder.members
      .map((m) => m.node)
      .nonNulls
      .singleWhere((n) => n.tag == want['tag'],
          orElse: () => fail('в папке ${want['folder']} нет ${want['tag']}'));
  return containerFinalForm(folder, node.tag);
}

/// Цель правила так, как её видит ядро: `reject`/`drop` — отказ, иначе тег.
/// У правила вида json цель читается из тела.
String _outboundView(CustomRule r) {
  if (r is CustomRuleJson) {
    final body = jsonDecode(r.json);
    if (body is! Map) return '';
    if (body['action'] == 'reject') {
      return body['method'] == 'drop' ? 'drop' : 'reject';
    }
    return body['outbound'] is String ? body['outbound'] as String : '';
  }
  if (r is CustomRulePreset) return '';
  return r.outbound == kOutboundReject ? 'reject' : r.outbound;
}

/// §393 B3 — Направления, созданные импортом (паритет с Go-раннером,
/// `corpus_test.go:checkDirections`). Сверяется КАНОНИЧЕСКАЯ форма, а не
/// внутренняя структура: именно о ней договорились стороны.
void _checkDirections(LxBackupFile file, Map<String, dynamic> expected) {
  final wantDirections =
      ((expected['directions'] as List?) ?? const []).cast<Map<String, dynamic>>();
  if (wantDirections.isEmpty) return;
  final byTag = {for (final d in file.directions) d.tag: d};
  for (final want in wantDirections) {
    final tag = want['tag'] as String;
    final got = byTag[tag];
    expect(got, isNotNull, reason: 'направление $tag не создано импортом');
    // §405 — `label` УКАЗАТЕЛЬНОЙ семантики: поле объявлено в схеме, но
    // применяет его только LxBox (D-094). Отсутствие ключа в базовом golden
    // значит «сторона его не применяет», а не «имя обязано быть пустым».
    final wantLabel = want['label'];
    if (wantLabel is String) {
      expect(got!.label, wantLabel, reason: '$tag: имя');
    }
    // Отбор узлов переносится ТЕЛОМ регулярки — у мобилы nodeFilter уже
    // хранит тело, обёртки и флагов в нём нет.
    expect(got!.nodeFilter, want['filter'] ?? '', reason: '$tag: отбор');
    expect(got.nodeFilterInvert, want['invert'] ?? false,
        reason: '$tag: инверсия отбора');
    expect(got.includeDirect, want['include_direct'] ?? false,
        reason: '$tag: опция direct');
    expect(got.preferBlock, want['prefer_block'] ?? false,
        reason: '$tag: prefer_block');
    expect(got.includeBlock, want['include_block'] ?? false,
        reason: '$tag: опция block');
    expect(got.auto != null, want['has_auto'] ?? false,
        reason: '$tag: автовыбор');
    // §409 — бюджет теста узла, та же указательная семантика, что у `label`.
    // Контракт 1.0.1 — опции-теги в порядке записи; отсутствие ключа — «не
    // проверяем», пустой список — «опций нет».
    final wantInclude = (want['include'] as List?)?.cast<String>();
    if (wantInclude != null) {
      expect(got.include, wantInclude, reason: '$tag: опции include');
    }
    final gotPing = file.directionPing[tag];
    final wantPingUrl = want['ping_url'];
    if (wantPingUrl is String) {
      expect(gotPing?.url, wantPingUrl, reason: '$tag: URL теста');
    }
    final wantPingTimeout = want['ping_timeout_ms'];
    if (wantPingTimeout is num) {
      expect(gotPing?.timeoutMs, wantPingTimeout.toInt(),
          reason: '$tag: таймаут теста');
    }
  }
}

/// §393 C9 — цепочки хопов (SPEC 110). Список ИСЧЕРПЫВАЮЩИЙ: точное ЧИСЛО
/// цепочек, иначе запись, пропущенная merge'м по занятому тегу, могла бы тихо
/// материализоваться второй копией.
///
/// `chain` сверяется DEEP-EQUAL канона, без чувствительности к порядку ключей
/// и ВКЛЮЧАЯ `null` внутри `rewrite` (RFC 7396).
///
/// §438 — `hops` ожидания — позиции как ССЫЛКИ (тег + имя папки). Позиция
/// LxBox — NodeLink (D-112): раннер находит контейнер по `folder_id` и сверяет
/// пару «сырой тег + папка»: перепись `folder_id` по карте id видна именно
/// так. Канон сверяется с сырыми тегами строками — так его пишет корпус.
void _checkChains(_State state, Map<String, dynamic> expected) {
  final wantChains =
      ((expected['chains'] as List?) ?? const []).cast<Map<String, dynamic>>();
  if (wantChains.isEmpty) return;
  // Ожидание `chains` — корневые цепочки; цепочка папки — член папки
  // (`folders`, [_checkFolders]), как у лаунчера.
  final roots = [
    for (final c in state.chains)
      if (!c.inFolder) c,
  ];
  expect(roots, hasLength(wantChains.length),
      reason: 'число цепочек: пропущенная merge\'ем запись не должна '
          'материализоваться второй копией');
  final byTag = {for (final c in roots) c.tag: c};
  for (final want in wantChains) {
    final tag = want['tag'] as String;
    final got = byTag[tag];
    expect(got, isNotNull, reason: 'цепочка $tag не создана импортом');
    // §594 — `label` у цепочки упразднён: имя цепочки — её тег, приехавшая
    // подпись отбрасывается молча. Ожидание корпуса (`chains_roundtrip`) ещё
    // несёт `label` — правка корпуса за владельцем через лаунчер, раннер
    // поле не сверяет.
    // enabled — УКАЗАТЕЛЬНАЯ семантика (контракт 0.7.1): отсутствие ключа в
    // ожиданиях = «не проверяем», НЕ «ожидаем false».
    final wantEnabled = want['enabled'];
    if (wantEnabled is bool) {
      expect(got!.enabled, wantEnabled,
          reason: '$tag: enabled — отсутствие ключа в записи файла обязано '
              'читаться как true, явный false — как false');
    }
    final canon = _canonOf(got!);
    final wantHops = (want['hops'] as List?)?.cast<Map<String, dynamic>>();
    if (wantHops != null) {
      expect(
        [for (final h in got.hops) _resolveHop(h, state.lists).view],
        [for (final w in wantHops) _wantLinkView(w)],
        reason: '$tag: позиции как ссылки (контейнер/тег)',
      );
    }
    canon['hops'] = [for (final h in got.hops) h.tag];
    expect(canon, _deepEqualsJson(want['chain']),
        reason: '$tag: канон цепочки искажён');
  }
}

/// В какой контейнер состояния указывает ссылка (NodeLink, D-112): член папки
/// (`folder:<имя>/<сырой тег>`), узел подписки
/// (`subscription:<url>/<сырой тег>`), пара на контейнер, которого в состоянии нет
/// (`folder_id:<id>/<тег>`), иначе корневая ссылка (`/<тег>`): корневой узел,
/// Направление, цепочка, служебный тег или тег, которого нет.
({String tag, String view}) _resolveHop(NodeLink hop, List<ServerList> lists) {
  if (hop.isRoot) return (tag: hop.tag, view: '/${hop.tag}');
  for (final l in lists) {
    if (l.id != hop.folderId) continue;
    switch (l) {
      case FolderServers():
        return (tag: hop.tag, view: 'folder:${l.name}/${hop.tag}');
      case SubscriptionServers():
        return (tag: hop.tag, view: 'subscription:${l.url}/${hop.tag}');
      case UserServer():
        break;
    }
  }
  return (tag: hop.tag, view: 'folder_id:${hop.folderId}/${hop.tag}');
}

/// Ссылка ожидания (`README.md` корпуса, «Ссылка в ожиданиях») в той же
/// строковой форме, что [_resolveHop]. `folder: ""` — корневая ссылка
/// (запись ожиданий до NodeLink).
String _wantLinkView(Map<String, dynamic> w) {
  final tag = w['tag'];
  final folder = w['folder'];
  if (folder is String && folder.isNotEmpty) return 'folder:$folder/$tag';
  final subscription = w['subscription'];
  if (subscription is String) return 'subscription:$subscription/$tag';
  final folderId = w['folder_id'];
  if (folderId is String) return 'folder_id:$folderId/$tag';
  return '/$tag';
}

/// `detours` — личный detour узлов: тег носителя (корневой узел — его тег,
/// член папки — сырой тег) → ссылка. Карта исчерпывающая: detour у узла,
/// которого в ожиданиях нет, — расхождение.
void _checkDetours(_State state, Map<String, dynamic> expected) {
  final want = (expected['detours'] as Map?)?.cast<String, dynamic>();
  if (want == null) return;
  final got = <String, String>{
    for (final l in state.lists)
      if (l is UserServer && l.detourPolicy.overrideDetour.isNotEmpty)
        l.name: _resolveHop(l.detourPolicy.overrideDetour, state.lists).view,
    for (final l in state.lists)
      if (l is FolderServers)
        for (final m in l.members)
          if (m.detour.isNotEmpty && m.node != null)
            m.node!.tag: _resolveHop(m.detour, state.lists).view,
  };
  expect(got, {
    for (final e in want.entries)
      e.key: _wantLinkView((e.value as Map).cast<String, dynamic>()),
  }, reason: 'detour узлов: носители и ссылки');
}

/// Контракт 1.0.1 — `groups`: тег провайдерской группы (`kind: auto` в папке)
/// → `members` по порядку и `default`. Карта ИСЧЕРПЫВАЮЩАЯ, как `detours`.
/// Член без `folder_id` внутри папки — член этой папки (NODE_LINK §5.1 № 8);
/// группа по правилу явного состава не несёт — `members: []`. `default` —
/// тег выбранного члена (§565), сверяется как ссылка на члена папки.
///
/// Контракт 1.1.191 — в карту входят и корневые группы из ссылок (фича
/// 033); у ссылки ожидания необязательный `type` — вид члена: есть ключ —
/// сверяется, нет — не проверяется. Член группы в папке — всегда `node`.
/// Контракт 1.1.201 — так же необязательные `filter` / `invert` члена-
/// контейнера (033 P11): есть ключ — сверяются дословно.
void _checkGroups(_State state, Map<String, dynamic> expected) {
  final want = (expected['groups'] as Map?)?.cast<String, dynamic>();
  if (want == null) return;
  final got = <String,
      List<({String type, String view, String filter, bool invert})>>{
    for (final l in state.lists)
      if (l is FolderServers)
        for (final m in l.members)
          if (m.node case final AutoSelectSpec g)
            g.tag: switch (g.membership) {
              ExplicitMembers(:final members) => [
                  for (final link in members)
                    (
                      type: 'node',
                      view: _resolveHop(
                              link.isRoot
                                  ? NodeLink(folderId: l.id, tag: link.tag)
                                  : link,
                              state.lists)
                          .view,
                      filter: '',
                      invert: false,
                    ),
                ],
              RuleMembers() => const <({
                  String type,
                  String view,
                  String filter,
                  bool invert
                })>[],
            },
    for (final g in state.groups)
      g.tag: [
        for (final m in g.members)
          (
            type: m.type.wire,
            view: _resolveHop(m.link, state.lists).view,
            filter: m.filter,
            invert: m.invert,
          ),
      ],
  };
  final gotDefault = <String, String?>{
    for (final l in state.lists)
      if (l is FolderServers)
        for (final m in l.members)
          if (m.node case final AutoSelectSpec g)
            g.tag: g.manualDefault.isEmpty
                ? null
                : _resolveHop(NodeLink(folderId: l.id, tag: g.manualDefault),
                        state.lists)
                    .view,
  };
  expect(got.keys.toSet(), want.keys.toSet(), reason: 'набор групп');
  for (final entry in want.entries) {
    final w = (entry.value as Map).cast<String, dynamic>();
    final wantMembers = [
      for (final m in (w['members'] as List? ?? const []))
        (m as Map).cast<String, dynamic>(),
    ];
    final gotMembers = got[entry.key]!;
    String typed(String? type, String view) =>
        type == null ? view : '$type $view';
    bool has(int i, String k) =>
        i < wantMembers.length && wantMembers[i].containsKey(k);
    String filtered(String s, String? filter, bool? invert) => [
          s,
          if (filter != null) 'filter=${jsonEncode(filter)}',
          if (invert != null) 'invert=$invert',
        ].join(' ');
    expect(
      [
        for (var i = 0; i < gotMembers.length; i++)
          filtered(
              typed(has(i, 'type') ? gotMembers[i].type : null,
                  gotMembers[i].view),
              has(i, 'filter') ? gotMembers[i].filter : null,
              has(i, 'invert') ? gotMembers[i].invert : null),
      ],
      [
        for (final m in wantMembers)
          filtered(typed(m['type'] as String?, _wantLinkView(m)),
              m['filter'] as String?, m['invert'] as bool?),
      ],
      reason: '${entry.key}: члены группы',
    );
    // §565 фаза A — род `selector` исполняется: `default` хранится тегом
    // члена ([AutoSelectSpec.manualDefault]) и обязан совпасть с ожиданием.
    expect(gotDefault[entry.key], w.containsKey('default')
        ? _wantLinkView((w['default'] as Map).cast<String, dynamic>())
        : null,
        reason: '${entry.key}: default группы');
  }
}

/// §401 / контракт 0.12 — ПАПКА: ожидание — карта {имя папки → теги членов}
/// в порядке; проверяется и состав, и то, что запись без папки в папку не
/// затесалась. Состав читается из СОСТОЯНИЯ после слияния (§407).
///
/// §438 — `folder_ids`: имя → `id` папки после импорта. Совпавшая по `id`
/// папка держит ЛОКАЛЬНЫЙ id — по нему видно, какая ступень слияния
/// сработала (BACKUP.md §9 п. 3).
void _checkFolders(_State state, Map<String, dynamic> expected) {
  final wantFolders = (expected['folders'] as Map?)?.cast<String, dynamic>();
  if (wantFolders != null) {
    // Цепочки папки — её узлы после серверов (так они лежат в `nodes[]`).
    final gotFolders = <String, List<String>>{
      for (final l in state.lists)
        if (l is FolderServers)
          l.name: [
            for (final m in l.members) m.node?.tag ?? '',
            for (final c in state.chains)
              if (c.folderId == l.id) c.tag,
          ],
    };
    expect(gotFolders.keys.toSet(), wantFolders.keys.toSet(),
        reason: 'состав папок: имена');
    for (final entry in wantFolders.entries) {
      expect(gotFolders[entry.key], (entry.value as List).cast<String>(),
          reason: 'папка ${entry.key}: состав и порядок членов');
    }
  }
  final wantIds = (expected['folder_ids'] as Map?)?.cast<String, dynamic>();
  if (wantIds != null) {
    final gotIds = <String, String>{
      for (final l in state.lists)
        if (l is FolderServers) l.name: l.id,
    };
    for (final entry in wantIds.entries) {
      expect(gotIds[entry.key], entry.value,
          reason: 'папка ${entry.key}: id после импорта (ступень слияния)');
    }
  }
}

/// §407 (D-095, BACKUP.md §9 п.1) — ПОДПИСКИ после слияния. Ожидание
/// ИСЧЕРПЫВАЮЩЕЕ: подписка, которой в нём нет, — либо не оставленная
/// локальная, либо задвоенная.
///
/// `postfix` у LxBox поля не имеет вовсе (тег источника здесь только
/// префикс), поэтому сверяется с пустой строкой: ожидание с постфиксом
/// требует override стороны.
void _checkSubscriptions(_State state, Map<String, dynamic> expected) {
  final wantSubs = (expected['subscriptions'] as Map?)?.cast<String, dynamic>();
  if (wantSubs == null) return;
  final gotSubs = <String, SubscriptionServers>{
    for (final l in state.lists)
      if (l is SubscriptionServers) l.url: l,
  };
  expect(gotSubs.keys.toSet(), wantSubs.keys.toSet(),
      reason: 'набор подписок после слияния: ключ — url байт в байт');
  for (final entry in wantSubs.entries) {
    final got = gotSubs[entry.key]!;
    final want = (entry.value as Map).cast<String, dynamic>();
    expect(got.name, want['label'], reason: '${entry.key}: label');
    expect(got.tagPrefix, want['prefix'] ?? '',
        reason: '${entry.key}: префикс тегов');
    expect('', want['postfix'] ?? '',
        reason: '${entry.key}: постфикс тегов — поля у LxBox нет');
    final wantEnabled = want['enabled'];
    if (wantEnabled is bool) {
      expect(got.enabled, wantEnabled, reason: '${entry.key}: enabled');
    }
    final wantNodes = (want['nodes'] as List?)?.cast<String>();
    if (wantNodes != null) {
      // Состав локальной подписки в файл не едет и потеряться на слиянии не
      // вправе.
      expect([for (final n in got.nodes) n.tag], wantNodes,
          reason: '${entry.key}: состав узлов пережил слияние');
    }
    final wantPending = (want['pending_disabled'] as List?)?.cast<String>();
    if (wantPending != null) {
      // Объединение двух множеств отметок: порядок в нём смысла не несёт.
      expect(got.disabledHashes.keys.toList()..sort(),
          wantPending.toList()..sort(),
          reason: '${entry.key}: отметки выключения ОБЪЕДИНЯЮТСЯ, '
              'а не замещаются файлом');
    }
  }
}

/// §438 — DNS-секция состояния: серверы исчерпывающим списком (вид, тег или
/// ссылка, включённость, тело deep-equal), число правил и все три скаляра.
/// «Тело едет байт в байт» — свойство одного кодека; у LxBox оно идёт через
/// свой декодер и хранилище, и видно только здесь.
///
/// SPEC 129 §9.1, D-118 (контракт 1.0.2) — `vars` записи сервера deep-equal,
/// и отсутствие ключа `vars` у записи в ожидании значит «ожидаем пусто» у
/// ЛЮБОГО кейса (исключение из правила «нет ключа — не проверяем», README
/// корпуса): иначе сторона, не снявшая умолчание или необъявленное имя,
/// прошла бы зелёной.
void _checkDns(
  _State state,
  Map<String, dynamic> expected,
) {
  final want = (expected['dns'] as Map?)?.cast<String, dynamic>();
  if (want == null) return;
  final wantServers =
      ((want['servers'] as List?) ?? const []).cast<Map<String, dynamic>>();
  expect(state.dnsServers, hasLength(wantServers.length),
      reason: 'число DNS-серверов');
  for (var i = 0; i < wantServers.length; i++) {
    // Запись хранения — та же форма, что запись файла: `user`/`preset`/
    // `template`, тег или `ref`, тело без `tag`.
    final got = dnsServerToRecord(state.dnsServers[i]);
    final w = wantServers[i];
    expect(got['kind'], w['kind'], reason: 'DNS-сервер #$i: вид');
    expect(got['tag'] ?? '', w['tag'] ?? '', reason: 'DNS-сервер #$i: тег');
    expect(got['ref'] ?? '', w['ref'] ?? '', reason: 'DNS-сервер #$i: ссылка');
    if (w['enabled'] is bool) {
      expect(got['enabled'], w['enabled'], reason: 'DNS-сервер #$i: enabled');
    }
    if (w['body'] != null) {
      expect(got['body'], _deepEqualsJson(w['body']),
          reason: 'DNS-сервер #$i: тело');
    }
    if (w['detour_server'] case final Map<String, dynamic> server) {
      expect((got['body'] as Map)['detour'], _folderServerTag(state, server),
          reason: 'DNS-сервер #$i: detour');
    }
    expect(got['vars'] ?? const <String, dynamic>{},
        _deepEqualsJson(w['vars'] ?? const <String, dynamic>{}),
        reason: 'DNS-сервер #$i: vars записи');
  }
  if (want['rules'] is num) {
    expect(state.dnsRules, hasLength((want['rules'] as num).toInt()),
        reason: 'число DNS-правил');
  }
  if (want['rule_bodies'] case final List bodies) {
    expect([
      for (final r in state.dnsRules)
        if (dnsRuleToRecord(r)['body'] case final Map b) b,
    ], _deepEqualsJson(bodies), reason: 'тела DNS-правил');
  }
  if (want['strategy'] is String) {
    expect(state.dnsStrategy, want['strategy'], reason: 'dns.strategy');
  }
  if (want['final'] is String) {
    expect(state.dnsFinal, want['final'], reason: 'dns.final');
  }
  if (want['default_domain_resolver'] is String) {
    expect(state.dnsResolver, want['default_domain_resolver'],
        reason: 'dns.default_domain_resolver');
  }
}


/// Канон цепочки (`schema/source_chain.schema.json`) из мобильной модели —
/// ровно поля маршрута, без идентичности записи (`tag`/`label`/`enabled`),
/// которая в схеме живёт уровнем выше, и без позиции в списке источников.
Map<String, dynamic> _canonOf(SourceChain c) => c.toCanonJson();

/// Матчер структурного равенства JSON-деревьев: нечувствителен к порядку
/// ключей и НЕ схлопывает `null` (RFC 7396 — он удаляет ключ, а не значит
/// «пусто»). `equals` для вложенных Map/List этого не даёт.
Matcher _deepEqualsJson(Object? want) =>
    predicate<Object?>((got) => deepEqualsJson(got, want), 'deep-equals $want');

/// Фича 565 фаза B (§74) — `replaces`: ключ — имя папки или адрес подписки,
/// значение — объект `replace` как в файле, `null` — свёртки нет (§76). Сверяется модель после импорта и
/// запись повторного экспорта. `auto` — по ключам ожидания: LxBox пишет форму
/// целиком (умолчания [DirectionAuto] тоже), лишние ключи — не расхождение.
Future<void> _checkReplaces(_State state, Map<String, dynamic> expected) async {
  final want = (expected['replaces'] as Map?)?.cast<String, dynamic>();
  if (want == null) return;
  String keyOf(ServerList l) => switch (l) {
        SubscriptionServers s => s.url,
        _ => l.name,
      };
  final got = <String, Map<String, dynamic>>{
    for (final l in state.lists)
      if (l.replace case final r?) keyOf(l): sourceReplaceToRecord(r),
  };
  final out = await buildLxBackup(
      lists: state.lists, rules: const [], vars: const {});
  final exported = <String, Map<String, dynamic>>{
    for (final raw in (jsonDecode(out.json)['sources'] as List))
      if (raw is Map && raw['replace'] is Map)
        (raw['url'] is String ? raw['url'] as String : raw['name'] as String):
            (raw['replace'] as Map).cast<String, dynamic>(),
  };
  void compare(String where, Map<String, Map<String, dynamic>> side) {
    // `null` у ключа — источник не свёрнут (контракт 1.1.79 §76).
    expect(side.keys.toSet(), {
      for (final e in want.entries)
        if (e.value != null) e.key,
    }, reason: '$where: набор свёрнутых источников');
    for (final e in want.entries) {
      if (e.value == null) continue;
      final w = (e.value as Map).cast<String, dynamic>();
      final g = side[e.key]!;
      expect(g['mode'], w['mode'], reason: '$where ${e.key}: mode');
      expect(g['tag'], w['tag'], reason: '$where ${e.key}: tag');
      final wAuto = (w['auto'] as Map?)?.cast<String, dynamic>();
      final gAuto = (g['auto'] as Map?)?.cast<String, dynamic>();
      if (wAuto == null) {
        expect(gAuto, isNull, reason: '$where ${e.key}: auto у manual');
        continue;
      }
      expect(gAuto, isNotNull, reason: '$where ${e.key}: auto');
      for (final a in wAuto.entries) {
        expect(gAuto![a.key], a.value, reason: '$where ${e.key}: auto.${a.key}');
      }
    }
  }

  compare('состояние', got);
  compare('повторный экспорт', exported);
}

/// §722 — запись «тег» (корневой сервер) или «имя папки/тег» (член) →
/// (текст источника, вид). `null` — записи нет.
(String, SourceDialect)? _ownRecordOf(_State state, String key) {
  final slash = key.indexOf('/');
  if (slash < 0) {
    for (final l in state.lists) {
      if (l is UserServer &&
          (l.name == key || (l.nodes.isNotEmpty && l.nodes.first.tag == key))) {
        return (l.rawBody, l.dialect);
      }
    }
    return null;
  }
  final folder = key.substring(0, slash);
  final tag = key.substring(slash + 1);
  (String, SourceDialect)? hit;
  for (final l in state.lists) {
    if (l is! FolderServers || l.name != folder) continue;
    for (final m in l.members) {
      if (m.node?.tag == tag) hit = (m.raw, m.dialect);
    }
  }
  return hit;
}

/// §576/§722 — `origin_raw`: «тег» (корневой сервер) или «имя папки/тег»
/// (член) → JSON источника записи (объект или массив, по значению; у объекта
/// корневой `tag` не сравнивается — его несёт запись).
///
/// §741 (контракт 1.1.172) — ожидание СТРОКОЙ: текст байт в байт
/// (комментарии JSON-исходника хранятся как набраны). Расхождение LxBox:
/// тег записи живёт в тексте голого тела (имя узла читается из его JSON),
/// и импорт кладёт его правкой текста ([withJsonTag], комментарии и прочие
/// байты не трогаются) — допускается ровно эта вставка.
void _checkOriginRaw(_State state, Map<String, dynamic> expected) {
  final want = (expected['origin_raw'] as Map?)?.cast<String, dynamic>();
  if (want == null) return;
  want.forEach((key, wantBody) {
    final rec = _ownRecordOf(state, key);
    expect(rec, isNotNull, reason: 'origin_raw: нет записи $key');
    if (wantBody is String) {
      final tag = key.substring(key.indexOf('/') + 1);
      expect(rec!.$1, anyOf(wantBody, withJsonTag(wantBody, tag)),
          reason: 'origin_raw $key: источник записи строкой (байт в байт)');
      return;
    }
    Object? got = jsonDecode(rec!.$1);
    Object? exp = wantBody;
    if (got is Map && exp is Map) {
      got = Map<String, dynamic>.from(got)..remove('tag');
      exp = Map<String, dynamic>.from(exp)..remove('tag');
    }
    expect(got, exp, reason: 'origin_raw $key: источник записи');
  });
}

/// §722 — `origin_kind`: ключ как у `origin_raw` → вид записи
/// (`singbox | xray | uri | wg_ini`).
void _checkOriginKind(_State state, Map<String, dynamic> expected) {
  final want = (expected['origin_kind'] as Map?)?.cast<String, dynamic>();
  if (want == null) return;
  want.forEach((key, kind) {
    final rec = _ownRecordOf(state, key);
    expect(rec, isNotNull, reason: 'origin_kind: нет записи $key');
    expect(rec!.$2.code, kind, reason: 'origin_kind $key');
  });
}
