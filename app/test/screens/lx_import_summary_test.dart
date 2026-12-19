import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/screens/backup_screen/lx_import_summary.dart';
import 'package:lxbox/services/l10n/locale_controller.dart';
import 'package:lxbox/services/lx_backup.dart';
import 'package:lxbox/services/lx_backup_import.dart';

/// §641 — превью и снек импорта LX Backup после §640: файл без ключа `rules`
/// правил не трогает, замена правил приёмника — не отказ.
LxBackupFile _file({
  int rules = 0,
  bool rulesDeclared = true,
  int replaced = 0,
  List<LxBackupWarning> other = const [],
  List<LxServer> servers = const [],
}) => LxBackupFile(
  version: 1,
  exportedByApp: 'L×Box',
  exportedByVersion: '2.25.12',
  exportedAt: '',
  directions: const [],
  rules: [for (var i = 0; i < rules; i++) CustomRuleTree.flat(name: 'r$i')],
  subscriptions: const [],
  servers: servers,
  vars: const {},
  routeFinal: null,
  warnings: [
    ...other,
    if (replaced > 0) LxBackupWarning(kWarnRulesReplaced, 'rules: $replaced'),
  ],
  rulesDeclared: rulesDeclared,
);

const _refused = LxBackupWarning(kWarnVarSkipped, 'preset:x.vars.y');

void main() {
  group('превью: последняя строка', () {
    test('ключа rules нет — правила остаются', () {
      final lines = lxImportPreviewLines(_file(rulesDeclared: false));
      expect(lines.last, 'This file has no rules. The current rules stay.');
    });

    test('ключ есть, у приёмника правил нет — добавляет', () {
      final lines = lxImportPreviewLines(_file(rules: 2));
      expect(lines.last, "Importing adds the file's rules.");
    });

    test('ключ есть, у приёмника 5 правил — заменяет 5', () {
      final lines = lxImportPreviewLines(_file(rules: 2, replaced: 5));
      expect(lines.last, 'Importing replaces the current 5 rule(s).');
    });
  });

  group('превью: «Not applied as-is:»', () {
    test('одна замена — заголовка нет', () {
      final lines = lxImportPreviewLines(_file(rules: 2, replaced: 5));
      expect(lines, isNot(contains('Not applied as-is:')));
      expect(lines.where((l) => l.contains('rules: 5')), isEmpty);
    });

    test('неясная цель — текст говорит, что запись приехала выключенной', () {
      final lines = lxImportPreviewLines(_file(rules: 1, other: const [
        LxBackupWarning(kWarnUnknownOutbound, 'A → DE',
            reason: kTargetReasonAmbiguous),
        LxBackupWarning(kWarnUnknownOutbound, 'dns:x → DE',
            kind: kTargetKindDnsServer, reason: kTargetReasonAmbiguous),
        LxBackupWarning(kWarnUnknownOutbound, 'B → XX',
            reason: kTargetReasonNotFound),
      ]));
      const unclear =
          'it is unclear which of the servers with this name is meant';
      expect(lines,
          contains('• A → DE — $unclear, the rule is imported turned off'));
      expect(
          lines,
          contains(
              '• dns:x → DE — $unclear, the DNS server is imported turned off'));
      expect(lines, contains('• B → XX'));
    });

    test('замена и отказ — в списке только отказ', () {
      final lines = lxImportPreviewLines(
        _file(rules: 2, replaced: 5, other: const [_refused]),
      );
      expect(lines, contains('Not applied as-is:'));
      expect(lines, contains('• preset:x.vars.y'));
      expect(lines.where((l) => l.contains('rules: 5')), isEmpty);
    });
  });

  group('снек', () {
    LxImportResult result(
      LxBackupFile f, {
      int directions = 0,
      int subscriptions = 0,
      int servers = 0,
      int folders = 0,
      int chains = 0,
      int groups = 0,
      int settings = 0,
    }) => (
      file: f,
      appliedDirections: directions,
      appliedSubscriptions: subscriptions,
      appliedServers: servers,
      appliedFolders: folders,
      appliedChains: chains,
      appliedGroups: groups,
      appliedSettings: settings,
    );

    LxImportResult everything() => result(
      _file(rules: 123, replaced: 123, other: const [_refused]),
      directions: 12,
      subscriptions: 12,
      servers: 1234,
      folders: 12,
      chains: 12,
      groups: 12,
      settings: 123,
    );

    test('только серверы — ни правил, ни настроек в строке нет', () {
      expect(
        lxImportSnackText(
            result(_file(rulesDeclared: false), servers: 3, folders: 1)),
        'Imported. Servers: 3, folders: 1',
      );
    });

    test('каждый вид назван своим словом, замена и отказ — отдельно', () {
      expect(
        lxImportSnackText(everything()),
        'Imported. Rules: 123, directions: 12, subscriptions: 12, '
        'servers: 1234, folders: 12, chains: 12, auto groups: 12, '
        'settings: 123. Rules replaced: 123. Not applied: 1',
      );
    });

    test('ничего не добавлено, но есть неприменённое — не «импортировано»', () {
      expect(
        lxImportSnackText(
            result(_file(rulesDeclared: false, other: const [_refused]))),
        'Nothing imported. Not applied: 1',
      );
    });

    test('в файле что-то было, но ничего не изменилось', () {
      expect(
        lxImportSnackText(result(_file(
            rulesDeclared: false, servers: const [LxServer(uri: 'x://y')]))),
        'Import finished: nothing has changed.',
      );
    });

    test('пустой файл', () {
      expect(
        lxImportSnackText(result(_file(rulesDeclared: false))),
        'Nothing to import: the file is empty.',
      );
    });

    test('короткая строка видна 4 секунды, длиннее 60 знаков — 10', () {
      expect(lxImportSnackDuration('x' * 60), const Duration(seconds: 4));
      expect(lxImportSnackDuration('x' * 61), const Duration(seconds: 10));
    });

    test('по-китайски порог 30 знаков', () async {
      await LocaleController.I.bootstrap('zh');
      addTearDown(LocaleController.I.resetForTesting);
      expect(lxImportSnackDuration('字' * 30), const Duration(seconds: 4));
      expect(lxImportSnackDuration('字' * 31), const Duration(seconds: 10));
    });

    // Узкий экран 320, крупный шрифт: строка переносится и не обрезается.
    for (final tag in ['en', 'ru', 'zh']) {
      testWidgets('самая длинная строка помещается — $tag', (tester) async {
        await tester.runAsync(() => LocaleController.I.bootstrap(tag));
        addTearDown(LocaleController.I.resetForTesting);
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        final text = lxImportSnackText(everything());
        await tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text(text))),
                child: const Text('go'),
              ),
            ),
          ),
        ));
        await tester.tap(find.text('go'));
        await tester.pumpAndSettle();
        final box = tester.getRect(find.text(text));
        debugPrint('LEN $tag ${text.length} $box $text');
        expect(tester.takeException(), isNull);
        expect(box.left, greaterThanOrEqualTo(0));
        expect(box.right, lessThanOrEqualTo(320));
        expect(box.top, greaterThan(0));
        expect(box.bottom, lessThanOrEqualTo(568));
      });
    }
  });
}
