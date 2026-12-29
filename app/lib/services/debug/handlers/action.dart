import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../../../models/server_list.dart';
import '../../subscription/auto_updater.dart';
import '../../../models/custom_rule.dart';
import '../../../models/preset_rule_set.dart';
import '../../../models/tunnel_status.dart';
import '../../app_log.dart';
import '../../automation/handlers.dart' as automation;
import '../../core_reject/core_reject_runner.dart';
import '../../core_reject/core_reject_state.dart';
import '../../diagnostics/path_mtu.dart';
import '../../error_humanize.dart';
import '../../../vpn/platform_channels.dart';
import '../../../vpn/box_vpn_client.dart';
import '../../../vpn/cc_channel.dart';
import '../../rule_set_downloader.dart';
import '../../settings_storage.dart';
import '../../template_loader.dart';
import '../../update_checker.dart';
import '../../version_info.dart';
import '../context.dart';
import '../contract/errors.dart';
import '../transport/request.dart';
import '../transport/response.dart';
import '_shared.dart' show coreTag;
import 'action_params.dart';
import 'load_wait.dart';
import '../serializers/subs.dart' show subProblem;
import 'subs.dart' show subLoadResult;
import 'vpn_wait.dart';

/// `/action/*` — side-effect triggers. Все endpoints требуют POST.
///
/// Контракт ответа: если action сматчен и handler дошёл до конца — ответ
/// всегда `{"ok": true, "action": "<name>", ...extras}`. Любой failure
/// (missing param, precondition, upstream crash) — соответствующий
/// [DebugError]. Юзер сверху получает либо 200 + ok=true, либо 4xx/5xx
/// — никаких `ok: false` в 200 ответах.
///
/// Большинство триггеров fire-and-forget: домен работает асинхронно,
/// статус читается через `/state`. Это матчит UI ("нажал — отпустил")
/// и даёт консистентные тайминги.
Future<DebugResponse> actionHandler(
  DebugRequest req,
  DebugContext ctx,
) async {
  if (req.method != 'POST') {
    throw const BadRequest('actions require POST');
  }
  final p = actionParams(req);
  return withIgnored(await _action(p.req, ctx), p.ignored);
}

Future<DebugResponse> _action(DebugRequest req, DebugContext ctx) async {
  return switch (req.path) {
    '/action/urltest' => _urltest(req, ctx),
    '/action/urltest-all' => _urltestAll(ctx),
    '/action/switch-node' => _switchNode(req, ctx),
    '/action/set-group' => _setGroup(req, ctx),
    '/action/start-vpn' => _startVpn(req, ctx),
    '/action/start-vpn-headless' => _startVpnHeadless(req, ctx),
    '/action/check-config' => _checkConfig(req, ctx),
    '/action/stop-vpn' => _stopVpn(req, ctx),
    '/action/reconnect' => _reconnect(req, ctx),
    '/action/reload-vpn' => _reloadVpn(req, ctx),
    '/action/clear-error' => _clearError(ctx),
    '/action/force-stop-vpn' => _forceStopVpn(ctx),
    '/action/set-transient-timeout' => _setTransientTimeout(req, ctx),
    '/action/set-core-hang-limit' => _setCoreHangLimit(req),
    '/action/reset-network' => _resetNetwork(ctx),
    '/action/clear-dns-cache' => _clearDnsCache(),
    '/action/quic-knobs' => _quicKnobs(req),
    '/action/rebuild-config' => _rebuildConfig(ctx),
    '/action/refresh-subs' => _refreshSubs(req, ctx),
    '/action/download-srs' => _downloadSrs(req, ctx),
    '/action/clear-srs' => _clearSrs(req, ctx),
    '/action/toast' => _toast(req, ctx),
    '/action/emulate-error' => _emulateError(req, ctx),
    '/action/check-updates' => _checkUpdates(req, ctx),
    '/action/preview-empty-state' => _previewEmptyState(req, ctx),
    '/action/pathmtu' => _pathMtu(req),
    _ => throw NotFound('action: ${req.path}'),
  };
}

