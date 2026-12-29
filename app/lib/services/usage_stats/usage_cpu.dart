import 'usage_counters.dart';

/// Статистика использования — процессорное время (записи 960–962).
///
/// Копит его Android-сторона (`UsageCpu.kt`), каждый процесс своё: служба VPN —
/// под отметкой «жив», окно — в своём файле. Здесь оно сводится к средним за
/// полные сутки отчёта. Чего не хватает — записи нет, а не ноль.

const kUsageWindowCpuFile = 'cpu_ui';

/// Меньше — среднее за час ничего не говорит.
const kUsageScreenOffMin = Duration(hours: 2);
const kUsageWindowOpenMin = Duration(minutes: 5);

class _Cpu {
  /// Сутки начала счёта: они неполные.
  String? began;
  int cpu = 0, on = 0, onCpu = 0;
}

_Cpu _sum(String? text, Set<String> days) {
  final out = _Cpu();
  for (final line in (text ?? '').split('\n')) {
    final p = line.trim().split(' ');
    if (p[0] == 'b' && p.length == 2) out.began = p[1];
    if (p[0] != 'd' || p.length != 5 || !days.contains(p[1])) continue;
    final v = [for (final x in p.skip(2)) int.tryParse(x)];
    if (v.contains(null)) continue;
    out
      ..cpu += v[0]!
      ..on += v[1]!
      ..onCpu += v[2]!;
  }
  return out;
}

String _key(DateTime d) => '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// [service] — файл «жив», [window] — [kUsageWindowCpuFile]; [days] — сутки
/// отчёта. 960 и 962 — секунды процессора на час, 961 — минуты в сутки.
Map<int, num> usageCpuFeatures({
  required String? service,
  required String? window,
  required List<UsageDay> days,
}) {
  num perHour(_Cpu c) => c.onCpu * 3600 / c.on;

  // Счёт начинается со следующих суток после первой отметки окна: его
  // процесс собирает и сам отчёт, поэтому отметка у него есть всегда.
  final began = _sum(window, const {}).began;
  final full = {
    for (final d in days)
      if (began != null && _key(d.day).compareTo(began) > 0) _key(d.day),
  };
  if (full.isEmpty) return const {};
  final bg = _sum(service, full);
  final ui = _sum(window, full);
  return {
    if (bg.on >= kUsageScreenOffMin.inMilliseconds) 960: perHour(bg),
    // Туннель работал, а отметок службы нет — всего не сосчитать.
    if (bg.began != null || !days.any((d) => d.active))
      961: (bg.cpu + ui.cpu) / 60000 / full.length,
    if (ui.on >= kUsageWindowOpenMin.inMilliseconds) 962: perHour(ui),
  };
}
