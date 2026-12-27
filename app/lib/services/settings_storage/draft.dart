part of '../settings_storage.dart';

/// Копия настроек, на которой правка из API или AI-чата выполняется до ответа
/// ядра. Код внутри [run] читает и пишет копию: на диск ничего не ложится,
/// настоящие настройки и окна её не видят. Принятая копия становится
/// настройками в [commit], непринятую достаточно забыть.
class SettingsDraft {
  SettingsDraft._(this._base, this._doc)
      : _dirty = SettingsStorage.configDirty,
        _dirtyVisible = SettingsStorage.configDirtyVisible,
        _generation = SettingsStorage.configDirtyGeneration;

  static const _zoneKey = #lxboxSettingsDraft;

  /// Копия, в зоне которой идёт код; `null` — настоящие настройки.
  static SettingsDraft? get _current {
    final d = Zone.current[_zoneKey];
    return d is SettingsDraft ? d : null;
  }

  static Future<SettingsDraft> open() async {
    final base = jsonEncode(await _load());
    return SettingsDraft._(base, _parse(base));
  }

  static Map<String, dynamic> _parse(String text) =>
      jsonDecode(text) as Map<String, dynamic>;

  /// Настройки, с которых снята копия.
  final String _base;
  Map<String, dynamic> _doc;
  bool _dirty;
  bool _dirtyVisible;
  int _generation;
  bool _changesConfig = false;
  bool _building = false;
  final List<void Function()> _after = [];
  final List<void Function()> _afterBuild = [];

  /// Правка поменяла то, из чего собирается конфиг.
  bool get changesConfig => _changesConfig;

  /// Та же копия ещё раз: пробовать на ней дальше, не портя эту.
  SettingsDraft fork() => SettingsDraft._(_base, _parse(jsonEncode(_doc)))
    .._dirty = _dirty
    .._dirtyVisible = _dirtyVisible
    .._generation = _generation
    .._changesConfig = _changesConfig
    .._after.addAll(_after);

  /// Копия настроек до правки.
  SettingsDraft before() => SettingsDraft._(_base, _parse(_base));

  Future<T> run<T>(Future<T> Function() body) =>
      runZoned(body, zoneValues: {_zoneKey: this});

  /// [run] для сборки конфига: её следы ([SettingsStorage.afterCommit])
  /// отделены от следов самой правки — нужны, только если сохранится и конфиг.
  Future<T> build<T>(Future<T> Function() body) async {
    _afterBuild.clear();
    _building = true;
    try {
      return await run(body);
    } finally {
      _building = false;
    }
  }

  /// Настройки те же, что были при снятии копии.
  bool get baseIsCurrent =>
      !SettingsStorage._writesHeld &&
      SettingsStorage._liveCache != null &&
      jsonEncode(SettingsStorage._liveCache) == _base;

  /// Сделать копию настройками. Без `await` внутри: между сверкой
  /// [baseIsCurrent] и заменой чужая запись не вклинится. На диск пишет
  /// вызывающий ([SettingsStorage.flushToDisk]).
  void commit({required bool withBuild}) {
    assert(baseIsCurrent, 'the settings changed under the draft');
    SettingsStorage._liveCache = _doc;
    if (_changesConfig) SettingsStorage.markConfigDirty();
    for (final f in [..._after, if (withBuild) ..._afterBuild]) {
      f();
    }
  }
}
