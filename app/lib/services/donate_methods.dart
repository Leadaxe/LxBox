import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;

import '../vpn/box_vpn_client.dart';
import 'app_log.dart';
import 'l10n/locale_controller.dart';
import 'settings_storage.dart';
import 'subscription/user_agent.dart';

/// §362 — способы поддержки проекта. До этого адреса кошельков были вшиты в
/// разметку донат-попапа (About): добавить сеть значило править виджет и
/// выпускать релиз.
///
/// Источник — `app/assets/donate.json`, единственный (§423, как лента §422):
/// он бандлится в APK и он же раздаётся через raw.githubusercontent.com —
/// адреса правятся без релиза. Порядок: сеть → кэш последнего удачного
/// ответа (`donate_cache_json`) → bundled-копия (первый запуск офлайн).
/// Загрузка ленивая, кэш на процесс. Гейта `auto_check_updates` здесь нет:
/// запрос идёт только по явному действию пользователя (About → Support),
/// фоновых обращений нет.
@immutable
class DonateMethod {
  const DonateMethod({
    required this.id,
    required this.kind,
    required this.title,
    required this.url,
    this.address,
    this.note,
    this.noteRu,
  });

  final String id;

  /// `crypto` — адрес + копирование + кнопка оплаты; `link` — кнопка-ссылка.
  final String kind;

  /// Название сети/бренда — НЕ переводится (l10n-exempt by design).
  final String title;

  /// Deeplink кошелька (crypto) либо адрес страницы (link).
  final String url;

  /// Адрес кошелька — только у `crypto`.
  final String? address;

  /// Необязательная поясняющая строка.
  final String? note;

  /// Она же для русского интерфейса (`note_ru`); нет — показывается [note].
  final String? noteRu;

  String? noteFor(String tag) =>
      tag == 'ru' && (noteRu?.isNotEmpty ?? false) ? noteRu : note;

  bool get isCrypto => kind == 'crypto';

  static DonateMethod? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'] as String? ?? '';
    final title = raw['title'] as String? ?? '';
    final url = raw['url'] as String? ?? '';
    if (id.isEmpty || title.isEmpty || url.isEmpty) return null;
    final kind = raw['kind'] as String? ?? 'link';
    final address = raw['address'] as String?;
    // crypto без адреса нечего показывать — отбрасываем (битая запись).
    if (kind == 'crypto' && (address == null || address.isEmpty)) return null;
    return DonateMethod(
      id: id,
      kind: kind,
      title: title,
      url: url,
      address: address,
      note: raw['note'] as String?,
      noteRu: switch (raw['note_ru']) { final String s => s, _ => null },
    );
  }
}

/// Способы для всех и те, что добавляются тем, кто читает по-русски.
typedef _Methods = ({List<DonateMethod> all, List<DonateMethod> ru});

class DonateMethods {
  DonateMethods._();
  static final DonateMethods I = DonateMethods._();

  static const _asset = 'assets/donate.json';
  static const _url = String.fromEnvironment(
    'LXBOX_DONATE_URL',
    defaultValue:
        'https://raw.githubusercontent.com/Leadaxe/LxBox/main/app/assets/donate.json',
  );
  static const _httpTimeout = Duration(seconds: 10);
  static const _cacheKey = 'donate_cache_json';

  /// Test seam (паттерн §101 httpClientForTesting).
  @visibleForTesting
  http.Client? httpClientForTesting;

  _Methods? _cache;

  /// Языки телефона для тестов.
  @visibleForTesting
  Future<List<String>> Function()? phoneLanguagesForTesting;

  /// Порядок как в файле; первыми идут рублёвые способы (`methods_ru`, решения
  /// владельца 24 и 27.12.2026), если приложение на русском или русский есть
  /// среди языков телефона. Страну приложение не определяет. Повторный вызов
  /// отдаёт кэш процесса.
  Future<List<DonateMethod>> load() async {
    final m = await _load();
    return await _russian() ? [...m.ru, ...m.all] : m.all;
  }

  Future<bool> _russian() async {
    if (LocaleController.I.effectiveTag == 'ru') return true;
    try {
      final read = phoneLanguagesForTesting ?? BoxVpnClient().getPhoneLanguages;
      return (await read()).contains('ru');
    } catch (_) {
      return false; // канал не ответил: решает язык приложения
    }
  }

  Future<_Methods> _load() async {
    final cached = _cache;
    if (cached != null) return cached;
    // §221 — закрываем самосозданный клиент (owned), иначе течёт на каждый показ.
    final owned = httpClientForTesting == null;
    final client = httpClientForTesting ?? http.Client();
    try {
      final resp = await client
          .get(Uri.parse(_url), headers: {'User-Agent': resolveAppUserAgent()})
          .timeout(_httpTimeout);
      if (resp.statusCode == 200) {
        final parsed = _parse(resp.body);
        if (parsed.all.isNotEmpty) {
          await SettingsStorage.setVar(_cacheKey, resp.body);
          return _cache = parsed;
        }
      }
    } catch (e) {
      AppLog.I.debug('DonateMethods: fetch failed ($e) — trying cache');
    } finally {
      if (owned) client.close();
    }
    final cachedRaw = await SettingsStorage.getVar(_cacheKey, '');
    if (cachedRaw.isNotEmpty) {
      final parsed = _parse(cachedRaw);
      if (parsed.all.isNotEmpty) return _cache = parsed;
    }
    // Первый запуск без сети — bundled-копия (адреса на момент сборки: хуже
    // свежих, но лучше пустого попапа).
    try {
      return _cache = _parse(await rootBundle.loadString(_asset));
    } catch (e) {
      AppLog.I.debug('DonateMethods: bundled asset failed ($e)');
      return _cache = _none;
    }
  }

  static const _Methods _none = (all: [], ru: []);

  /// `methods_ru` — отдельным ключом: вышедшие версии показывают всё из
  /// `methods`, а этого ключа не знают.
  static _Methods _parse(String body) {
    try {
      final raw = jsonDecode(body);
      if (raw is! Map) return _none;
      List<DonateMethod> of(String key) => [
            if (raw[key] case final List<Object?> l)
              for (final m in l) ?DonateMethod.fromJson(m),
          ];
      return (all: of('methods'), ru: of('methods_ru'));
    } catch (_) {
      return _none;
    }
  }

  @visibleForTesting
  void resetCacheForTesting() => _cache = null;
}
