import '../../models/body_address.dart';
import '../../models/node_spec.dart';
import '../../models/node_warning.dart';
import '../../services/l10n/count_label.dart';
import '../../services/parser/bare_proxy_url.dart';
import '../../services/l10n/locale_controller.dart';
import '../../services/lxbox_links.dart';
import '../../services/parser/body_decoder.dart';
import '../../services/parser/engine/section_loader.dart';
import '../../services/parser/parse_all.dart';
import '../../services/parser/pasted_links.dart';
import '../../services/subscription/input_helpers.dart';

/// Result of analyzing clipboard text before adding it as a server/sub.
class ClipboardAnalysis {
  ClipboardAnalysis({
    required this.type,
    required this.title,
    required this.subtitle,
    this.notImported = const [],
    this.dropped = const [],
  });
  final String type;
  final String title;
  final String subtitle;

  /// §561 / задача 570 — записи вставки, которые не станут узлами, с
  /// причиной (`dropped[]` того же разбора, что сделает импорт). Пусто —
  /// отбраковок нет. Диалог показывает счётчик и шторку причин.
  final List<NodeWarning> dropped;

  ClipboardAnalysis withDropped(List<NodeWarning> d) => d.isEmpty
      ? this
      : ClipboardAnalysis(
          type: type,
          title: title,
          subtitle: subtitle,
          notImported: notImported,
          dropped: d,
        );

  /// §368 §8 — секции конфига, которые мы не переносим (`route`, `dns`,
  /// `inbounds`). Только фактически присутствовавшие: в конфиге без `dns`
  /// упоминать `dns` незачем. Пусто — предупреждать не о чем.
  final List<String> notImported;
}

/// §368 — верхнеуровневые секции, которые импорт не переносит: наша модель
/// генерирует их сама из своих настроек (§6).
const _kIgnoredConfigSections = ['route', 'dns', 'inbounds'];

/// §561 / задача 570 — отбраковки сухого разбора вставки (тот же вход, что
/// у импорта). Сбой разбора — не отбраковка: пусто, дальше решает импорт.
List<NodeWarning> _droppedOf(DecodedBody decoded) {
  final dropped = <NodeWarning>[];
  try {
    final nodes = parseAll(decoded, dropped: dropped);
    // §585 — узел незнакомого типа импорт принимает своей записью
    // (`acceptsOwnUnknownType`); превью обязано сказать то же.
    if (nodes.isEmpty && acceptsOwnUnknownType(decoded) != null) {
      return const [];
    }
  } catch (_) {
    return const [];
  }
  return dropped;
}

/// Задача 819 — превью ссылки `lxbox://sub/` или `lxbox://node/`. Адрес
/// подписки показывается целиком: по нему человек решает, доверять ли ему.
/// Несколько серверов — строкой на каждый.
ClipboardAnalysis analyzeLxboxLink(LxboxLink link) {
  switch (link) {
    case LxboxSubLink(:final url, :final name):
      return ClipboardAnalysis(
        type: 'subscription',
        title: getLocalText.s("Subscription URL"),
        subtitle: name.isEmpty ? url : '$name\n$url',
      );
    case LxboxNodeLink(:final text):
      // Ссылка-указатель на подписку: скачиваться будет этот адрес.
      final pointer = subscriptionUrlOfLink(text);
      if (pointer != null) return analyzeLxboxLink(LxboxSubLink(pointer, ''));
      final analysis = analyzeClipboard(text);
      if (analysis.type != 'direct' || !text.trim().contains('\n')) {
        return analysis;
      }
      final dropped = <NodeWarning>[];
      final List<NodeSpec> nodes;
      try {
        nodes = parseAll(decode(text), dropped: dropped);
      } catch (_) {
        return analysis;
      }
      if (nodes.length < 2) return analysis;
      return ClipboardAnalysis(
        type: 'direct',
        title: getLocalText.plural("%d nodes", nodes.length),
        subtitle: [
          for (final n in nodes)
            [n.label, addressText(n.server, n.port)]
                .where((t) => t.isNotEmpty)
                .join(' — '),
        ].join('\n'),
      ).withDropped(dropped);
  }
}

/// Задача 819 — текст отказа ссылки на языке приложения. Литералы здесь, а не
/// в `lxbox_links.dart`: гейт словаря ищет ключи по вызовам `getLocalText`.
String lxboxLinkErrorText(String message) => switch (message) {
      kLxboxLinkDamaged => getLocalText.s("This link is empty or damaged"),
      kLxboxLinkNoAddress =>
        getLocalText.s("This link has no subscription address"),
      kLxboxLinkNodeIsSub => getLocalText
          .s("This link has a subscription address instead of a server"),
      kLxboxLinkTooLarge => getLocalText.s("This link is too large"),
      kLxboxLinkNotSupported =>
        getLocalText.s("This link is not supported by this app version"),
      _ => message,
    };

