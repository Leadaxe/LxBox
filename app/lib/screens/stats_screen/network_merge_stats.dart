import '../../services/builder/post_steps.dart'
    show
        kNetworkMergeCellularSuffix,
        kNetworkMergeWeightSep,
        kNetworkMergeWifiSuffix;

/// Задача 774 — статистика «Wi-Fi + мобильная сеть вместе» по сетям, как
/// у net-merge (`status`: состояние проверки, активные/всего соединений,
/// трафик, текущая и пиковая скорость на адаптер).
///
/// Сеть соединения — по его цепочке узлов (`CcConnection.chains`): копия
/// узла с суффиксом `@wifi` / `@cellular` (шаг сборки `applyNetworkMerge`).
/// Соединение без такой копии в цепочке (узел не раздвоен) в счёт не идёт.
enum MergeNet { wifi, cellular }

/// Соединение для счётчика: то, что нужно из `CcConnection` ядра (экран
/// переводит сам — `screens/` не импортирует канал ядра, правило границ).
typedef MeterConn = ({
  String id,
  List<String> chains,
  int uplink,
  int downlink,
  bool closed,
  int createdAt,
  int closedAt,
});

/// Член группы для состояния сети: тег и задержка последней проверки (мс,
/// 0 — не ответил / не проверялся).
typedef MeterMember = ({String tag, int delay});

/// Сеть соединения по цепочке; `null` — цепочка без копии по сети.
MergeNet? mergeNetOf(List<String> chains) {
  for (final t in chains) {
    if (t.endsWith(kNetworkMergeWifiSuffix)) return MergeNet.wifi;
    if (t.endsWith(kNetworkMergeCellularSuffix)) return MergeNet.cellular;
  }
  return null;
}

/// Снимок одной сети для экрана.
class MergeNetStats {
  const MergeNetStats({
    this.active = 0,
    this.total = 0,
    this.up = 0,
    this.down = 0,
    this.rateUp = 0,
    this.rateDown = 0,
    this.peakDown = 0,
    this.alive = 0,
    this.members = 0,
    this.bestDelay = 0,
  });

  /// Живых соединений сейчас.
  final int active;

  /// Соединений за время наблюдения (уникальные id).
  final int total;

  /// Байт за время наблюдения.
  final int up;
  final int down;

  /// Байт/с по последнему интервалу.
  final double rateUp;
  final double rateDown;

  /// Наибольшая скорость приёма за время наблюдения, байт/с.
  final double peakDown;

  /// Копий этой сети, прошедших последнюю проверку группы, из [members].
  final int alive;
  final int members;

  /// Лучшая задержка проверки среди живых копий, мс (0 — нет данных).
  final int bestDelay;

  int get bytes => up + down;
}

/// Накопитель статистики по сетям. Живёт, пока открыт экран: трафик
/// считается приростами по id соединения, поэтому закрытые соединения и
/// выпадение старых закрытых из ленты ядра (окно ~5 мин) итог не портят.
/// Первый снимок засевает итог текущими значениями соединений.
class NetworkMergeMeter {
  final Map<String, (MergeNet, int, int)> _seen = {};
  final Map<MergeNet, _Acc> _acc = {for (final n in MergeNet.values) n: _Acc()};
  DateTime? _lastAt;
  Map<MergeNet, (int alive, int members, int best)> _health = const {};

  /// Видел ли счётчик хоть одно соединение или копию по сети: без этого
  /// карточку не показываем (функция выключена).
  bool get hasData => _seen.isNotEmpty || _health.values.any((h) => h.$2 > 0);

  void updateConnections(Iterable<MeterConn> conns, DateTime now) {
    final active = {for (final n in MergeNet.values) n: 0};
    final deltaUp = {for (final n in MergeNet.values) n: 0};
    final deltaDown = {for (final n in MergeNet.values) n: 0};
    for (final c in conns) {
      final net = mergeNetOf(c.chains);
      if (net == null) continue;
      if (!c.closed) active[net] = active[net]! + 1;
      final prev = _seen[c.id];
      final du = c.uplink - (prev?.$2 ?? 0);
      final dd = c.downlink - (prev?.$3 ?? 0);
      if (du > 0) deltaUp[net] = deltaUp[net]! + du;
      if (dd > 0) deltaDown[net] = deltaDown[net]! + dd;
      if (prev == null) _acc[net]!.total++;
      _seen[c.id] = (net, c.uplink, c.downlink);
    }
    final last = _lastAt;
    final seconds = last == null
        ? 0.0
        : now.difference(last).inMilliseconds / 1000.0;
    for (final n in MergeNet.values) {
      final a = _acc[n]!
        ..active = active[n]!
        ..up += deltaUp[n]!
        ..down += deltaDown[n]!;
      // Первый снимок только засевает итог: скорость по нему не считается.
      if (seconds > 0) {
        a.rateUp = deltaUp[n]! / seconds;
        a.rateDown = deltaDown[n]! / seconds;
        if (a.rateDown > a.peakDown) a.peakDown = a.rateDown;
      }
    }
    _lastAt = now;
    _reconstructPeaks(conns, now);
  }

