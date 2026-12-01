import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

/// §774 — готовая цель диагностики: подпись и адрес. Для URL check адрес —
/// URL, для STUN — `host:port`.
///
/// Тело ответа приложение НЕ интерпретирует (kernel SPEC 058 §5 отдаёт парсинг
/// клиенту, а мы сознательно не парсим вовсе): пользователь читает сырой ответ.
/// Поэтому в модели нет ни парсера, ни схемы полей — только адрес и подпись.
class DiagnosticTarget {
  const DiagnosticTarget({
    required this.label,
    required this.value,
    this.headers = const [],
  });

  /// Подпись в выпадающем списке — имя сервиса; через `getLocalText.s`, но
  /// перевода не получает.
  final String label;

  final String value;

  /// Заголовки запроса записи URL check (необязательное поле `headers`
  /// ассета) парами `[name, value]`, по имени. Сервис без них отвечает
  /// заглушкой (Яндекс без `Origin` — `127.0.0.1`).
  final List<List<String>> headers;
}

/// §774 — готовые цели диагностики из `assets/diagnostics_targets.json`.
///
/// Файл — копия файла лаунчера (`core/services/assets/diagnostics_targets.json`)
/// байт в байт: ключи `url_checks` (`label`, `url`) и `stun_servers` (`label`,
/// `address`). Порядок в файле — порядок в списке.
///
/// `cdn-cgi/trace` идёт первым: без ключа, читаемые `key=value` построчно,
/// и это единственный источник строки `warp=` (включён ли WARP на самом деле).
/// `ip2location.io` без API-ключа жёстко лимитирован; его 429 — обычный
/// результат со статусом, а не признак нерабочего узла.
class DiagnosticTargets {
  const DiagnosticTargets({
    required this.urlChecks,
    required this.stunServers,
    this.networkQualityConfigs = const [],
  });

  static const assetPath = 'assets/diagnostics_targets.json';

  final List<DiagnosticTarget> urlChecks;
  final List<DiagnosticTarget> stunServers;

  /// §778 — конфиги теста качества сети (`network_quality_configs`, `label`,
  /// `url`); первая запись — по умолчанию.
  final List<DiagnosticTarget> networkQualityConfigs;

  static DiagnosticTargets? _cached;
  static Future<DiagnosticTargets>? _loading;

  /// Прочитанный файл; `null`, пока [load] не завершился.
  static DiagnosticTargets? get cached => _cached;

  /// Файл, прочитанный один раз на процесс.
  static Future<DiagnosticTargets> load() {
    final c = _cached;
    if (c != null) return Future.value(c);
    return _loading ??= rootBundle.loadString(assetPath).then((raw) {
      final t = parse(raw);
      _cached = t;
      return t;
    });
  }

  /// Разбор файла. Пустой список или пункт без подписи/адреса — ошибка: файл
  /// бандлится с приложением, битым он может быть только по вине сборки.
  static DiagnosticTargets parse(String raw) {
    final m = jsonDecode(raw) as Map<String, dynamic>;
    List<DiagnosticTarget> list(String key, String valueKey,
        {bool required = true}) {
      final items = (m[key] as List? ?? const [])
          .cast<Map<String, dynamic>>()
          .map((e) => DiagnosticTarget(
                label: (e['label'] as String? ?? '').trim(),
                value: (e[valueKey] as String? ?? '').trim(),
                headers: _sortedHeaders(e['headers']),
              ))
          .toList();
      if ((required && items.isEmpty) ||
          items.any((e) => e.label.isEmpty || e.value.isEmpty)) {
        throw FormatException('$assetPath: bad "$key"');
      }
      return List.unmodifiable(items);
    }

    return DiagnosticTargets(
      urlChecks: list('url_checks', 'url'),
      stunServers: list('stun_servers', 'address'),
      // §778 — ключ новее остальных: без него — пустой список, конфиг
      // по умолчанию — kDefaultNetworkQualityConfig.
      networkQualityConfigs:
          list('network_quality_configs', 'url', required: false),
    );
  }
}

List<List<String>> _sortedHeaders(Object? raw) {
  if (raw is! Map) return const [];
  final names = raw.keys.whereType<String>().toList()..sort();
  return List.unmodifiable([
    for (final k in names)
      if (raw[k] is String) List<String>.unmodifiable([k, raw[k] as String]),
  ]);
}

/// §774 — заголовки из поля Headers: строка «Имя: значение», пустые строки
/// пропускаются; строка без двоеточия или без имени — `null` (ошибка ввода).
/// Порядок — как в поле. Как `parseRequestHeaders` у лаунчера.
List<List<String>>? parseRequestHeaders(String text) {
  final out = <List<String>>[];
  for (final raw in text.split('\n')) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    final i = line.indexOf(':');
    if (i <= 0) return null;
    final name = line.substring(0, i).trim();
    if (name.isEmpty) return null;
    out.add([name, line.substring(i + 1).trim()]);
  }
  return out;
}

/// §774 — заголовки в текст поля Headers, по строке «Имя: значение».
String formatRequestHeaders(List<List<String>> headers) =>
    [for (final h in headers) '${h[0]}: ${h[1]}'].join('\n');

/// Адрес, с которым блок Check открывается, пока файл ещё не прочитан, —
/// первый `url_checks` файла (сверяет тест ассета).
const kDefaultUrlCheck = 'https://1.1.1.1/cdn-cgi/trace';