/// `POST /action/pathmtu[?target=<host|ip>][&limit=<576..9000>]`
///
/// §725 — замер Path MTU мимо туннеля (тот же поиск, что остров Path MTU у
/// узла direct). Синхронно: поиск укладывается в ~20 с; страховочная отмена
/// через 25 с, чтобы ответ успел до таймаута запроса.
Future<DebugResponse> _pathMtu(DebugRequest req) async {
  final target = (req.q('target') ?? '').trim();
  final int? limit;
  try {
    limit = parsePathMtuLimit(req.q('limit') ?? '');
  } on FormatException {
    throw const BadRequest('limit: 576..9000');
  }
  final cancel = PathMtuCancel();
  final guard = Timer(const Duration(seconds: 25), cancel.cancel);
  try {
    final vpn = await BoxVpnClient().getVpnStatus();
    final r = await findPathMtu(
      const ChannelPathMtuProber(),
      target.isEmpty ? kPathMtuDefaultTarget : target,
      cancel: cancel,
      limit: limit,
    );
    return JsonResponse({
      'ok': true,
      'action': 'pathmtu',
      ...r.toJson(vpnRunning: vpn.isUp),
    });
  } finally {
    guard.cancel();
  }
}

/// POST /action/preview-empty-state?on=true|false
///
/// UI-only override: HomeScreen рендерит empty-state как при чистой
/// инсталляции (`Add a server` CTA вместо узлов и Start), реальные
/// данные не стираются. Полезно для скриншотов / regression-теста UX
/// без `pm clear`.
///
/// Возвращает: `{"ok": true, "action": "preview-empty-state", "on": <bool>}`.
Future<DebugResponse> _previewEmptyState(
  DebugRequest req,
  DebugContext ctx,
) async {
  final home = ctx.home;
  if (home == null) throw const Conflict('home controller not ready');
  final on = (req.query['on'] ?? 'true').toLowerCase() == 'true';
  home.setPreviewEmpty(on);
  return JsonResponse({
    'ok': true,
    'action': 'preview-empty-state',
    'on': on,
  });
}

/// Force update check (bypass 24h cap + auto_check_updates toggle).
/// Mirrors UI "Check now" button. Returns the result so the caller can
/// see what UpdateChecker found, без захода в /logs.
///
/// Body: none. Query: none.
/// Response: {"ok": true, "action": "check-updates", "kind": "newer|upToDate|failed|skipped",
///            "tag": "v1.5.0", "html_url": "...", "message": "...", "dismissed": false}
Future<DebugResponse> _checkUpdates(DebugRequest req, DebugContext ctx) async {
  final result = await UpdateChecker.I.forceCheck(
    localVersion: VersionInfo.I.version,
  );
  final body = <String, Object?>{
    'ok': true,
    'action': 'check-updates',
    'kind': result.kind.name,
  };
  final info = result.info;
  if (info != null) {
    body['tag'] = info.tag;
    body['name'] = info.name;
    body['html_url'] = info.htmlUrl;
    body['published_at'] = info.publishedAt?.toUtc().toIso8601String();
    body['dismissed'] = result.dismissed;
  }
  if (result.localVersion != null) body['local_version'] = result.localVersion;
  if (result.message != null) body['message'] = result.message;
  return JsonResponse(body);
}

/// Эмулирует ошибку для демонстрации humanizeError'а.
/// POST /action/emulate-error?kind=<socket|timeout|http-401|http-404|
///   http-410|http-429|http-503|format|fs|plain|all>
///
/// Writes humanized samples to AppLog (строка вида
/// `emulate-error [kind=...]: <humanized>`). Просмотр — через `/logs`.
/// `kind=all` прогоняет весь набор.
Future<DebugResponse> _emulateError(
  DebugRequest req,
  DebugContext ctx,
) async {
  final kind = req.requiredQuery('kind');

  Exception buildException(String k) => switch (k) {
        'socket' => const SocketException('emulated: host lookup failed'),
        'timeout' => TimeoutException('emulated: request timeout'),
        'http-401' =>
          const HttpException('HTTP 401 for https://provider.example/sub/***'),
        'http-404' =>
          const HttpException('HTTP 404 for https://provider.example/sub/***'),
        'http-410' =>
          const HttpException('HTTP 410 for https://provider.example/sub/***'),
        'http-429' =>
          const HttpException('HTTP 429 for https://provider.example/sub/***'),
        'http-503' =>
          const HttpException('HTTP 503 for https://provider.example/sub/***'),
        'format' => const FormatException('emulated: not valid JSON'),
        'fs' => const FileSystemException('emulated: permission denied'),
        'plain' => Exception('emulated plain exception text'),
        _ => throw BadRequest(
            'kind must be one of socket|timeout|http-401|http-404|'
            'http-410|http-429|http-503|format|fs|plain|all, got "$k"'),
      };

  final kinds = kind == 'all'
      ? [
          'socket',
          'timeout',
          'http-401',
          'http-404',
          'http-410',
          'http-429',
          'http-503',
          'format',
          'fs',
          'plain',
        ]
      : [kind];

  final samples = <Map<String, String>>[];
  for (final k in kinds) {
    final e = buildException(k);
    final humanized = humanizeError(e).renderEn();
    samples.add({'kind': k, 'humanized': humanized});
    AppLog.I.error('emulate-error [kind=$k]: $humanized');
  }

  return _ok('emulate-error', {'samples': samples});
}

