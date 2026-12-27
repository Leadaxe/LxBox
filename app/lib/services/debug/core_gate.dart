import 'dart:convert';

import '../../vpn/box_vpn_client.dart';
import '../app_log.dart';
import 'context.dart';
import 'contract/errors.dart';
import 'edit_routes.dart';
import 'edit_trial.dart';
import 'handlers/_shared.dart' show maybeRebuild;
import 'transport/request.dart';
import 'transport/response.dart';
import 'transport/router.dart';

/// Сколько раз повторить правку, если настройки менялись, пока ядро думало.
const kEditAttempts = 3;

const kEditConflict = 'the settings are being changed by something else right '
    'now: repeat the request. Nothing was changed';

/// Вызовы Debug API, где правка, с которой ядро не примет конфиг, получает
/// отказ с его словами и не сохраняется ([EditTrial]). Остальное идёт в
/// [inner] как есть.
Handler coreGated(Handler inner, {CoreCheckFn? check}) => (req, ctx) async {
      if (req.method == 'PUT' && req.path == '/config') {
        final note = await _wholeConfig(req, ctx, check);
        return _with(await inner(req, ctx), note);
      }
      final route = editRouteOf(req);
      if (route == null || !route.checked || ctx.sub == null) {
        return inner(req, ctx);
      }
      return EditTrial.alone(() => _edit(req, ctx, inner, route, check));
    };

Future<DebugResponse> _edit(DebugRequest req, DebugContext ctx, Handler inner,
    EditRoute route, CoreCheckFn? check) async {
  final rebuild = req.qBool('rebuild');
  final plain = req.withQuery({...req.query}..remove('rebuild'));
  for (var i = 0; i < kEditAttempts; i++) {
    final trial = await EditTrial.open(ctx.registry, check: check);
    final resp = await trial.run(ctx, (c) => inner(plain, c));
    if (resp.status >= 400) return resp;
    final verdict = await trial.judge();
    if (verdict.refusal case final r?) {
      AppLog.I.warning('[debug-api] ${req.method} ${req.path}: the core does '
          'not accept the config, not saved: $r');
      throw CoreRefused(r, field: route.field);
    }
    final saved = await trial.commit(rebuild: rebuild);
    if (!saved.ok) continue;
    return _with(resp, {
      ...verdict.toJson(),
      if (saved.config case final n?) ...{
        'rebuilt': true,
        'config_bytes': n,
      } else
        ...await maybeRebuild(req, ctx),
    });
  }
  throw const Conflict(kEditConflict);
}

/// Конфиг, присланный целиком: негодный не записывается, если прежний ядро
/// принимает.
Future<Map<String, Object?>> _wholeConfig(
    DebugRequest req, DebugContext ctx, CoreCheckFn? check) async {
  final String text;
  try {
    text = utf8.decode(req.body);
    if (jsonDecode(text) is! Map) return const {};
  } on FormatException {
    return const {}; // ответит сам обработчик
  }
  final ask = check ?? BoxVpnClient().checkConfig;
  final r = await ask(text);
  if (r == null) return const EditVerdict.unanswered().toJson();
  if (r.ok) return const {};
  final saved = ctx.home?.state.configRaw ?? '';
  final was = saved.isEmpty ? null : await ask(saved);
  if (was != null && !was.ok) {
    return EditVerdict.brokenBefore(was.error).toJson();
  }
  throw CoreRefused(r.error);
}

DebugResponse _with(DebugResponse resp, Map<String, Object?> more) =>
    more.isEmpty || resp is! JsonResponse || resp.body is! Map
        ? resp
        : JsonResponse({...(resp.body as Map).cast<String, Object?>(), ...more},
            status: resp.status, pretty: resp.pretty);