ClipboardAnalysis analyzeClipboard(String text) {
  // Задача 821 — список обычных `http(s)://`-прокси импорт добавит серверами.
  final proxies = proxyListOfBareUrls(text);
  if (proxies != null) return _proxyListAnalysis(proxies);
  // Контракт 1.1.176 — ссылка-указатель на подписку показывается подпиской:
  // импорт заведёт её по адресу из ссылки (`addFromInput`).
  text = subscriptionUrlOfLink(text) ?? text;
  if (isSubscriptionUrl(text)) {
    final uri = Uri.tryParse(text);
    return ClipboardAnalysis(
      type: 'subscription',
      title: getLocalText.s("Subscription URL"),
      subtitle: uri?.host ?? text,
    );
  }
  if (isWireGuardConfig(text)) {
    final lines = text.split('\n');
    final endpoint = lines
        .where((l) => l.trim().toLowerCase().startsWith('endpoint'))
        .map((l) => l.split('=').last.trim())
        .firstOrNull ?? '';
    return ClipboardAnalysis(
      type: 'wireguard_config',
      title: getLocalText.s("WireGuard config"),
      subtitle: endpoint.isNotEmpty ? endpoint : '[Interface] + [Peer]',
    );
  }
  // Профиль OpenVPN: адрес — из узла того же разбора, что сделает импорт;
  // отказ (внешний файл, TAP, одноразовый код…) — в причинах отбраковки.
  if (isOpenVpnProfile(text)) {
    final dropped = <NodeWarning>[];
    final nodes = parseAll(decode(text), dropped: dropped);
    final first = nodes.isEmpty ? null : nodes.first;
    return ClipboardAnalysis(
      type: 'openvpn_profile',
      title: getLocalText.s("OpenVPN profile"),
      subtitle: first == null ? '' : addressText(first.server, first.port),
    ).withDropped(dropped);
  }
  // §110 — Amnezia vpn://: декодим сразу, чтобы показать endpoint и число
  // контейнеров. Битая ссылка → unknown (юзер увидит стандартный диалог).
  if (isAmneziaVpnLink(text)) {
    final decoded = decode(text);
    if (decoded is AmneziaConfig) {
      final endpoint = decoded.iniTexts.first
          .split('\n')
          .where((l) => l.trim().toLowerCase().startsWith('endpoint'))
          .map((l) => l.split('=').last.trim())
          .firstOrNull ?? '';
      final n = decoded.iniTexts.length;
      return ClipboardAnalysis(
        type: 'amnezia_vpn',
        title: getLocalText.s("Amnezia VPN config"),
        subtitle: '${endpoint.isNotEmpty ? endpoint : "WG/AWG"}'
            '${n > 1 ? " × $n" : ""}',
      );
    }
    return ClipboardAnalysis(type: 'unknown', title: getLocalText.s("Unknown"), subtitle: '');
  }
  if (isDirectLink(text)) {
    final uri = Uri.tryParse(text);
    final scheme = text.split('://').first.toUpperCase();
    final label = uri?.fragment ?? '';
    final server = uri == null ? '' : addressText(uri.host, uri.port);
    return ClipboardAnalysis(
      type: 'direct',
      title: getLocalText.s("%s link", scheme),
      subtitle: [label, server].where((t) => t.isNotEmpty).join('\n'),
    ).withDropped(_droppedOf(decode(text)));
  }

  // §368 §7.2 — JSON-формы: превью читает ТОТ ЖЕ результат, что и импорт.
  // Раньше здесь была своя эвристика (`startsWith('{') && contains('"type"')`),
  // третья по счёту, и она разошлась с гейтом контроллера: превью обещало
  // «Outbound JSON» там, где импорт отказывал.
  // §585/§741 — комментарии `//`, `/* */`, `#` снимает сам `decode`, как у
  // импорта (`addFromInput`).
  // Ссылки на серверы, которых в тексте нет, импорт уберёт: о них превью молчит.
  text = resolvePastedLinks(text).preview;
  final decoded = decode(text);
  if (decoded is JsonConfig) {
    final analysis = _analyzeJson(decoded);
    if (analysis != null) return analysis.withDropped(_droppedOf(decoded));
  }

  // Контракт 1.1.176 / 1.1.211 — документ, который распаковщик печатает
  // ссылками контейнера (объект подписки `container_link`, записи
  // `label_records`): превью — как у ссылки той же схемы, по числу ссылок.
  final printed = _containerAnalysis(text, decoded);
  if (printed != null) return printed;

  return ClipboardAnalysis(type: 'unknown', title: getLocalText.s("Unknown"), subtitle: '');
}

/// Превью списка прокси: сколько серверов и первый из них — список бывает на
/// сотни строк, а окно не прокручивается.
ClipboardAnalysis _proxyListAnalysis(String links) {
  final dropped = <NodeWarning>[];
  final nodes = parseAll(decode(links), dropped: dropped);
  final first = nodes.isEmpty ? null : nodes.first;
  final subtitle = first == null
      ? ''
      : [first.label, addressText(first.server, first.port)]
          .where((t) => t.isNotEmpty)
          .join('\n');
  return ClipboardAnalysis(
    type: 'direct',
    title: countLabel(nodes.length,
        getLocalText.plural("%d nodes", nodes.length), getLocalText.s("1 node")),
    subtitle: nodes.length > 1 ? '$subtitle …' : subtitle,
  ).withDropped(dropped);
}

