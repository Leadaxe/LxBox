import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/home_state.dart';
import 'package:lxbox/vpn/cc_channel.dart';

/// Условие Tasker «Active node»: окно пишет узел, через который идёт
/// Направление, — при выбранном Auto сервер автогруппы (тот же узел служба
/// пишет при автосмене без окна).
void main() {
  CcGroup g(String tag, String type, String selected) => CcGroup(
        tag: tag,
        type: type,
        selectable: type == 'selector',
        selected: selected,
        isExpand: false,
        items: const [],
      );

  // Типы — как их отдаёт ядро.
  HomeState state(String dirSelected, String autoSelected,
          {Set<String> autoTags = const {'vpn-1-auto'}}) =>
      HomeState(
        directionAutoTags: autoTags,
        ccGroups: [
          g('vpn-1', 'selector', dirSelected),
          g('vpn-1-auto', 'urltest', autoSelected),
        ],
      );

  test('Auto selected: the auto group server', () {
    expect(state('vpn-1-auto', 'b').automationNodeOf('vpn-1'), 'b');
  });

  test('window does not know the Direction yet: still the auto group server',
      () {
    expect(state('vpn-1-auto', 'b', autoTags: const {}).automationNodeOf('vpn-1'),
        'b');
  });

  test('Auto group not checked yet: its tag', () {
    expect(state('vpn-1-auto', '').automationNodeOf('vpn-1'), 'vpn-1-auto');
  });

  test('server picked by hand: that server', () {
    expect(state('srv', 'b').automationNodeOf('vpn-1'), 'srv');
  });

  test('no selection or unknown Direction: null', () {
    expect(state('', 'b').automationNodeOf('vpn-1'), isNull);
    expect(state('srv', 'b').automationNodeOf('vpn-9'), isNull);
  });
}
