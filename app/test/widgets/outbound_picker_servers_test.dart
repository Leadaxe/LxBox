import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/direction.dart' show UrltestMode;
import 'package:lxbox/models/protocol_names.dart';
import 'package:lxbox/models/source_replace.dart' show ReplaceMode;
import 'package:lxbox/widgets/outbound_picker.dart';

// Задача 790 — раздел «Servers (N)» пикера цели.
void main() {
  const options = [
    OutboundOption(value: 'direct-out', label: 'direct'),
    OutboundOption(value: 'vpn-1', label: 'vpn-1'),
  ];
  const servers = [
    RuleTargetServer(
      tag: 'Home NL',
      kind: RuleTargetKind.server,
      protocol: 'vless',
    ),
    RuleTargetServer(tag: 'my-tail', kind: RuleTargetKind.tailscale),
    RuleTargetServer(
      tag: 'group-1',
      kind: RuleTargetKind.group,
      count: 3,
      mode: UrltestMode.fastest,
    ),
    RuleTargetServer(tag: 'chain-1', kind: RuleTargetKind.chain, count: 2),
  ];

  Future<void> pump(
    WidgetTester tester,
    String value, {
    List<RuleTargetServer> list = servers,
    bool dense = false,
    bool allowReject = true,
    bool blankWhenUnset = false,
    ValueChanged<String>? onChanged,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 320,
              child: OutboundPicker(
                value: value,
                options: options,
                servers: list,
                dense: dense,
                allowReject: allowReject,
                blankWhenUnset: blankWhenUnset,
                onChanged: onChanged ?? (_) {},
              ),
            ),
          ),
        ),
      ),
    );
  }

  // Выбор `@outbound` у правила из частей (контракт 1.1.216): «нет выбора» —
  // законное состояние; первый пункт («direct») выдал бы себя за цель.
  testWidgets('blankWhenUnset: пусто и Reject без пункта — поле пустое',
      (tester) async {
    for (final v in ['', 'reject']) {
      await pump(tester, v, allowReject: false, blankWhenUnset: true);
      expect(find.text('direct'), findsNothing, reason: v);
      expect(find.text('vpn-1'), findsNothing, reason: v);
    }
    await pump(tester, 'vpn-1', allowReject: false, blankWhenUnset: true);
    expect(find.text('vpn-1'), findsOneWidget);
    // Без флага — прежний вид: первый пункт.
    await pump(tester, '', allowReject: false);
    expect(find.text('direct'), findsOneWidget);
  });

  testWidgets('группы System и Directions; без серверов группы Servers нет',
      (tester) async {
    await pump(tester, 'vpn-1', list: const []);
    await tester.tap(find.text('vpn-1'));
    await tester.pumpAndSettle();
    expect(find.text('System'), findsOneWidget);
    expect(find.text('Directions'), findsOneWidget);
    expect(find.textContaining('Servers'), findsNothing);
    // System — direct и Reject выше заголовка Directions; vpn-1 — ниже.
    double y(String t) => tester.getTopLeft(find.text(t).last).dy;
    expect(y('direct'), lessThan(y('Directions')));
    expect(y('Reject'), lessThan(y('Directions')));
    expect(y('vpn-1'), greaterThan(y('Directions')));
    // Заголовок не выбирается.
    await tester.tap(find.text('System'));
    await tester.pumpAndSettle();
    expect(find.text('Directions'), findsOneWidget);
  });

  for (final dense in [false, true]) {
    testWidgets(
      'раздел свёрнут, раскрывается на месте, выбор (dense: $dense)',
      (tester) async {
        String? picked;
        await pump(tester, 'vpn-1', dense: dense, onChanged: (v) => picked = v);
        await tester.tap(find.text('vpn-1'));
        await tester.pumpAndSettle();
        expect(find.text('Servers (4)'), findsOneWidget);
        expect(find.text('Home NL'), findsNothing);

        await tester.tap(find.text('Servers (4)'));
        await tester.pumpAndSettle();
        // Меню не закрылось: Направления и серверы видны.
        expect(find.text('direct'), findsWidgets);
        expect(find.text('Home NL'), findsOneWidget);
        expect(find.text('VLESS'), findsOneWidget);
        expect(find.text('Tailscale'), findsOneWidget);
        expect(find.text('🎯 fastest · 3'), findsOneWidget);
        expect(find.text('chain · 2'), findsOneWidget);

        await tester.ensureVisible(find.text('my-tail'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('my-tail'));
        await tester.pumpAndSettle();
        expect(picked, 'my-tail');
      },
    );
  }

  testWidgets('цель в Servers: поле «имя · вид», раздел раскрыт', (
    tester,
  ) async {
    await pump(tester, 'group-1');
    expect(find.text('group-1'), findsOneWidget);
    expect(find.text('🎯 fastest · 3'), findsOneWidget);
    await tester.tap(find.text('group-1'));
    await tester.pumpAndSettle();
    expect(find.text('Home NL'), findsOneWidget);
    expect(find.text('chain · 2'), findsOneWidget);
  });

  testWidgets('папки — свёрнутые ветки после Servers; выбор и раскрытие',
      (tester) async {
    const folder = [
      RuleTargetServer(
        tag: 'W DE',
        kind: RuleTargetKind.server,
        protocol: 'trojan',
        folderId: 'F1',
        folderName: 'Work',
      ),
      RuleTargetServer(
        tag: 'H FR',
        kind: RuleTargetKind.server,
        protocol: 'vless',
        folderId: 'F2',
        folderName: 'Home',
      ),
    ];
    String? picked;
    await pump(tester, 'vpn-1',
        list: [...servers, ...folder], onChanged: (v) => picked = v);
    await tester.tap(find.text('vpn-1'));
    await tester.pumpAndSettle();
    double y(String t) => tester.getTopLeft(find.text(t)).dy;
    expect(y('Servers (4)'), lessThan(y('Work (1)')));
    expect(y('Work (1)'), lessThan(y('Home (1)')));
    expect(find.text('W DE'), findsNothing);
    await tester.tap(find.text('Work (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Trojan'), findsOneWidget);
    expect(find.text('H FR'), findsNothing);
    await tester.tap(find.text('W DE'));
    await tester.pumpAndSettle();
    expect(picked, 'W DE');

    // Цель в папке: её ветка раскрыта, остальные — нет. Без своих серверов
    // поиск остаётся в первой ветке.
    await pump(tester, 'H FR', list: folder);
    expect(find.text('H FR'), findsOneWidget);
    await tester.tap(find.text('H FR'));
    await tester.pumpAndSettle();
    expect(find.text('H FR'), findsNWidgets(2));
    expect(find.text('W DE'), findsNothing);
    expect(find.textContaining('Servers'), findsNothing);
    await tester.enterText(
        find.byKey(const ValueKey('picker-search-field')), 'w de');
    await tester.pumpAndSettle();
    expect(find.text('Work'), findsOneWidget);
    expect(find.text('W DE'), findsOneWidget);
  });

  // 790, 27.12.2026 — «так автоузел надо же к папке привязять , может ее
  // выбираемой сделать?»
  testWidgets('заменённая папка выбирается строкой, стрелка раскрывает серверы',
      (tester) async {
    const list = [
      RuleTargetServer(
        tag: 'WARP',
        kind: RuleTargetKind.replace,
        count: 2,
        mode: UrltestMode.fastest,
        replaceMode: ReplaceMode.auto,
        folderId: 'F1',
        folderName: 'WARP',
      ),
      RuleTargetServer(
        tag: 'Provider',
        kind: RuleTargetKind.replace,
        count: 200,
        replaceMode: ReplaceMode.both,
        folderId: 'S1',
        folderName: 'My sub',
      ),
      RuleTargetServer(
        tag: 'WARP AWG',
        kind: RuleTargetKind.server,
        protocol: 'awg',
        folderId: 'F1',
        folderName: 'WARP',
      ),
    ];
    String? picked;
    await pump(tester, 'vpn-1', list: list, onChanged: (v) => picked = v);
    await tester.tap(find.text('vpn-1'));
    await tester.pumpAndSettle();
    expect(find.text('🎯 fastest · 2'), findsOneWidget);
    // Первым — имя источника, своё имя группы — справа; у подписки стрелки нет.
    expect(find.text('My sub'), findsOneWidget);
    expect(find.text('Provider'), findsOneWidget);
    expect(find.text('both · 200'), findsOneWidget);
    expect(find.byKey(const ValueKey('picker-branch-expand-My sub')),
        findsNothing);
    expect(find.text('WARP AWG'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('picker-branch-expand-WARP')));
    await tester.pumpAndSettle();
    expect(picked, isNull);
    expect(find.text('WARP AWG'), findsOneWidget);
    await tester.tap(find.text('WARP'));
    await tester.pumpAndSettle();
    expect(picked, 'WARP');

    // Поиск — по имени источника и по имени группы.
    for (final q in ['my sub', 'provider']) {
      await pump(tester, 'vpn-1', list: list, onChanged: (v) => picked = v);
      await tester.tap(find.text('vpn-1'));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const ValueKey('picker-search-field')), q);
      await tester.pumpAndSettle();
      await tester.tap(find.text('both · 200'));
      await tester.pumpAndSettle();
      expect(picked, 'Provider', reason: q);
    }

    // Закрытое поле: папка и режим целиком, своё имя группы — в окне.
    await pump(tester, 'Provider', list: list, dense: true);
    expect(find.text('My sub'), findsOneWidget);
    expect(find.text('both · 200'), findsOneWidget);
    expect(find.text('Provider'), findsNothing);

    // Имя группы то же, что у папки.
    await pump(tester, 'WARP', list: list);
    expect(find.text('WARP'), findsOneWidget);
    expect(find.text('🎯 fastest · 2'), findsOneWidget);
  });

  testWidgets('выбор Направления из меню с разделом', (tester) async {
    String? picked;
    await pump(tester, 'Home NL', onChanged: (v) => picked = v);
    await tester.tap(find.text('Home NL'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('direct').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('direct').last);
    await tester.pumpAndSettle();
    expect(picked, 'direct-out');
  });

  testWidgets('компактное поле в строке без ширины: длинное имя не ломает',
      (tester) async {
    const long = RuleTargetServer(
      tag: 'A very long server name that does not fit into the row at all',
      kind: RuleTargetKind.server,
      protocol: 'vless',
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Row(
          children: [
            const Expanded(child: Text('Rule name')),
            OutboundPicker(
              value: long.tag,
              options: options,
              servers: const [long],
              onChanged: (_) {},
            ),
          ],
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(OutboundPicker)).width,
        lessThanOrEqualTo(kDenseMaxWidth));
  });

  test('протоколы — привычным написанием, как у лаунчера', () {
    expect(protocolName('vless'), 'VLESS');
    expect(protocolName('hysteria2'), 'Hysteria2');
    expect(protocolName('openconnect'), 'OpenConnect');
    expect(protocolName('masque'), 'MASQUE');
    expect(protocolName('wireguard'), 'WireGuard');
    expect(protocolName('shadowsocks'), 'Shadowsocks');
    expect(protocolName('foo'), 'FOO');
    // Подписи списков: у прочих типов — как раньше, код типа заглавными.
    expect(protocolCaps('openvpn-client'), 'OPENVPN');
    for (final t in ['openconnect', 'wireguard', 'vless', 'urltest']) {
      expect(protocolCaps(t), t.toUpperCase());
    }
  });
}
