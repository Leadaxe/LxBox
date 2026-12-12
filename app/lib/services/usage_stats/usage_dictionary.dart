import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

/// Статистика использования — словарь номеров продукта (`p: m`, L×Box).
///
/// Источник правды — `assets/usage_stats/dictionary.m.json`; таблицы в
/// `docs/spec/features/034-USAGE_STATISTICS/FUNCTIONS/dictionary*.md`
/// пересобираются из него (`tool/usage_stats/dictionary_tables.dart`).
/// Номер даётся один раз и навсегда; убранная запись остаётся с `retired`.

const kUsageDictionaryAsset = 'assets/usage_stats/dictionary.m.json';

enum UsageEntryType { flag, choice, bucket, rate, share, level }

/// Откуда берётся значение записи.
enum UsageEntrySource {
  /// Из сохранённых настроек — считается при сборке отчёта.
  settings,

  /// Новый счётчик в коде.
  counter,
}

/// Записи `counter`, которые приложение не считает, — с причиной. Тест-гард
/// словаря (`usage_counters_guard_test.dart`) требует у каждой записи
/// `counter` место счёта в коде либо строку здесь.
const kUsageNotCounted = <int, String>{
  1000: 'VPN start failed: no network — the app has no check of the network '
      'before a start and the core start does not report it as a separate '
      'cause; such failures fall into "core refused" or "other"',
  1001: 'see 1000',
  1002: 'see 1000',
};

class UsageValue {
  const UsageValue(this.code, this.label);

  final int code;

  /// Подпись для экрана «See what is sent» (английская).
  final String label;
}

class UsageEntry {
  const UsageEntry({
    required this.number,
    required this.name,
    required this.type,
    required this.values,
    required this.defaultValue,
    required this.send,
    required this.source,
    required this.queue,
    required this.since,
    required this.planned,
    required this.retired,
    required this.key,
    required this.settings,
    required this.step,
    required this.max,
  });

  final int number;
  final String name;
  final UsageEntryType type;

  /// Коды вариантов (`flag`, `choice`, `level`) или нижние границы корзин
  /// (`bucket`), по возрастанию кода.
  final List<UsageValue> values;

  /// Умолчание; `null` — умолчания нет, запись уходит всегда, один раз или
  /// только когда значение достоверно прочитано ([send]).
  final num? defaultValue;

  /// `always` / `once` / `when_read` для записи без умолчания.
  final String? send;
  final UsageEntrySource source;
  final int queue;

  /// Версия, в которой номер появился; `later` — вторая очередь.
  final String since;
  final bool planned;
  final bool retired;

  /// Машинный ключ записи: `preset_id`, ключ условия правила, тип узла.
  final String? key;

  /// Переменные группы для записей `level`.
  final List<String> settings;

  /// Шаг корзин после последней границы ([values]) и верхняя граница
  /// значения (корзина «всего серверов», `rate`).
  final int? step;
  final num? max;

  bool get hasDefault => defaultValue != null;
}

class UsageDictionary {
  UsageDictionary._(this.product, this.format, this.entries)
      : _byNumber = {for (final e in entries) e.number: e};

  /// Буква продукта: `m` — L×Box, `d` — лаунчер.
  final String product;
  final int format;
  final List<UsageEntry> entries;
  final Map<int, UsageEntry> _byNumber;

  UsageEntry? operator [](int number) => _byNumber[number];

  static UsageDictionary? _cached;

  static Future<UsageDictionary> load() async =>
      _cached ??= parse(await rootBundle.loadString(kUsageDictionaryAsset));

  static UsageDictionary parse(String text) {
    final root = jsonDecode(text) as Map<String, dynamic>;
    final entries = <UsageEntry>[
      for (final raw in (root['entries'] as List).cast<Map<String, dynamic>>())
        UsageEntry(
          number: raw['n'] as int,
          name: raw['name'] as String,
          type: UsageEntryType.values.byName(raw['type'] as String),
          values: [
            for (final v in (raw['values'] as List? ?? const [])
                .cast<Map<String, dynamic>>())
              UsageValue(v['v'] as int, v['label'] as String),
          ],
          defaultValue: raw['default'] as num?,
          send: raw['send'] as String?,
          source: UsageEntrySource.values.byName(raw['source'] as String),
          queue: raw['queue'] as int,
          since: raw['since'] as String,
          planned: raw['planned'] == true,
          retired: raw['retired'] == true,
          key: raw['key'] as String?,
          settings: (raw['settings'] as List? ?? const []).cast<String>(),
          step: raw['step'] as int?,
          max: raw['max'] as num?,
        ),
    ];
    return UsageDictionary._(
      root['p'] as String,
      root['format'] as int,
      entries,
    );
  }

  /// Записи с машинным ключом [key] (пресеты, условия, протоколы).
  UsageEntry? byKey(int from, int to, String key) {
    for (final e in entries) {
      if (e.number >= from && e.number <= to && e.key == key) return e;
    }
    return null;
  }
}
