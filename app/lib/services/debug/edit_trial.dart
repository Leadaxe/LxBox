import 'dart:async';

import '../../controllers/subscription_controller.dart';
import '../../models/core_reject_verdict.dart';
import '../../models/server_list.dart' show SubscriptionServers;
import '../../vpn/box_vpn_client.dart';
import '../app_log.dart';
import '../core_reject/core_error_parse.dart';
import '../core_reject/core_reject_guard.dart' show DisabledNode;
import '../settings_storage.dart';
import 'context.dart';
import 'contract/errors.dart';
import 'debug_registry.dart';

typedef CoreCheckFn = Future<CoreCheck?> Function(String config);

/// Что решено о правке: сохранить ([refusal] пуст) или нет.
final class EditVerdict {
  const EditVerdict._({
    this.refusal,
    this.silent = false,
    this.before,
    this.switchedOff = const [],
  });

  static const accepted = EditVerdict._();
  const EditVerdict.unanswered() : this._(silent: true);
  const EditVerdict.brokenBefore(String reason) : this._(before: reason);

  /// Правка не сохраняется: слова ядра.
  final String? refusal;

  /// Ядро не ответило, сохраняем без его проверки.
  final bool silent;

  /// Ядро не принимало конфиг и до правки: его слова.
  final String? before;

  /// Серверы, которые внесла правка, а ядро не приняло: сохранены
  /// выключенными, с причиной.
  final List<DisabledNode> switchedOff;

  /// Добавка к ответу; обычно пусто.
  Map<String, Object?> toJson() => {
        if (silent)
          'core_check': 'the core did not answer in time: the change is saved '
              'without its check',
        if (before case final b?)
          'core_error_before': 'the change is saved, but the core did not '
              'accept the config before it either: $b',
        if (switchedOff.isNotEmpty)
          'core_rejected': [
            for (final n in switchedOff) {'tag': n.tag, 'reason': n.reason},
          ],
      };
}

/// Правка или пачка правок на копии настроек: выполнить, спросить ядро,
/// записать или забыть. До [commit] на диск и в окна не попадает ничего.
class EditTrial {
  EditTrial._(this._live, this._draft, this._sub, this._check);

  /// Предел выключений при разборе отказа — как у старта VPN.
  static const _rounds = 10;

  final DebugRegistry _live;
  final CoreCheckFn _check;
  SettingsDraft _draft;
  SubscriptionController _sub;

  /// Собранный из копии конфиг, если собрался.
  String? _config;

  static Future<EditTrial> open(DebugRegistry live,
      {CoreCheckFn? check}) async {
    final sub = live.sub;
    if (sub == null) throw const Conflict('subscription controller not ready');
    final draft = await SettingsDraft.open();
    return EditTrial._(
        live, draft, sub.forkDraft(), check ?? BoxVpnClient().checkConfig);
  }

  /// Правки на копии меняют конфиг.
  bool get changesConfig => _draft.changesConfig;

  /// Выполнить [body] на копии.
  Future<T> run<T>(DebugContext ctx, Future<T> Function(DebugContext) body) {
    final mine = DebugContext(
      registry: DebugRegistry.withSub(ctx.registry, _sub),
      appStartedAt: ctx.appStartedAt,
      config: ctx.config,
      clock: ctx.now,
      log: ctx.log,
    );
    return _draft.run(() => body(mine));
  }

  static Future<String?> _build(SettingsDraft d, SubscriptionController s) =>
      d.build(s.generateConfig);

  /// Спросить ядро о копии. Правка, не меняющая конфиг, и несобравшийся
  /// конфиг ядра не касаются.
  Future<EditVerdict> judge() async {
    if (!_draft.changesConfig) return EditVerdict.accepted;
    final config = _config = await _build(_draft, _sub);
    if (config == null) return EditVerdict.accepted;
    final first = await _check(config);
    if (first == null) return const EditVerdict.unanswered();
    if (first.ok) return EditVerdict.accepted;

    final after = await _heal(_draft.fork(), _sub, config, first.error);
    final was = await _before();
    if (was == null) return const EditVerdict.unanswered();
    if (was.refusal case final old?) return EditVerdict.brokenBefore(old);
    if (after.refusal case final r?) return EditVerdict._(refusal: r);

    final known = {for (final n in was.off) n.ref};
    final fresh = [
      for (final n in after.off)
        if (!known.contains(n.ref)) n,
    ];
    if (fresh.isEmpty) return EditVerdict.brokenBefore(first.error);

    // Серверы, которых в конфиге до правки не было: их негодность — не отказ
    // всей правке, если среди них есть и годные.
    final brought = _sub.activeNodeRefs.difference(_live.sub!.activeNodeRefs);
    final foreign = fresh.where((n) => !brought.contains(n.ref)).firstOrNull;
    final provider = fresh.every((n) => _fromProvider(n.ref));
    if (foreign != null || (!provider && fresh.length >= brought.length)) {
      final n = foreign ?? fresh.first;
      return EditVerdict._(refusal: '"${n.tag}": ${n.reason}');
    }
    _draft = after.draft;
    _sub = after.sub;
    _config = after.config;
    return EditVerdict._(switchedOff: fresh);
  }

