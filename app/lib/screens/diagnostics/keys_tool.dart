import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/diagnostics/key_tools.dart';
import '../../services/l10n/locale_controller.dart';
import '../../widgets/blocks.dart';
import '../../widgets/safe_bottom.dart';
import 'tool_parts.dart';

TextStyle _mono(BuildContext context) =>
    Theme.of(context).textTheme.bodyMedium!.copyWith(fontFamily: 'monospace');

/// Задача 822 — новая пара WireGuard и открытый ключ по закрытому. Ничего не
/// сохраняется.
class WireguardKeysTool extends StatefulWidget {
  const WireguardKeysTool({super.key});

  @override
  State<WireguardKeysTool> createState() => _WireguardKeysToolState();
}

class _WireguardKeysToolState extends State<WireguardKeysTool> {
  final _private = TextEditingController();
  WireguardKeys? _pair;
  bool _shown = false;
  String? _public;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_new());
  }

  @override
  void dispose() {
    _private.dispose();
    super.dispose();
  }

  Future<void> _new() async {
    final k = await newWireguardKeys();
    if (mounted) {
      setState(() {
        _pair = k;
        _shown = false;
      });
    }
  }

  Future<void> _count(String text) async {
    String? public;
    String? error;
    if (text.trim().isNotEmpty) {
      try {
        public = await wireguardPublicKey(text);
      } on InvalidPrivateKey {
        error = getLocalText.s("A private key is 32 bytes in base64, 44 characters.");
      }
    }
    if (!mounted || _private.text != text) return;
    setState(() {
      _public = public;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final k = _pair;
    final mono = _mono(context);
    return ListView(
      padding: const EdgeInsets.only(bottom: 16).withSafeBottom(context),
      children: [
        BlockTitle(getLocalText.s("New pair")),
        if (k != null)
          Block(children: [
            BlockRow(
              title: getLocalText.s("Private key"),
              details: Text(_shown ? k.privateKey : '•' * 16, style: mono),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(
                  tooltip: _shown
                      ? getLocalText.s("Hide")
                      : getLocalText.s("Show"),
                  icon: Icon(
                      _shown
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      size: 20),
                  onPressed: () => setState(() => _shown = !_shown),
                ),
                CopyButton(k.privateKey),
              ]),
            ),
            BlockRow(
              title: getLocalText.s("Public key"),
              details: Text(k.publicKey, style: mono),
              trailing: CopyButton(k.publicKey),
            ),
          ]),
        BlockMainButton(label: getLocalText.s("New pair"), onPressed: _new),
        const SizedBox(height: 12),
        BlockNote(getLocalText.s(
            "The phone makes the keys and saves them nowhere: copy them before you leave.")),
        BlockTitle(getLocalText.s("Public key from a private one")),
        Block(children: [
          ToolField(
            controller: _private,
            label: getLocalText.s("Private key"),
            error: _error,
            keyboardType: TextInputType.visiblePassword,
            onChanged: (v) => unawaited(_count(v)),
          ),
          if (_public case final p?)
            BlockRow(
              title: getLocalText.s("Public key"),
              details: Text(p, style: mono),
              trailing: CopyButton(p),
            ),
        ]),
      ],
    );
  }
}

/// Задача 822 — новый UUID v4.
class UuidTool extends StatefulWidget {
  const UuidTool({super.key});

  @override
  State<UuidTool> createState() => _UuidToolState();
}

class _UuidToolState extends State<UuidTool> {
  String _uuid = newSecretUuid();

  @override
  Widget build(BuildContext context) => ListView(
        padding: const EdgeInsets.only(bottom: 16).withSafeBottom(context),
        children: [
          BlockTitle(getLocalText.s("New identifier")),
          Block(children: [
            BlockRow(
              title: 'UUID', // l10n-exempt: a name
              details: Text(_uuid, style: _mono(context)),
              trailing: CopyButton(_uuid),
            ),
          ]),
          BlockMainButton(
            label: getLocalText.s("New UUID"),
            onPressed: () => setState(() => _uuid = newSecretUuid()),
          ),
          const SizedBox(height: 12),
          BlockNote(getLocalText.s(
              "It serves as the key of a VLESS, VMess or TUIC server. It is saved nowhere.")),
        ],
      );
}
