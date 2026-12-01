import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/nudges/nudge_nav.dart';

/// §357 — парсер `lxbox://action:payload` и резолвабельность действий.
void main() {
  group('NudgeLinkAction.parse', () {
    test('route: экран и экран/вкладка', () {
      final a = NudgeLinkAction.parse('lxbox://route:dns')!;
      expect(a.action, 'route');
      expect(a.payload, 'dns');
      expect(routeSegments(a), ['dns']);

      final b = NudgeLinkAction.parse('lxbox://route:debug/profiling')!;
      expect(routeSegments(b), ['debug', 'profiling']);
    });

    test('payload — целый URI со своим ://, query и фрагментом', () {
      const uri =
          'vless://uuid@154.83.246.52:443?flow=xtls-rprx-vision&sni=x#%F0%9F%87%B3%F0%9F%87%B1';
      final a = NudgeLinkAction.parse('lxbox://add:$uri')!;
      expect(a.action, 'add');
      expect(a.payload, uri, reason: 'всё после первого ":" — сырой payload');
    });

    test('не-lxbox и битые → null', () {
      expect(NudgeLinkAction.parse('https://github.com/x'), isNull);
      expect(NudgeLinkAction.parse('lxbox://route'), isNull,
          reason: 'нет разделителя действия');
      expect(NudgeLinkAction.parse('lxbox://route:'), isNull,
          reason: 'пустой payload');
      expect(NudgeLinkAction.parse('lxbox://:dns'), isNull,
          reason: 'пустое действие');
      expect(NudgeLinkAction.parse(''), isNull);
    });
  });

  group('isResolvableNudgeAction', () {
    test('route: все экраны реестра резолвятся', () {
      for (final s in kNudgeRouteScreens) {
        expect(
            isResolvableNudgeAction(NudgeLinkAction.parse('lxbox://route:$s')!),
            true,
            reason: s);
      }
    });

    test('route: неизвестный экран / add: пустой / чужое действие → false', () {
      expect(
          isResolvableNudgeAction(
              NudgeLinkAction.parse('lxbox://route:teleport')!),
          false);
      expect(
          isResolvableNudgeAction(NudgeLinkAction.parse('lxbox://add: ')!),
          false);
      expect(
          isResolvableNudgeAction(
              NudgeLinkAction.parse('lxbox://teleport:mars')!),
          false,
          reason: 'forward-compat: будущие действия старые версии прячут');
    });

    test('share: непустой payload резолвится и НЕ уводит с экрана', () {
      final a = NudgeLinkAction.parse('lxbox://share:Смотри — L×Box https://x')!;
      expect(a.action, 'share');
      expect(isResolvableNudgeAction(a), true);
      expect(isInPlaceNudgeAction(a), true);
      expect(
          isResolvableNudgeAction(NudgeLinkAction.parse('lxbox://share:   ')!),
          false);
      // route/add — уводят (pushReplacement), не in-place.
      expect(
          isInPlaceNudgeAction(NudgeLinkAction.parse('lxbox://route:dns')!),
          false);
    });

    test('route:about/donate — донат вкладкой, отдельного слага нет', () {
      final a = NudgeLinkAction.parse('lxbox://route:about/donate')!;
      expect(routeSegments(a), ['about', 'donate']);
      expect(isResolvableNudgeAction(a), true);
      expect(
          isResolvableNudgeAction(NudgeLinkAction.parse('lxbox://route:donate')!),
          false,
          reason: 'донат — состояние About, а не самостоятельный экран');
    });

    test('route: вкладка не влияет на резолвабельность', () {
      expect(
          isResolvableNudgeAction(
              NudgeLinkAction.parse('lxbox://route:debug/whatever')!),
          true,
          reason: 'неизвестная вкладка деградирует к дефолтной на экране');
    });
  });
}
