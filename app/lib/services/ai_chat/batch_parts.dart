import 'api_call_class.dart';
import 'batch_runner.dart';

const kAiStopsVpn = {'/action/stop-vpn', '/action/force-stop-vpn'};
const kAiStartsVpn = {
  '/action/start-vpn',
  '/action/start-vpn-headless',
  '/action/reconnect',
};

/// Пачка по карточкам: подряд идущие обычные действия — одна часть, подряд
/// идущие удаления и другие опасные — другая. Порядок вызовов прежний.
///
/// От выключения VPN до его включения — одно целое: ждать ответа человека на
/// вторую карточку телефон без связи не должен. Чтение стоит с соседями.
List<List<AiCall>> aiBatchParts(List<AiCall> calls) {
  final out = <List<AiCall>>[];
  bool? danger; // часть, которая сейчас собирается; `null` — пока чтения
  for (var i = 0; i < calls.length;) {
    var end = i + 1;
    if (kAiStopsVpn.contains(calls[i].path)) {
      final on = calls.indexWhere((c) => kAiStartsVpn.contains(c.path), end);
      if (on >= 0) end = on + 1;
    }
    final block = calls.sublist(i, end);
    i = end;
    final kind = block.every((c) => c.callClass == AiCallClass.read)
        ? null
        : block.any((c) => c.callClass == AiCallClass.dangerous);
    if (out.isEmpty || kind != null && danger != null && kind != danger) {
      out.add([]);
      danger = null;
    }
    out.last.addAll(block);
    danger ??= kind;
  }
  return out;
}
