// Вспомогательные функции для UI-классификации пользовательского ввода
// (SubscriptionsScreen paste / "Add servers" поток). Чистые функции без
// зависимостей на контроллеры/стораджи.

import 'dart:convert';

import '../../models/node_spec.dart';
import '../contract/registry.dart';
import '../parser/engine/section_loader.dart' show MapperSections;
import '../parser/mappers/uri_pipeline.dart' show pipelineSchemes;
import '../parser/uri_parsers.dart';

/// URL подписки — то, что приложение СКАЧИВАЕТ своим HTTP-клиентом.
///
/// §566 — это транспорт скачивания, а не схема узла: реестр такого набора не
/// объявляет (`source_kinds.json` опознаёт уже скачанное ТЕЛО), и страж
/// `engine_no_scheme_names_test` держит эти два литерала явным исключением.
/// Ссылки на узел с этими написаниями приходят своими схемами реестра
/// (`aliases` протокола), поэтому голые `http(s)://` заняты здесь.
bool isSubscriptionUrl(String input) {
  final t = input.trim();
  return t.startsWith('http://') || t.startsWith('https://');
}

/// Задача 821 — ссылка прокси [link] без проверки сертификата сервера.
String proxyLinkWithoutCertCheck(String link) {
  final hash = link.indexOf('#');
  final base = hash < 0 ? link : link.substring(0, hash);
  final name = hash < 0 ? '' : link.substring(hash);
  return '$base${base.contains('?') ? '&' : '?'}allowInsecure=1$name';
}

/// Имя параметра кода отказа, в котором едет адрес подписки (контракт
/// 1.1.176, MAPPER_ENGINE §2.1).
const kSubscriptionUrlParam = 'subscription_url';

/// Ссылка-УКАЗАТЕЛЬ на подписку: адрес, по которому её надо завести, либо
/// `null` — вход указателем не является.
///
/// Признак — не схема, а КОД ОТКАЗА: ссылка узлом не стала, и первый
/// параметр, объявленный кодом в реестре, назван [kSubscriptionUrlParam].
/// Принимает его сторона, которой источник ВСТАВИЛИ (буфер, QR, поле ввода);
/// в списке ссылок и в теле чужой подписки такая строка остаётся отказом.
String? subscriptionUrlOfLink(String input) {
  final t = input.trim();
  if (!isDirectLink(t)) return null;
  final verdict = XrayDropVerdict();
  NodeSpec? node;
  try {
    node = parseUri(t, dropped: verdict);
  } catch (_) {
    return null;
  }
  final reason = verdict.reason;
  if (node != null || reason == null) return null;
  final own = ContractRegistry.I.declaredParams(reason.code);
  if (own.isEmpty || own.first != kSubscriptionUrlParam) return null;
  final url = reason.params[kSubscriptionUrlParam]?.trim() ?? '';
  return isSubscriptionUrl(url) ? url : null;
}

/// §129 — файловая подписка. `url` = `file:<uuid>` (синтетический ключ, а не
/// путь): дискриминатор режима + ключ HttpCache. Источник нод — снапшот в кэше,
/// перечитывания файла между сессиями нет (см. spec 129).
bool isFileSubscription(String url) => url.startsWith('file:');

/// Ссылка на ОДИН узел — по набору схем, которые разбирает конвейер.
///
/// §480 W6 — список схем ОДИН на приложение ([pipelineSchemes]): раньше
/// здесь лежала вторая его копия, и она успела разъехаться с первой —
/// `naive+quic://` конвейер разбирал, а классификатор ввода не знал, и
/// вставка такой ссылки из буфера падала на «not a subscription URL, proxy
/// link, or JSON». Ровно тем же дефектом раньше были `socks4://` (§475) и
/// `naive+https://`/`masque://` (§268): каждый чинился правкой ЭТОЙ копии,
/// то есть по одной схеме за находку.
///
/// `http(s)://` в набор не входит: голые схемы заняты [isSubscriptionUrl],
/// который проверяется раньше в `addFromInput` (§222), а прокси-формы
/// приходят своими написаниями (`proxy-https://`).
///
/// §512 — набор берётся у РЕЕСТРА (`detect.scheme_in` секций `mappers.uri`):
/// написание, приехавшее контрактом, вставляется из буфера без правки кода.
/// `amneziawg://` (1.1.48) — первый такой случай.
bool isDirectLink(String input) {
  final t = input.trim();
  final sep = t.indexOf('://');
  if (sep <= 0) return false;
  return pipelineSchemes().contains(t.substring(0, sep).toLowerCase());
}

