import '../vpn/cc_channel.dart';
import 'l10n/get_local_text.dart';
import 'l10n/locale_controller.dart';

/// §795 (ядро SPEC 168 §6.1) — подписи состояния проверки авто-группы на
/// экране узла: «Last check», «Next check», штрафы участника.
///
/// Чистые функции: `now` — unix-секунды по часам устройства, время ядра —
/// [CcGroupCheckStatus]. Локализатор [t] инъектируется для тестов.

/// Срок, после которого просроченная проверка читается как простой группы:
/// ядро останавливает таймер группы без трафика (`idle_timeout`) и признака
/// этого не отдаёт.
const int kGroupCheckOverdueSeconds = 30;

/// С какого числа штрафов узел плохой (SPEC 168 §2).
const int kBadNodePenalties = 3;

/// Состояние проверки группы для строк «Last check» / «Next check». В hold
/// время проверки — позднее из `last_check_time` и `urlTestTime` выбранного
/// узла. С lx.52 ядро само двигает `last_check_time` на плановой проверке
/// удерживаемого узла, и правило ничего не меняет; на lx.51 эта проверка была
/// видна лишь в `urlTestTime` узла.
CcGroupCheckStatus? groupCheckStatus(CcGroup? g) {
  final s = g?.status;
  if (g == null || s == null || !s.hold) return s;
  var last = s.lastCheckTime;
  for (final o in g.items) {
    if (o.tag == g.selected && o.urlTestTime > last) last = o.urlTestTime;
  }
  return last == s.lastCheckTime ? s : s.withLastCheckTime(last);
}

/// «Last check»: «Never» до первой проверки; «just now» до 5 с; «N s ago» до
/// минуты; дальше «N min ago» / «Nh ago». Время в будущем (часы ядра впереди)
/// — «just now».
String lastCheckText(int now, CcGroupCheckStatus s, {GetLocalText? t}) {
  final loc = t ?? getLocalText;
  if (s.lastCheckTime <= 0) return loc.s("Never");
  final ago = now - s.lastCheckTime;
  if (ago < 5) return loc.s("just now");
  if (ago < 60) return loc.plural("%d s ago", ago);
  if (ago < 3600) return loc.plural("%d min ago", ago ~/ 60);
  return loc.plural("%dh ago", ago ~/ 3600);
}

/// «Next check»: `null` — строку не показывать (проверки ещё не было и она
/// не идёт). Идёт проверка — «Checking…» с пометкой forced / urgent switch;
/// срок впереди — «in N s» / «in N min»; срок прошёл больше
/// [kGroupCheckOverdueSeconds] назад — отсчёт до следующего тика (ядро
/// пропускает тик сразу после внеплановой проверки); и он прошёл больше
/// [kGroupCheckOverdueSeconds] назад — «Paused, group idle»; иначе «in 0 s».
String? nextCheckText(int now, CcGroupCheckStatus s, {GetLocalText? t}) {
  final loc = t ?? getLocalText;
  if (s.checkRunning) {
    if (s.checkUrgent) return loc.s("Checking… · urgent switch");
    if (s.checkForced) return loc.s("Checking… · forced");
    return loc.s("Checking…");
  }
  if (s.lastCheckTime <= 0) return null;
  var left = s.lastCheckTime + s.intervalSeconds - now;
  if (left < -kGroupCheckOverdueSeconds) {
    // Тик таймера, пришедший слишком скоро после прошлой проверки (срочное
    // переключение между тиками), ядро пропускает: следующая проверка — на
    // интервал позже. Один пропуск — ещё не простой группы.
    left += s.intervalSeconds;
    if (left < -kGroupCheckOverdueSeconds) return loc.s("Paused, group idle");
  }
  final secs = left < 0 ? 0 : left;
  if (secs < 60) return loc.plural("in %d s", secs);
  // округление вверх: «in 1 min» до последней секунды минуты, не «in 0 min»
  return loc.plural("in %d min", (secs + 59) ~/ 60);
}

/// Штрафы участника: `null` при 0; «1 penalty» / «N penalties»; с
/// [kBadNodePenalties] — «⚠ » перед числом.
String? penaltiesText(int penalties, {GetLocalText? t}) {
  final loc = t ?? getLocalText;
  if (penalties <= 0) return null;
  final text = penalties == 1
      ? loc.s("1 penalty")
      : loc.plural("%d penalties", penalties);
  return penalties >= kBadNodePenalties ? '⚠ $text' : text;
}

/// Замер ядра устарел: старше двух интервалов (в hold мерится только
/// удерживаемый узел). Без времени замера — не устарел (его нет).
bool isStaleTest(int now, int urlTestTime, int intervalSeconds) =>
    urlTestTime > 0 &&
    intervalSeconds > 0 &&
    now - urlTestTime > 2 * intervalSeconds;