  /// Пик по истории соединений, которую помнит ядро (живые и закрытые за
  /// ~5 мин): скорость соединения — его байты приёма за время жизни, скорость
  /// сети в момент t — сумма скоростей соединений, открытых в t. Так пик
  /// загрузки виден и тогда, когда экран открыли после неё (замер по дельтам
  /// выше видит только время, пока экран открыт). Соединение короче секунды
  /// считается секундным: иначе мелкий запрос давал бы выброс.
  void _reconstructPeaks(Iterable<MeterConn> conns, DateTime now) {
    final nowMs = now.millisecondsSinceEpoch;
    final events = {for (final n in MergeNet.values) n: <(int, double)>[]};
    for (final c in conns) {
      final net = mergeNetOf(c.chains);
      if (net == null || c.createdAt <= 0 || c.downlink <= 0) continue;
      final end = c.closed && c.closedAt > 0 ? c.closedAt : nowMs;
      final lifeMs = end - c.createdAt < 1000 ? 1000 : end - c.createdAt;
      final rate = c.downlink * 1000.0 / lifeMs;
      events[net]!
        ..add((c.createdAt, rate))
        ..add((c.createdAt + lifeMs, -rate));
    }
    for (final n in MergeNet.values) {
      // Закрытие раньше открытия в тот же миллисекунд: соседние соединения
      // не складываются.
      final ev = events[n]!
        ..sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2.compareTo(b.$2));
      var sum = 0.0;
      var peak = 0.0;
      for (final (_, delta) in ev) {
        sum += delta;
        if (sum > peak) peak = sum;
      }
      final a = _acc[n]!;
      if (peak > a.peakDown) a.peakDown = peak;
    }
  }

  /// Состояние копий по сетям из дерева групп: член группы с суффиксом сети
  /// жив, если последняя проверка дала задержку.
  void updateGroups(Iterable<MeterMember> members) {
    final alive = {for (final n in MergeNet.values) n: 0};
    final total = {for (final n in MergeNet.values) n: 0};
    final best = {for (final n in MergeNet.values) n: 0};
    final counted = <String>{};
    for (final o in members) {
      final net = mergeNetOf([o.tag]);
      if (net == null || !counted.add(o.tag)) continue;
      total[net] = total[net]! + 1;
      if (o.delay > 0) {
        alive[net] = alive[net]! + 1;
        if (best[net] == 0 || o.delay < best[net]!) best[net] = o.delay;
      }
    }
    _health = {
      for (final n in MergeNet.values) n: (alive[n]!, total[n]!, best[n]!),
    };
  }

  MergeNetStats statsOf(MergeNet n) {
    final a = _acc[n]!;
    final h = _health[n];
    return MergeNetStats(
      active: a.active,
      total: a.total,
      up: a.up,
      down: a.down,
      rateUp: a.rateUp,
      rateDown: a.rateDown,
      peakDown: a.peakDown,
      alive: h?.$1 ?? 0,
      members: h?.$2 ?? 0,
      bestDelay: h?.$3 ?? 0,
    );
  }
}

class _Acc {
  int active = 0;
  int total = 0;
  int up = 0;
  int down = 0;
  double rateUp = 0;
  double rateDown = 0;
  double peakDown = 0;
}

/// Веса Wi-Fi : мобильная из собранного конфига: члены первого
/// балансировщика над копиями (`T@wifi`, повторы `T@wifi+2` и так же для
/// сотовой). `null` — балансировщиков нет или конфиг не читается.
(int, int)? mergeWeightsOf(Object? config) {
  if (config is! Map) return null;
  final outbounds = config['outbounds'];
  if (outbounds is! List) return null;
  for (final o in outbounds) {
    if (o is! Map || o['type'] != 'urltest') continue;
    final tag = o['tag'];
    final members = o['outbounds'];
    if (tag is! String || members is! List || members.isEmpty) continue;
    var wifi = 0;
    var cell = 0;
    for (final m in members) {
      if (m is! String) continue;
      if (m == '$tag$kNetworkMergeWifiSuffix' ||
          m.startsWith('$tag$kNetworkMergeWifiSuffix$kNetworkMergeWeightSep')) {
        wifi++;
      } else if (m == '$tag$kNetworkMergeCellularSuffix' ||
          m.startsWith(
            '$tag$kNetworkMergeCellularSuffix$kNetworkMergeWeightSep',
          )) {
        cell++;
      }
    }
    if (wifi > 0 && cell > 0 && wifi + cell == members.length) {
      return (wifi, cell);
    }
  }
  return null;
}
