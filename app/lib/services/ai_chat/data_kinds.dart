/// Виды данных, на отправку которых человек соглашается карточкой.
enum AiDataKind {
  config,
  logs,
  apps,
  device,
  network;

  static AiDataKind? parse(Object? name) {
    for (final k in values) {
      if (k.name == name) return k;
    }
    return null;
  }
}

/// Какие виды данных несёт ответ вызова. [path] — без query. Всё, что не
/// названо, — настройки приложения.
Set<AiDataKind> aiDataKindsOf(String method, String path) {
  final s = [
    for (final x in path.split('/'))
      if (x.isNotEmpty) x,
  ];
  if (s.isEmpty) return const {AiDataKind.config};
  final second = s.length > 1 ? s[1] : '';
  return switch (s[0]) {
    'logs' || 'profiler' || 'files' => const {AiDataKind.logs},
    'diag' when second == 'dump' => const {
        AiDataKind.config,
        AiDataKind.logs,
        AiDataKind.device,
        AiDataKind.network,
      },
    'diag' => const {AiDataKind.logs},
    'device' => const {AiDataKind.device, AiDataKind.network},
    'wifi_history' => const {AiDataKind.network},
    'assistant' when second == 'apps' => const {AiDataKind.apps},
    _ => const {AiDataKind.config},
  };
}

/// Журналы приложения и ядра — уходят без замены ключей метками (сети Wi-Fi
/// заменяются и здесь).
bool aiIsLog(String path) =>
    path == '/logs' ||
    path.startsWith('/logs/') ||
    const {'/diag/applog', '/diag/logcat', '/diag/stderr'}.contains(path);