/// Единый конструктор успешного ответа.
JsonResponse _ok(String action, [Map<String, Object?> extras = const {}]) {
  return JsonResponse({
    'ok': true,
    'action': action,
    ...extras,
  });
}

/// `/action/urltest` — единый endpoint для запуска URLTest. Scope
/// определяется query-param'ом (ровно один из):
///
/// - `?tag=<node>`  — single-node URLTest через CommandClient `urlTestOutbound`
/// - `?group=<tag>` — group URLTest через CommandClient (требует tunnel up)
/// - `?all=true`    — mass URLTest всех нод активной группы (concurrency 10)
Future<DebugResponse> _urltest(DebugRequest req, DebugContext ctx) async {
  final home = ctx.requireHome();
  // §163 — `?cancel=1` отменяет in-flight mass-ping (epoch-bump). Раньше из
  // Debug API можно было только запустить mass-тест (?all), но не остановить.
  if (req.query['cancel'] != null) {
    home.cancelMassPing();
    return _ok('urltest', {'scope': 'cancel'});
  }
  final tag = req.query['tag'];
  final group = req.query['group'];
  final all = req.query['all'];
  final scopes = [
    if (tag != null) 'tag',
    if (group != null) 'group',
    if (all != null) 'all',
  ];
  if (scopes.isEmpty) {
    throw const BadRequest('one of "tag" / "group" / "all" required');
  }
  if (scopes.length > 1) {
    throw BadRequest('exactly one of "tag" / "group" / "all" — got ${scopes.join("+")}');
  }
  if (tag != null) {
    if (tag.isEmpty) throw const BadRequest('"tag" empty');
    unawaited(home.runNodeUrltest(tag));
    return _ok('urltest', {'scope': 'node', 'tag': tag});
  }
  if (group != null) {
    // §290 — group-scope делегируется в shared handler (общая база с Automation
    // API), а не дублирует precondition'ы/вызов `runGroupUrltest` здесь. Прочие
    // scope (tag/all/cancel) — Debug-only, остаются ниже.
    await automation.actionUrltestGroup(group, ctx);
    return _ok('urltest', {'scope': 'group', 'group': group});
  }
  // all=true (or any value — presence-only flag)
  unawaited(home.runMassUrltest());
  return _ok('urltest', {'scope': 'mass'});
}

/// `/action/urltest-all` — групповой URLTest всех urltest-групп (общий
/// обработчик с Automation API). Отдельный маршрут: `all` у `/action/urltest`
/// занят под mass-ping узлов.
Future<DebugResponse> _urltestAll(DebugContext ctx) async {
  final groups = await automation.actionUrltestAll(ctx);
  return _ok('urltest-all', {'groups': groups});
}

Future<DebugResponse> _switchNode(DebugRequest req, DebugContext ctx) async {
  final tag = coreTag(ctx, req.requiredQuery('tag'));
  final group = req.query['group'];
  // Без group (или group = выбранная) — выбор в группе главного экрана, как у
  // Intent API. С group — выбор внутри любого селектора, например вложенного
  // Направления, как на экране узла; группа главного экрана не меняется.
  if (group != null && group.isNotEmpty) {
    final home = ctx.requireHome();
    if (group != home.state.selectedGroup) {
      if (tag.isEmpty) throw const BadRequest('"tag" empty');
      // Без VPN выбор в своей ручной группе запоминается, как на экране
      // группы, и действует со следующего включения.
      if (!home.state.tunnelUp &&
          await ctx.requireSub().rememberGroupMember(group, tag, live: false)) {
        return _ok('switch-node',
            {'tag': tag, 'group': group, 'applies': 'on the next VPN start'});
      }
      if (!home.state.groups.contains(group)) {
        throw NotFound('group not found: "$group"');
      }
      if (!home.state.tunnelUp) throw const Conflict('tunnel not connected');
      if (!await home.selectInGroup(group, tag)) {
        final members = home.state.ccGroups
            .where((g) => g.tag == group && g.itemsComplete)
            .firstOrNull
            ?.items
            .map((i) => i.tag);
        if (members != null && !members.contains(tag)) {
          throw NotFound('"$tag" is not in "$group": '
              'see exits in GET /directions/{tag}');
        }
        throw Conflict('node switch failed: "$tag" in "$group"');
      }
      return _ok('switch-node', {'tag': tag, 'group': group});
    }
  }
  await automation.actionSwitchNode(tag, ctx);
  return _ok('switch-node', {'tag': tag});
}

