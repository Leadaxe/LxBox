import 'package:flutter/material.dart';

import '../../../models/node_spec.dart';
import '../../../models/body_address.dart';
import '../../../services/l10n/locale_controller.dart';
import '../../../services/parser/uri_parsers.dart';
import '../../../widgets/banner_palette.dart';

/// Задача 821 — прокси по TLS (`proxy-https://`), а не голый HTTP.
bool _overTls(String link) {
  final node = parseUri(link);
  return node is HttpSpec && node.tls.enabled;
}

String _addAsProxyText(bool tls) => tls
    ? getLocalText.s("Add as HTTPS proxy")
    : getLocalText.s("Add as HTTP proxy");

/// Задача 821 — подсказка в строке подписки, которая не загрузилась, а её
/// адрес похож на HTTP(S)-прокси. Вид — как «Fix» у Handshake detour.
class ProxyHintRow extends StatelessWidget {
  const ProxyHintRow({super.key, required this.link, required this.onTap});

  /// Ссылка прокси ([SubscriptionEntry.proxyLink]).
  final String link;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = hintTextColor(context);
    final primary = Theme.of(context).colorScheme.primary;
    return Row(
      key: const ValueKey('entry-proxy-hint'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Icon(Icons.error_outline, size: 14, color: color),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(getLocalText.s("Is this a proxy, not a subscription?"),
                  style: TextStyle(fontSize: 12, color: color)),
              GestureDetector(
                key: const ValueKey('entry-add-as-proxy'),
                behavior: HitTestBehavior.opaque,
                onTap: onTap,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
                  child: Text(
                    _addAsProxyText(_overTls(link)),
                    style: TextStyle(
                      fontSize: 12,
                      color: primary,
                      decoration: TextDecoration.underline,
                      decorationStyle: TextDecorationStyle.dashed,
                      decorationColor: primary,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Задача 821 — окно «Add as HTTPS proxy». Ответ: `null` — отмена, иначе
/// «не проверять сертификат» (по умолчанию проверка включена).
/// [name] — имя, данное подписке; пусто — имя из ссылки.
Future<bool?> showAddAsProxyDialog(BuildContext context,
    {required String link, String name = '', bool certCheckFailed = false}) {
  final node = parseUri(link);
  if (node is! HttpSpec) return Future.value();
  final tls = node.tls.enabled;
  final given = name.trim();
  final title = given.isNotEmpty ? given : node.label;
  var skipCertCheck = false;
  return showDialog<bool>(
    context: context,
    builder: (ctx) {
      final muted = TextStyle(
          fontSize: 13, color: Theme.of(ctx).colorScheme.onSurfaceVariant);
      final hint = hintTextColor(ctx);
      return StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          scrollable: true,
          title: Text(_addAsProxyText(tls)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (title.isNotEmpty) ...[
                Text(title,
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
              ],
              Text(addressText(node.server, node.port), style: muted),
              if (node.username.isNotEmpty)
                Text(getLocalText.s("Username: %s", node.username),
                    style: muted),
              const SizedBox(height: 12),
              Text(
                  getLocalText
                      .s("Replaces the subscription entry in the list."),
                  style: muted),
              if (tls && certCheckFailed) ...[
                const SizedBox(height: 12),
                Row(
                  key: const ValueKey('add-as-proxy-cert-failed'),
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Icon(Icons.error_outline, size: 14, color: hint),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        getLocalText.s(
                            "The server certificate did not pass verification. While verification is on, this proxy will not connect."),
                        style: TextStyle(fontSize: 13, color: hint),
                      ),
                    ),
                  ],
                ),
              ],
              if (tls) ...[
                const SizedBox(height: 4),
                SwitchListTile(
                  key: const ValueKey('add-as-proxy-skip-cert'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(getLocalText.s("Do not verify the certificate"),
                      style: const TextStyle(fontSize: 14)),
                  subtitle: Text(
                    getLocalText.s(
                        "If turned on, someone on the network could pose as this proxy and see your username, password and unencrypted traffic."),
                    style: muted,
                  ),
                  value: skipCertCheck,
                  onChanged: (v) => setState(() => skipCertCheck = v),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(getLocalText.s("Cancel"))),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, skipCertCheck),
                child: Text(getLocalText.s("Add"))),
          ],
        ),
      );
    },
  );
}