/// §480 W6 — вид источника по РЕЕСТРУ: `kind` ветки, опознавшей ввод, либо
/// `null` (реестра нет — запасной путь у каждого вызывающего свой).
///
/// Классификаторы ниже спрашивают реестр, а не считают признак заново:
/// «что это за документ» — один вопрос с одним ответом, и второй его
/// экземпляр в UI-слое разъехался бы с первым ровно как разъехался список
/// схем у [isDirectLink].
String? documentKindOf(String input) {
  final reg = MapperSections.I.documents;
  if (reg == null) return null;
  // Спрашивается ВИД, а не содержимое: оболочку снимать не нужно и нечем —
  // распаковщики живут у декодера тела. `matchAll` отвечает предикатами,
  // победитель — с меньшим `priority` (норма §2).
  final hits = reg.matchAll(input);
  if (hits.isEmpty) return reg.defaultSource?.kind;
  var best = hits.first;
  for (final s in hits) {
    if (s.priority < best.priority) best = s;
  }
  return best.kind;
}

/// Тип тела, в который переводит документ вида [kind]: секция его `mapper`
/// в реестре, если она ровно одна. `null` — реестра нет или типов несколько.
String? _bodyTypeOfKind(String kind) {
  final mapper = MapperSections.I.documents?.sourceByKind(kind)?.mapper;
  if (mapper == null) return null;
  final types = MapperSections.I.typesFor(mapper);
  return types.length == 1 ? types.single : null;
}

bool isWireGuardConfig(String input) {
  // Вид документа судит только реестр (`source_kinds.json`); без него ничего
  // не опознаётся, как и ссылки (§562, §566).
  return documentKindOf(input) == 'wireguard_conf';
}

/// Профиль OpenVPN (`.ovpn`, контракт 1.1.251) — вид судит реестр.
bool isOpenVpnProfile(String input) =>
    documentKindOf(input) == 'openvpn_profile';

/// §110 — ссылка-контейнер Amnezia (контейнерный экспорт Amnezia/awg2).
/// Не direct link: внутри не одноузловой URI, а base64-контейнер.
///
/// §566 — признак объявляет вид источника `amnezia_link` (`detect` в
/// `source_kinds.json`); литерального запасного префикса нет, как и у
/// диспетчера схем (§562): реестра нет — контейнера нет.
bool isAmneziaVpnLink(String input) =>
    documentKindOf(input) == 'amnezia_link';

/// §500 — метка в шапке шторки при отказе одиночного ввода: фрагмент ссылки
/// (`#tag`) или схема/тип входа.
String inputSourceLabel(String input) {
  final t = input.trim();
  final firstLine = t.split(RegExp(r'\r?\n')).first.trim();
  // Профиль — раньше ссылки: его первой строкой бывает комментарий с адресом
  // сайта провайдера.
  if (isOpenVpnProfile(t)) {
    return _bodyTypeOfKind(documentKindOf(t) ?? '') ?? 'input';
  }
  if (firstLine.contains('://')) {
    final uri = Uri.tryParse(firstLine);
    if (uri != null) {
      if (uri.fragment.isNotEmpty) return uri.fragment;
      if (uri.scheme.isNotEmpty) return uri.scheme;
    }
    final scheme = firstLine.split('://').first.toLowerCase();
    if (scheme.isNotEmpty) return scheme;
  }
  // §566 — род тела называет реестр (тип секции вида источника), а не
  // литерал: `.conf` переводится секцией `conf`.
  if (isWireGuardConfig(t)) {
    return _bodyTypeOfKind(documentKindOf(t) ?? '') ?? 'input';
  }
  if (firstLine.startsWith('{') || firstLine.startsWith('[')) {
    try {
      final decoded = jsonDecode(t);
      if (decoded is Map) {
        final type = decoded['type'] ?? decoded['protocol'];
        if (type is String && type.isNotEmpty) return type;
      }
    } on FormatException {
      // ignore
    }
    return 'json';
  }
  return 'input';
}