Future<DebugResponse> _setGroup(DebugRequest req, DebugContext ctx) async {
  final group = req.requiredQuery('group');
  await automation.actionSetGroup(group, ctx);
  return _ok('set-group', {'group': group});
}

Future<DebugResponse> _startVpn(DebugRequest req, DebugContext ctx) async {
  final wait = vpnWaitOf(req);
  final before = await _vpnBeforeStart();
  if (wait != null) {
    final home = ctx.requireHome();
    final waited = await waitVpnStart(home, wait, () async {
      await home.start();
      return home.startProblem;
    });
    return _ok('start-vpn', {...before, ...waited});
  }
  await automation.actionStartVpn(ctx);
  return _ok('start-vpn', before);
}

/// Был ли VPN включён до команды старта: тогда она ничего не запускает и
/// изменённый конфиг не применяет. Подключение, которое ещё идёт, — отдельный
/// случай: команда присоединяется к нему. Спрашиваем службу: экран мог отстать.
Future<Map<String, Object?>> _vpnBeforeStart() async {
  final status = await BoxVpnClient().getVpnStatus();
  return {
    'already_running': status == TunnelStatus.connected,
    if (status == TunnelStatus.connecting) 'already_connecting': true,
  };
}

Future<DebugResponse> _stopVpn(DebugRequest req, DebugContext ctx) async {
  final wait = vpnWaitOf(req) ?? const Duration(seconds: kVpnStopSeconds);
  return _ok('stop-vpn', await waitVpnStop(ctx.requireHome(), wait));
}

/// `POST /action/start-vpn-headless` — §165. Поднять VPN БЕЗ Activity/consent —
/// для автономного тестирования/automation. Работает только если VPN-разрешение
/// уже выдано юзером ранее (тот же путь, что §047 Tasker-старт). Если разрешения
/// нет — `needs_consent:true`, нужен ручной старт из UI. В отличие от `start-vpn`
/// (идёт через Activity и может показать consent-диалог), этот стартует прямо
/// через `BoxVpnService.start()`. Debug API живёт в Flutter-процессе (не привязан
/// к VPN), поэтому роут доступен при опущенном туннеле.
///
/// Фича 478 — `?guard=true` поднимает VPN ЧЕРЕЗ страховку: тот же автомат, что
/// на кнопке Start (`core_reject_runner.dart`), а не голый native-старт. Это
/// единственный способ проверить фичу на устройстве, где на экран смотреть
/// некому: отказ ядра, назвавший узел, выключит его и запустит тихий цикл
/// `checkConfig`, а фаза и выключенное читаются из `/core_reject`.
///
/// Диалога на экране нет. Вопрос предела идёт через `CoreRejectState.askPrompt`
/// (тот же, что `GET/POST /core_reject/prompt`); `answer=keep` можно поставить
/// в очередь до старта прогона.
///
/// Без флага — как плитка в шторке: отказ ядра чинит сама служба VPN
/// (`StartRepairClient.kt`).
Future<DebugResponse> _startVpnHeadless(
  DebugRequest req,
  DebugContext ctx,
) async {
  final wait = vpnWaitOf(req);
  final before = await _vpnBeforeStart();
  if (!req.qBool('guard')) {
    if (wait != null) {
      final waited = await waitVpnStart(ctx.requireHome(), wait, () async {
        final r = await BoxVpnClient().startVpnHeadless();
        if (r.started) return null;
        return r.needsConsent ? 'VPN permission is not granted' : '';
      });
      return _ok('start-vpn-headless', {
        'started': true,
        'needs_consent': false,
        'guard': false,
        ...before,
        ...waited,
      });
    }
    final r = await BoxVpnClient().startVpnHeadless();
    return _ok('start-vpn-headless', {
      'started': r.started,
      'needs_consent': r.needsConsent,
      'guard': false,
      ...before,
    });
  }
  if (CoreRejectState.I.guardActive) {
    throw const Conflict('guard already running');
  }
  final home = ctx.requireHome();
  final sub = ctx.requireSub();
  if (wait != null) {
    final waited = await waitVpnGuard(home, wait,
        () => runCoreRejectGuard(home: home, sub: sub, headless: true));
    return _ok('start-vpn-headless',
        {'guard': true, 'started': true, 'async': true, ...before, ...waited});
  }
  // Однопоточный HTTP-сервер не должен висеть на всём прогоне: стартуем
  // асинхронно, состояние читается через GET /core_reject. Ошибку ловим
  // здесь — иначе unawaited-future роняет зону.
  unawaited(() async {
    try {
      await runCoreRejectGuard(home: home, sub: sub, headless: true);
    } catch (e) {
      AppLog.I.warning('core reject guard (async): $e');
    }
  }());
  return _ok('start-vpn-headless', {
    'guard': true,
    'started': true,
    'async': true,
    ...before,
  });
}

