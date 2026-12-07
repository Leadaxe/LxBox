import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// QA задачи 790 — проверка соединения ядра (URL Check) входит в роутер через
// inbound режима (`ConnTestInbound.kt`: `tun-in` при TUN, `mixed-in` в
// proxy), и именно к этим тегам шаблон привязывает sniff. Без совпадения
// sniff не даёт домена, доменное правило проходит мимо и URL Check
// показывает путь по `route.final`. Тест держит теги в одном наборе.

void main() {
  test('sniff шаблона привязан к tun-in и mixed-in (ConnTestInbound.kt)', () {
    final raw = File('assets/wizard_template.json').readAsStringSync();
    final kt = File('android/app/src/main/kotlin/com/leadaxe/lxbox/vpn/'
            'ConnTestInbound.kt')
        .readAsStringSync();
    expect(kt, contains('const val TUN = "tun-in"'));
    expect(kt, contains('const val MIXED = "mixed-in"'));

    final inbounds = <String>{};
    void walk(Object? n) {
      if (n is Map) {
        if (n['action'] == 'sniff' && n['inbound'] is List) {
          for (final i in n['inbound'] as List) {
            final cond = i is Map ? i['#if'] : null;
            final v = cond is Map ? cond['#value'] : i;
            if (v is String) inbounds.add(v);
          }
        }
        n.values.forEach(walk);
      } else if (n is List) {
        n.forEach(walk);
      }
    }

    walk(jsonDecode(raw));
    expect(inbounds, {'tun-in', 'mixed-in'});
  });
}