/// Вид [text] объявляет контейнер (`container.scheme`) — превью ссылки этой
/// схемы: первая ссылка, у нескольких — `× N`; записи без ссылки — в
/// отбраковках. `null` — вид не такой.
ClipboardAnalysis? _containerAnalysis(String text, DecodedBody decoded) {
  if (decoded is! UriLines) return null;
  final kind = documentKindOf(text);
  final source = kind == null
      ? null
      : MapperSections.I.documents?.sourceByKind(kind);
  final scheme = source?.container?['scheme'];
  if (scheme is! String) return null;
  // Подпись — как у ссылки (`имя` / `сервер:порт`), но из разобранного узла:
  // у ссылки контейнера адрес лежит в пейлоаде, а не в URI.
  final dropped = <NodeWarning>[];
  List<NodeSpec> nodes;
  try {
    nodes = parseAll(decoded, dropped: dropped);
  } catch (_) {
    nodes = const [];
  }
  final first = nodes.isEmpty ? null : nodes.first;
  final n = nodes.length;
  final subtitle = first == null
      ? ''
      : [first.label, addressText(first.server, first.port)]
          .where((t) => t.isNotEmpty)
          .join('\n');
  return ClipboardAnalysis(
    type: 'direct',
    title: getLocalText.s("%s link", scheme.toUpperCase()),
    subtitle: '$subtitle${n > 1 ? " × $n" : ""}',
  ).withDropped(dropped);
}

/// §368 §7.2 — превью JSON-формы. Счётчики берём сухим прогоном парсера, а не
/// повторной эвристикой: то, что показано, и есть то, что приедет.
ClipboardAnalysis? _analyzeJson(JsonConfig j) {
  // §483 — вид источника берётся у ветки, которой документ опознан: превью
  // и импорт читают ОДИН ответ движка, а не два имени одной формы.
  switch (j.source.kind) {
    case SourceKind.singboxOutbound:
      final map = j.value is Map<String, dynamic>
          ? j.value as Map<String, dynamic>
          : const <String, dynamic>{};
      final type = map['type']?.toString() ?? 'unknown';
      final tag = map['tag']?.toString() ?? '';
      return ClipboardAnalysis(
        type: 'json_outbound',
        title: getLocalText.s("Outbound JSON"),
        subtitle: '$type${tag.isNotEmpty ? " — $tag" : ""}',
      );

    case SourceKind.singboxOutboundArray:
      final list = j.value is List ? j.value as List : const [];
      final types = list
          .whereType<Map<String, dynamic>>()
          .map((o) => o['type']?.toString() ?? '?')
          .toList();
      return ClipboardAnalysis(
        type: 'json_outbound',
        title: getLocalText.s("Outbound JSON"),
        subtitle: getLocalText.plural(
            "%1\$d outbounds (%2\$s)", list.length, types.join(" + ")),
      );

    case SourceKind.singboxConfig:
    case SourceKind.singboxConfigArray:
      final configs = j.source.kind == SourceKind.singboxConfig
          ? [
              if (j.value is Map<String, dynamic>)
                j.value as Map<String, dynamic>,
            ]
          : (j.value is List ? j.value as List : const [])
              .whereType<Map<String, dynamic>>()
              .toList();
      final nodes = parseAll(j);
      final groups = nodes.where((n) => n.isGroup).length;
      final chained = nodes.where((n) => n.chained != null).length;

      final ignored = <String>[
        for (final s in _kIgnoredConfigSections)
          if (configs.any((c) => c.containsKey(s))) s,
      ];

      return ClipboardAnalysis(
        type: 'singbox_config',
        title: getLocalText.s("sing-box config"),
        subtitle: [
          countLabel(
              nodes.length - groups,
              getLocalText.plural("%d nodes", nodes.length - groups),
              getLocalText.s("1 node")),
          if (groups > 0) getLocalText.plural("%d groups", groups),
          if (chained > 0) getLocalText.plural("%d chained", chained),
        ].join(' · '),
        notImported: ignored,
      );

    // §480 Д-3 — документ Xray бывает и объектом (одиночный outbound,
    // полный конфиг), а не только массивом конфигов. Счёт по `value` как
    // по списку дал бы таким формам «0 elements»: пересчитываем по
    // разобранным узлам, как это делает ветка sing-box выше.
    case SourceKind.xrayConfigArray:
    case SourceKind.xrayConfig:
    case SourceKind.xrayOutbound:
    case SourceKind.xrayOutboundArray:
      final list = j.value is List ? j.value as List : const [];
      final count = list.isNotEmpty ? list.length : parseAll(j).length;
      return ClipboardAnalysis(
        type: 'json_outbound',
        title: getLocalText.s("Xray config"),
        subtitle: getLocalText.plural("%d elements", count),
      );

    // Clash, нераспознанный JSON и вид, о котором код не знает: превью не
    // обещает того, чего импорт не сделает — дальше стандартный диалог.
    default:
      return null;
  }
}
