/// §357 — псевдопротокол `lxbox://` в кнопках nudges-ленты.
///
/// Грамматика: `lxbox://<action>:<payload>` — действие отделено от аргумента
/// ДВОЕТОЧИЕМ: payload — сырая строка «всё после первого `:`», поэтому
/// аргументом может быть целый URI со слешами/query/фрагментом
/// (`lxbox://add:vless://uuid@host:443?…#имя`). `Uri.parse` НЕ используется —
/// он видит в `route:dns` пару host:port; парсим строкой.
///
/// v1-действия:
/// - `route:<screen>[/<tab>]` — открыть экран приложения (реестр ниже);
/// - `add:<uri>` — открыть Servers с предзаполненным полем ввода (добавление
///   подтверждает сам юзер — авто-add запрещён: nudges.json приезжает с
///   GitHub, компрометация канала не должна подсовывать юзерам чужой сервер);
/// - `share:<текст>` — системный share-лист (кнопка «поделиться»); экран
///   сообщения НЕ закрывается (юзер возвращается после отправки).
///
/// Forward-compat: неизвестное действие/экран → кнопка НЕ показывается
/// (см. [isResolvableNudgeAction]) — новые действия в JSON не ломают
/// старые версии приложения.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Widget;

/// Разобранная lxbox-ссылка: действие + сырой payload.
@immutable
class NudgeLinkAction {
  const NudgeLinkAction(this.action, this.payload);

  final String action;
  final String payload;

  static const _scheme = 'lxbox://';

  /// null — не lxbox-ссылка (обычный URL) или битая (нет `:`/пустые части).
  static NudgeLinkAction? parse(String url) {
    if (!url.startsWith(_scheme)) return null;
    final rest = url.substring(_scheme.length);
    final i = rest.indexOf(':');
    if (i <= 0) return null; // нет действия или нет разделителя
    final payload = rest.substring(i + 1);
    if (payload.isEmpty) return null;
    return NudgeLinkAction(rest.substring(0, i), payload);
  }
}

/// Экраны действия `route:` — первый `/`-сегмент payload'а. `profiler` —
/// семантический алиас (сегодня = Debug/Profiling): слаг обозначает
/// назначение, а не место в UI, и переживёт переезд фичи между экранами.
const kNudgeRouteScreens = <String>{
  'servers',
  'routing',
  'dns',
  'vpn-settings',
  'app-settings',
  'speedtest',
  'diagnostics', // §687
  'stats',
  'config',
  'debug',
  'about',
  'profiler',
};

/// Маршрут AI-чата: возврат снапшота закрывает экраны поверх него, а не его.
const kAiChatRouteName = 'ai-chat';

/// Экран по внутренней ссылке у нынешнего `HomeScreen`. Чат переживает его
/// пересоздание, поэтому берёт экраны отсюда, а не у того, кто его открыл.
Widget? Function(NudgeLinkAction action)? currentRouteScreen;

/// Вкладки экранов: второй сегмент `route:<screen>/<tab>`. Первая в списке
/// открывается и без него; незнакомая — тоже первая. Разбирает
/// `_buildNudgeScreen` главного экрана.
const kNudgeRouteTabs = <String, List<String>>{
  'routing': ['directions', 'presets', 'rules', 'dns', 'tunnel-apps'],
  'vpn-settings': ['system', 'core', 'mode'],
  'app-settings': [
    'general',
    'appearance',
    'subscriptions',
    'diagnostics',
    'automation',
  ],
  'diagnostics': [
    'url-check',
    'stun',
    'network-quality',
    'speed-test',
    'path-mtu',
    'exits',
    'rule-sets',
    'dns',
    'time',
    'wireguard-keys',
    'uuid',
  ],
  'stats': ['overview', 'connections', 'live'],
  'debug': ['logs', 'crashes', 'oom', 'profiling'],
  'about': ['', 'donate'],
};

/// Всё, что открывает кнопка-ссылка: экраны и их вкладки.
List<String> nudgeRouteTargets() => [
      for (final s in kNudgeRouteScreens) ...[
        s,
        for (final t in kNudgeRouteTabs[s] ?? const <String>[])
          if (t.isNotEmpty) '$s/$t',
      ],
    ];

/// Номер вкладки [tab] экрана [screen]; незнакомая — 0.
int nudgeRouteTabIndex(String screen, String? tab) {
  final i = kNudgeRouteTabs[screen]?.indexOf(tab ?? '') ?? -1;
  return i < 0 ? 0 : i;
}

/// `route:<screen>[/<tab>[/…]]` → сегменты payload'а.
List<String> routeSegments(NudgeLinkAction a) => a.payload.split('/');

/// Может ли ЭТА версия приложения исполнить действие. false → кнопка
/// скрывается молча (forward-compat с будущими действиями в JSON).
bool isResolvableNudgeAction(NudgeLinkAction a) => switch (a.action) {
      'route' => kNudgeRouteScreens.contains(routeSegments(a).first),
      'add' => a.payload.trim().isNotEmpty,
      'share' => a.payload.trim().isNotEmpty,
      _ => false,
    };

/// §357 — действия, которые НЕ уводят с экрана сообщения (как https-кнопки:
/// юзер может поделиться и остаться, потом нажать «Прочитал»).
bool isInPlaceNudgeAction(NudgeLinkAction a) => a.action == 'share';