/// `POST /action/check-config` — Фича 478. Прогнать `Libbox.checkConfig` по
/// ТЕКУЩЕМУ собранному конфигу и отдать вердикт ядра дословно. Это та же
/// проверка, которой страховка крутит тихий цикл, но одним выстрелом и без
/// туннеля: видно, примет ядро конфиг или нет, ДО нажатия Start.
///
/// `error` — сырой текст ядра, без обёрток приложения: по нему и разбирается
/// грамматика PARSING_PRINCIPLES §9.
///
/// Сервер однопоточный, поэтому ждём вердикт с потолком: `?timeout_ms=`
/// (по умолчанию 10 с, максимум — таймаут запроса). Не успели — 409, а не
/// вечный висяк.
Future<DebugResponse> _checkConfig(DebugRequest req, DebugContext ctx) async {
  final home = ctx.requireHome();
  // §494 — тело запроса: проверить ЭТОТ JSON; без тела — собранный на диске.
  final String config;
  if (req.body.isEmpty) {
    config = home.state.configRaw;
  } else {
    try {
      config = utf8.decode(req.body, allowMalformed: false);
    } on FormatException {
      throw const BadRequest('body is not valid UTF-8');
    }
  }
  if (config.isEmpty) {
    throw const Conflict('no config built yet');
  }
  final capMs = ctx.config.requestTimeout.inMilliseconds;
  var timeoutMs = int.tryParse(req.query['timeout_ms'] ?? '') ?? 10000;
  if (timeoutMs <= 0 || (capMs > 0 && timeoutMs > capMs)) {
    timeoutMs = capMs > 0 ? capMs : 10000;
  }
  final started = DateTime.now();
  CoreCheck? r;
  try {
    r = await BoxVpnClient()
        .checkConfig(config)
        .timeout(Duration(milliseconds: timeoutMs));
  } on TimeoutException {
    throw Conflict('checkConfig did not answer in ${timeoutMs}ms');
  }
  final ms = DateTime.now().difference(started).inMilliseconds;
  // Моста нет (старый native, ядро не подгружено) — отвечать нечем, и молчать
  // об этом нельзя: `ok:false` соврал бы, что конфиг плохой.
  if (r == null) throw const Conflict('checkConfig bridge unavailable');
  return _ok('check-config', {
    'config_ok': r.ok,
    'error': r.error,
    'ms': ms,
    'bytes': config.length,
  });
}

/// `POST /action/force-stop-vpn` — §140, debug/diagnostics.
///
/// Напрямую дёргает native `forceStopVPN` (минуя transient-таймаут): тот же
/// путь `doForceStop`, что и при зависшем ядре. Освобождает CommandServer-порт 63130
/// (teardown ПЕРЕД `stopSelf`, §140), сервис убивается жёстко. В отличие от
/// `stop-vpn` (кооперативный, ждёт Stopped от ядра) — fire-and-forget.
///
/// Назначение: on-device проверка `doForceStop`-пути и того, что повторный старт
/// после force-stop НЕ падает с `bind: address already in use`.
/// Возвращает `{"ok": true, "action": "force-stop-vpn", "native_ok": <bool>}`.
Future<DebugResponse> _forceStopVpn(DebugContext ctx) async {
  final home = ctx.requireHome();
  final ok = await home.debugForceStopVpn();
  return _ok('force-stop-vpn', {'native_ok': ok});
}

/// `POST /action/reconnect` — §047/§163. Stop→Start одной командой (под общим
/// busy-wrap). Если туннель не up — делегирует в start(). Базовый automation-
/// глагол «починить соединение» — раньше требовал двух вызовов (stop-vpn +
/// start-vpn) с гонкой transient-таймаута.
Future<DebugResponse> _reconnect(DebugRequest req, DebugContext ctx) async {
  final home = ctx.requireHome();
  final wait = vpnWaitOf(req);
  if (wait != null) {
    return _ok('reconnect', await waitVpnReconnect(home, wait));
  }
  await home.reconnect();
  return _ok('reconnect', {'error': ?home.reloadRefusal});
}