  bool _fromProvider(CoreRejectNodeRef? ref) => _sub.entries
      .any((e) => e.id == ref?.sourceId && e.list is SubscriptionServers);

  /// Принимало ли ядро настройки до правки; `null` — не ответило.
  Future<({String? refusal, List<DisabledNode> off})?> _before() async {
    const fine = (refusal: null, off: <DisabledNode>[]);
    final d = _draft.before();
    final s = _live.sub!.forkDraft();
    final config = await _build(d, s);
    if (config == null) return fine;
    final r = await _check(config);
    if (r == null) return null;
    if (r.ok) return fine;
    final h = await _heal(d, s, config, r.error);
    return (refusal: h.refusal, off: h.off);
  }

  /// Выключать на копии узлы, которые называет ядро, пока оно не примет
  /// конфиг, — как это сделает старт VPN.
  Future<
      ({
        SettingsDraft draft,
        SubscriptionController sub,
        String config,
        String? refusal,
        List<DisabledNode> off,
      })> _heal(SettingsDraft d, SubscriptionController from, String config,
      String error) async {
    final s = from.forkDraft();
    final off = <DisabledNode>[];
    final seen = <CoreRejectNodeRef>{};
    String? refusal = error;
    for (var i = 0; i < _rounds; i++) {
      final hit = parseCoreRejection(
          refusal!,
          CoreConfigTags.fromConfigJson(config,
              all: s.lastEmittedTagMap.keys.toSet()));
      if (hit == null) break;
      final ref = await d.run(() async =>
          await s.disableNodeByCoreTag(hit.tag, hit.reason) ??
          await s.disableChainByCoreTag(hit.tag, hit.reason));
      if (ref == null || !seen.add(ref)) break;
      off.add(DisabledNode(tag: hit.tag, reason: hit.reason, ref: ref));
      final next = await _build(d, s);
      if (next == null) break;
      config = next;
      final r = await _check(config);
      if (r == null || r.ok) {
        refusal = null;
        break;
      }
      refusal = r.error;
    }
    return (draft: d, sub: s, config: config, refusal: refusal, off: off);
  }

  /// Записать копию. `ok: false` — настройки успели измениться, не записано
  /// ничего. [rebuild] — сохранить и конфиг: `config` — сколько символов
  /// записано, `null` — его надо собрать обычной сборкой.
  Future<({bool ok, int? config})> commit({required bool rebuild}) async {
    final live = _live.sub;
    // От сверки до замены — без `await`.
    if (live == null || !_draft.baseIsCurrent || !live.canAdoptDraft(_sub)) {
      return (ok: false, config: null);
    }
    final config = _config;
    final home = _live.home;
    final ready =
        rebuild && config != null && home != null && _sub.draftConfigIsFinal;
    _draft.commit(withBuild: ready);
    live.adoptDraft(_sub, withBuild: ready);
    final generation = SettingsStorage.configDirtyGeneration;
    if (ready) SettingsStorage.configDirty = false;
    await SettingsStorage.flushToDisk();
    if (!ready) return (ok: true, config: null);
    // Пока писали, человек поменял что-то ещё: конфиг уже не последний.
    var written = false;
    if (SettingsStorage.configDirtyGeneration == generation) {
      try {
        written = await home.saveParsedConfig(config);
      } catch (e) {
        AppLog.I.warning('the config of the change is not written: $e');
      }
    }
    if (!written) SettingsStorage.configDirty = true;
    return (ok: true, config: written ? config.length : null);
  }

  static Future<void> _queue = Future.value();

  /// Правки идут по одной: вторая начинается с того, что записала первая.
  static Future<T> alone<T>(Future<T> Function() body) {
    final prev = _queue;
    final done = Completer<void>();
    _queue = done.future;
    return prev.then((_) => body()).whenComplete(done.complete);
  }
}