/// `POST /action/reload-vpn` — in-place reload sing-box runtime БЕЗ убийства
/// Android-сервиса (cooldown-gated через canReload). Чистый примитив «применить
/// изменение конфига/настроек» — туннель дропается на ~3с, сервис жив. Если
/// reload недоступен (не connected / в cooldown) — возвращает applied:false.
Future<DebugResponse> _reloadVpn(DebugRequest req, DebugContext ctx) async {
  final home = ctx.requireHome();
  final wait = vpnWaitOf(req);
  if (wait != null) {
    return _ok(
        'reload-vpn', {'applied': true, ...await waitVpnReload(home, wait)});
  }
  final canReload = home.canReload;
  if (canReload) await home.reloadVpn();
  // Задача 818 — ядро не приняло конфиг: reload не выполнен, VPN на прежнем.
  final refusal = canReload ? home.reloadRefusal : null;
  return _ok('reload-vpn', {
    'applied': canReload && refusal == null,
    'error': ?refusal,
  });
}

/// `POST /action/clear-error` — сбросить lastError-баннер программно (после того
/// как automation обработала/спровоцировала ошибку). Раньше баннер сбрасывался
/// только тапом юзера или успешной операцией.
Future<DebugResponse> _clearError(DebugContext ctx) async {
  final home = ctx.requireHome();
  home.clearError();
  return _ok('clear-error');
}

/// `POST /action/set-transient-timeout?connecting=<ms>&stopping=<ms>` — §140.
///
/// Переопределяет пороги transient-таймаута (`_armTransientTimeout`) в
/// миллисекундах. Любой из параметров опционален — не переданный не меняется.
/// Минимум хотя бы один параметр. Для on-device теста force-stop'а: поставить
/// `connecting=500`, чтобы `_armTransientTimeout` сработал быстро, не дожидаясь
/// реального зависона ядра (issue #2).
///
/// Возвращает текущие (применённые) значения:
/// `{"ok": true, "action": "set-transient-timeout", "connecting_ms": N, "stopping_ms": N}`.
Future<DebugResponse> _setTransientTimeout(
  DebugRequest req,
  DebugContext ctx,
) async {
  final home = ctx.requireHome();
  final connectingRaw = req.q('connecting');
  final stoppingRaw = req.q('stopping');
  if (connectingRaw == null && stoppingRaw == null) {
    throw const BadRequest(
        'at least one of connecting/stopping (ms) required');
  }
  final connectingMs = _parsePositiveMs(connectingRaw, 'connecting');
  final stoppingMs = _parsePositiveMs(stoppingRaw, 'stopping');
  final applied = home.debugSetTransientTimeouts(
    connectingMs: connectingMs,
    stoppingMs: stoppingMs,
  );
  return _ok('set-transient-timeout', {
    'connecting_ms': applied.connectingMs,
    'stopping_ms': applied.stoppingMs,
  });
}

/// `POST /action/set-core-hang-limit?ms=<ms>` — срок, за который ядро должно
/// подняться на старте и на перезапуске, в процессе VPN; `ms=0` — по формуле
/// (как порог `connecting` окна, плюс надбавка). Не уложилось — VPN
/// выключается с причиной, брошенное ядро завершает процесс VPN. Значение
/// лежит файлом в процессе VPN до `ms=0`.
/// `{"ok": true, "action": "set-core-hang-limit", "ms": N}` (0 — формула).
Future<DebugResponse> _setCoreHangLimit(DebugRequest req) async {
  final raw = req.q('ms');
  final ms = raw == null ? null : int.tryParse(raw);
  if (ms == null || ms < 0) {
    throw BadRequest('ms must be a non-negative integer (ms), got "$raw"');
  }
  final applied = await BoxVpnClient().setCoreHangLimit(ms);
  if (applied == null) throw const BadRequest('VPN process did not answer');
  return _ok('set-core-hang-limit', {'ms': applied});
}

/// Парсит положительный int (мс) из query. `null` raw → `null` (не менять).
int? _parsePositiveMs(String? raw, String name) {
  if (raw == null) return null;
  final v = int.tryParse(raw);
  if (v == null || v <= 0) {
    throw BadRequest('$name must be a positive integer (ms), got "$raw"');
  }
  return v;
}

/// `POST /action/reset-network` — light recovery без recreate'а box runtime.
///
/// Дёргает `commandServer.resetNetwork()` через MethodChannel. Внутри sing-box:
///   - закрывает все active connections (`connectionManager.CloseAll()`)
///   - flush'ит DNS cache + reset'ит DoH/DoT/UDP transports
///   - передёргивает interface bindings у inbound/outbound/endpoint dialer'ов
/// БЕЗ recreate'а box, БЕЗ recreate'а Service, БЕЗ touch'а TUN fd, БЕЗ
/// перечитывания config'а. Tunnel остаётся `connected`. См. spec 031.
///
/// Требует tunnel up — без него resetNetwork no-op в libbox (нет instance).
/// Возвращает `{"ok": true, "action": "reset-network"}` независимо — реальный
/// эффект асинхронен и наблюдается через `/state` (`traffic.active_connections`
/// упадёт до ~0 моментально, потом начнёт заполняться заново).
Future<DebugResponse> _resetNetwork(DebugContext ctx) async {
  final ok = await automation.actionResetNetwork(ctx);
  return _ok('reset-network', {'native_ok': ok});
}

/// `POST /action/clear-dns-cache` — «Clear DNS cache» экрана DNS: соединения не
/// рвутся.
Future<DebugResponse> _clearDnsCache() async {
  try {
    await CcChannel.instance.clearDnsCache();
  } on PlatformException catch (e) {
    throw Conflict(e.code == 'not_running'
        ? 'VPN is not running'
        : (e.message ?? e.code));
  }
  return _ok('clear-dns-cache', const {});
}

/// `POST /action/quic-knobs?gso=on|off[&ecn=on|off]` — §341: диагностические
/// env-ручки quic-go (`QUIC_GO_DISABLE_GSO` / `QUIC_GO_DISABLE_ECN`) через
/// static Libbox-вызов. `off` = выключить offload/маркировку (env=true),
/// `on` = вернуть авто-детект библиотеки (env снят). Меняет поведение только
/// НОВЫХ QUIC-сокетов — после переключения передёрни соединения
/// (`/action/reload-vpn` или `/action/reset-network`), иначе живой клиент
/// останется на старом сокете. Хотя бы один параметр обязателен.
/// `native_ok=false` по ручке = AAR без экспорта (ядро старее §341).
Future<DebugResponse> _quicKnobs(DebugRequest req) async {
  final applied = <String, Object?>{};
  var any = false;
  for (final knob in const ['gso', 'ecn']) {
    final raw = req.query[knob];
    if (raw == null) continue;
    final disabled = switch (raw) {
      'off' => true,
      'on' => false,
      _ => throw BadRequest('$knob must be "on" or "off", got "$raw"'),
    };
    any = true;
    final ok = await BoxVpnClient().setQuicKnob(knob, disabled: disabled);
    applied[knob] = {'disabled': disabled, 'native_ok': ok};
  }
  if (!any) {
    throw const BadRequest('pass at least one of gso=on|off, ecn=on|off');
  }
  return _ok('quic-knobs', applied);
}

Future<DebugResponse> _rebuildConfig(DebugContext ctx) async {
  // §037: явный 409 если lock включён — обрабатывается внутри
  // automation.actionRebuildConfig (общий путь с Automation API).
  final bytes = await automation.actionRebuildConfig(ctx);
  return _ok('rebuild-config', {'bytes': bytes});
}

Future<DebugResponse> _refreshSubs(DebugRequest req, DebugContext ctx) async {
  final force = loadForceOf(req);
  final wait = loadWaitOf(req.query['wait']);
  if (wait == null) {
    await automation.actionRefreshSubs(force, ctx);
    return _ok('refresh-subs', {'force': force});
  }
  final updater = ctx.autoUpdater;
  if (updater == null) throw const Conflict('auto updater not ready');
  final sub = ctx.requireSub();
  // Попытка отмечается у каждой записи: по ней видно, до кого дошла очередь.
  final tried = {
    for (final e in sub.entries)
      if (e.list case final SubscriptionServers l) e.id: l.lastUpdateAttempt,
  };
  final ran = await updater
      .maybeUpdateAll(UpdateTrigger.manual, force: force)
      .timeout(wait,
          onTimeout: () => throw StillLoading(
              'the subscriptions are still loading after ${wait.inSeconds} s, the '
              'load goes on: do not rebuild the config yet, read GET /subs later'));
  if (!ran) {
    throw const Conflict(
        'not started: another update of the subscriptions is running');
  }
  final done = [
    for (final e in sub.entries)
      if (e.list case final SubscriptionServers l
          when l.lastUpdateAttempt != tried[e.id])
        e,
  ];
  // Не загрузилась ни одна — ошибкой, как у одной подписки: применять нечего.
  if (done.isNotEmpty &&
      done.every((e) => e.lastUpdateStatus != UpdateStatus.ok)) {
    throw UpstreamError('none of the subscriptions was loaded, the previous '
        'servers stay: ${[
      for (final e in done)
        '${e.name}${switch (subProblem(e)) { final p? => ' ($p)', _ => '' }}',
    ].join('; ')}');
  }
  return _ok('refresh-subs', {
    'force': force,
    'loaded': [for (final e in done) subLoadResult(e)],
    'changed': updater.lastPass.changed,
    'failed': updater.lastPass.failed,
    // Не подошёл срок обновления, выключена; с force — только выключенные.
    'skipped': tried.length - done.length,
  });
}

Future<DebugResponse> _downloadSrs(DebugRequest req, DebugContext ctx) async {
  final id = req.requiredQuery('ruleId');
  final rules = await SettingsStorage.getCustomRules();
  CustomRule? rule;
  for (final r in rules) {
    if (r.id == id) {
      rule = r;
      break;
    }
  }
  if (rule == null) throw NotFound('rule: $id');
  if (rule is CustomRulePreset) return _downloadPresetSrs(rule);
  final refs = rule.allRefs;
  if (refs.isEmpty) throw const Conflict('rule has no srsUrl');
  // ## 12 / §757 — все наборы дерева, кэш по ссылке (`<id>~<h8>`).
  final paths = <String>[];
  for (final ref in refs) {
    final path = await RuleSetDownloader.download(
        CustomRuleTree.cacheIdFor(id, ref), ref);
    if (path == null) throw const UpstreamError('srs download failed');
    paths.add(path);
  }
  return _ok('download-srs', {'rule_id': id, 'path': paths.first, 'paths': paths});
}

/// Наборы пресета из библиотеки: те же, что качает ☁ на экране Routing, —
/// включённые гейтом. Вместе: шесть файлов по одному не уложились бы в срок
/// запроса.
Future<DebugResponse> _downloadPresetSrs(CustomRulePreset rule) async {
  final preset = (await TemplateLoader.load())
      .selectableRules
      .where((p) => p.presetId == rule.presetId)
      .firstOrNull;
  if (preset == null) throw NotFound('preset: ${rule.presetId}');
  final sets = remoteRuleSetsOfPreset(
      preset, rule, await SettingsStorage.getAllVars());
  if (sets.isEmpty) {
    throw Conflict('preset "${rule.presetId}" has no rule sets to download');
  }
  final paths = await Future.wait([
    for (final s in sets)
      RuleSetDownloader.downloadForPreset(rule.presetId, s.tag, s.url),
  ]);
  final failed = [
    for (final (i, s) in sets.indexed)
      if (paths[i] == null) s.tag,
  ];
  if (failed.isNotEmpty) {
    throw UpstreamError('srs download failed: ${failed.join(', ')}');
  }
  return _ok('download-srs',
      {'rule_id': rule.id, 'path': paths.first, 'paths': paths});
}

Future<DebugResponse> _clearSrs(DebugRequest req, DebugContext ctx) async {
  final id = req.requiredQuery('ruleId');
  // §757 — файлы всех наборов правила (кэш по ссылке) и файл старой схемы.
  final rules = await SettingsStorage.getCustomRules();
  final preset = rules
      .whereType<CustomRulePreset>()
      .where((r) => r.id == id)
      .firstOrNull;
  final cacheIds = {
    id,
    for (final r in rules)
      if (r.id == id) ...r.cacheIds,
    // У пресета — все его наборы, и выключенные гейтом.
    if (preset != null)
      for (final p in (await TemplateLoader.load()).selectableRules)
        if (p.presetId == preset.presetId)
          for (final s in remoteRuleSetsOfPreset(p))
            RuleSetDownloader.presetCacheId(preset.presetId, s.tag),
  };
  for (final c in cacheIds) {
    await RuleSetDownloader.delete(c);
  }
  return _ok('clear-srs', {'rule_id': id});
}

/// Native platform channel для Toast. Расширяет существующий
/// `com.leadaxe.lxbox/methods` (см. `VpnPlugin.kt`) методом `showToast`.
/// Сообщение обрезается до 200 символов (Android Toast всё равно больше
/// не показывает).
const _methodChannel = MethodChannel(PlatformChannels.methods);

Future<DebugResponse> _toast(DebugRequest req, DebugContext ctx) async {
  final msg = req.requiredQuery('msg');
  final duration = req.q('duration') ?? 'short';
  if (duration != 'short' && duration != 'long') {
    throw BadRequest('duration must be "short" or "long", got "$duration"');
  }
  final trimmed = msg.length > 200 ? msg.substring(0, 200) : msg;
  try {
    await _methodChannel.invokeMethod('showToast', {
      'msg': trimmed,
      'duration': duration,
    });
  } on PlatformException catch (e) {
    throw UpstreamError('toast failed: ${e.message}');
  } on MissingPluginException {
    throw const Conflict('showToast not implemented in native plugin');
  }
  return _ok('toast', {'msg': trimmed, 'duration': duration});
}
