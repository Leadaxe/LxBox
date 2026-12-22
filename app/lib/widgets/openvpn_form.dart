/// Форма узла OpenVPN: одна на Add server (вкладка OpenVPN) и на правку узла
/// (вкладка Source). Раскладка, видимость, обязательность, диапазоны и
/// варианты — из модели формы реестра ([formLayoutFor]); виджет держит
/// подписи и порядок строк. Поле формы реестра без подписи не рисуется. Тело
/// — у владельца виджета: правка поля отдаёт новое тело через
/// [OpenVpnForm.onChanged]; пустое поле ключ не пишет, прочие ключи тела
/// (маршруты, таймеры, `pull_filters`) не трогаются.
///
/// Первый сервер правят поля Server / Port / Protocol, остальные — строки
/// поля Backup servers: форма работает на поднятом теле
/// ([FormLayout.lift] / [FormLayout.lower]).
library;

import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/contract/registry_form.dart' hide FormState;
import '../services/contract/registry_form.dart' as rf show FormState;
import '../services/file_import.dart';
import '../services/l10n/locale_controller.dart';

/// Схема узла OpenVPN в реестре.
const kOpenVpnScheme = 'openvpn-client';

/// Порядок полей внутри блоков: как строки профиля `.ovpn` (и как в форме
/// лаунчера). Поле вне списка форма не рисует.
const _order = [
  'server',
  'server_port',
  'network',
  'username',
  'password',
  'tls.certificate',
  'tls.client_certificate',
  'tls.client_key',
  'tls.control_wrap.type',
  'tls.control_wrap.key',
  'tls.control_wrap.direction',
  'data_ciphers',
  'data_ciphers_fallback',
  'auth',
  'servers',
  'tls.server_name',
  'compression',
  'compression_lzo',
  'mtu',
  'mss_fix',
  'route_no_pull',
];

String _fieldLabel(String path) => switch (path) {
  'server' => getLocalText.s("Server"),
  'server_port' => getLocalText.s("Port"),
  'network' => getLocalText.s("Protocol"),
  'username' => getLocalText.s("Username"),
  'password' => getLocalText.s("Password"),
  'tls.certificate' => getLocalText.s("CA certificate"),
  'tls.client_certificate' => getLocalText.s("Client certificate"),
  'tls.client_key' => getLocalText.s("Client private key"),
  'tls.control_wrap.type' => getLocalText.s("Protection"),
  'tls.control_wrap.key' => getLocalText.s("Key"),
  'tls.control_wrap.direction' => getLocalText.s("Key direction"),
  'data_ciphers' => getLocalText.s("Data ciphers"),
  'data_ciphers_fallback' => getLocalText.s("Fallback cipher"),
  'auth' => getLocalText.s("Packet authentication"),
  'servers' => getLocalText.s("Backup servers"),
  'tls.server_name' => getLocalText.s("Server certificate name"),
  'compression' => getLocalText.s("Compression (compress)"),
  'compression_lzo' => getLocalText.s("Compression (comp-lzo)"),
  // l10n-exempt: technical term
  'mtu' => 'MTU',
  // l10n-exempt: technical term
  'mss_fix' => 'MSS fix',
  'route_no_pull' => getLocalText.s("Ignore routes from the server"),
  _ => path,
};

/// Поле рисуется формой: видимо по модели и входит в форму экрана.
bool openVpnFieldShown(rf.FormState st, String path) =>
    _order.contains(path) && st.isVisible(path);

/// Блоки и поля формы OpenVPN (без Tag и без прокрутки — их даёт экран).
///
/// Тело [body] приходит от владельца. Изменилось извне (не эхо последней
/// правки формы) — поля ввода, чьё значение разошлось с телом, получают
/// текст из тела; иначе контроллеры не трогаются (курсор не прыгает).
class OpenVpnForm extends StatefulWidget {
  const OpenVpnForm({
    super.key,
    required this.body,
    required this.onChanged,
    this.onRowsError,
    this.showErrors = false,
    this.enabled = true,
  });

  /// Тело узла (без правок формой — как есть, с `type`/`tag`, если есть).
  final Map<String, dynamic> body;

  /// Новое тело после правки поля.
  final ValueChanged<Map<String, dynamic>> onChanged;

  /// Строка Backup servers не читается: текст ошибки; `null` — читается.
  /// Пока ошибка есть, тело держит прежний список, и сохранять его значило
  /// бы молча потерять набранное: владелец не сохраняет и говорит текст.
  /// Зовётся и при обновлении виджета — перестраивать экран отсюда нельзя.
  final ValueChanged<String?>? onRowsError;

  /// Показывать `Required` у пустых обязательных полей.
  final bool showErrors;

  /// `false` — форма видна, но не правится.
  final bool enabled;

  @override
  State<OpenVpnForm> createState() => _OpenVpnFormState();
}

class _OpenVpnFormState extends State<OpenVpnForm>
    with AutomaticKeepAliveClientMixin {
  static const _eq = DeepCollectionEquality();
  static const _wrapType = 'tls.control_wrap.type';

  late final FormLayout? _layout = formLayoutFor(kOpenVpnScheme);
  final Map<String, TextEditingController> _text = {};
  bool _showPassword = false;
  final Set<String> _openBlocks = {'certificates', 'control_channel'};
  // Последнее тело, отданное формой: его эхо — не правка извне.
  Map<String, dynamic>? _emitted;
  String? _rowsError;

  // Набранная, но нечитаемая строка живёт только в поле ввода: прокрутка не
  // должна её стереть.
  @override
  bool get wantKeepAlive => _rowsError != null;

  /// Тело в виде формы: первый сервер — в полях корня.
  Map<String, dynamic> get _lifted => _layout!.lift(widget.body);

  @override
  void didUpdateWidget(covariant OpenVpnForm old) {
    super.didUpdateWidget(old);
    final layout = _layout;
    if (layout == null ||
        _eq.equals(widget.body, old.body) ||
        _eq.equals(widget.body, _emitted)) {
      return;
    }
    _emitted = null;
    final body = _lifted;
    for (final e in _text.entries) {
      final f = layout.field(e.key);
      if (f == null) continue;
      final v = formValueAt(body, e.key);
      Object? typed;
      try {
        typed = _parse(f, e.value.text);
      } on FormRowError {
        _setRowsError(null);
        e.value.text = _textOf(f, v);
        continue;
      }
      if (_isEmpty(v) && _isEmpty(typed) || _eq.equals(typed, v)) continue;
      e.value.text = _textOf(f, v);
    }
  }

  @override
  void dispose() {
    if (_rowsError != null) widget.onRowsError?.call(null);
    for (final c in _text.values) {
      c.dispose();
    }
    super.dispose();
  }

  static bool _isEmpty(Object? v) => v == null || (v is List && v.isEmpty);

  static String _textOf(FormFieldSpec f, Object? v) {
    final rows = f.rows;
    if (rows != null) return rows.textOf(v);
    if (v is List) return v.join(f.multiline ? '\n' : ', ');
    return v == null ? '' : '$v';
  }

  /// Текст поля → значение тела; [FormRowError] — строка серверов не
  /// читается.
  static Object? _parse(FormFieldSpec f, String text) {
    final rows = f.rows;
    if (rows != null) return rows.parse(text);
    if (f.multiline) return formLinesInput(text);
    if (f.type.startsWith('listable')) return formListInput(text);
    return formInputValue(f, text);
  }

  TextEditingController _ctrl(FormFieldSpec f) => _text.putIfAbsent(
    f.path,
    () => TextEditingController(text: _textOf(f, formValueAt(_lifted, f.path))),
  );

  void _setRowsError(String? error) {
    if (error == _rowsError) return;
    _rowsError = error;
    updateKeepAlive();
    widget.onRowsError?.call(error);
  }

  void _typed(FormFieldSpec f, String text) {
    final Object? value;
    try {
      value = _parse(f, text);
    } on FormRowError catch (e) {
      setState(
        () => _setRowsError(
          getLocalText.s(
            "%1\$s: line %2\$d is not readable",
            _fieldLabel(f.path),
            e.line,
          ),
        ),
      );
      return;
    }
    if (f.rows != null && _rowsError != null) {
      setState(() => _setRowsError(null));
    }
    _set(f.path, value);
  }

  void _set(String path, Object? value) {
    final layout = _layout!;
    final out = layout.lower(layout.write(_lifted, path, value));
    _emitted = out;
    widget.onChanged(out);
  }

  Future<void> _fromFile(FormFieldSpec f) async {
    final outcome = await pickFileSafely();
    if (!mounted) return;
    if (pickProblemText(outcome) case final problem?) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(problem)));
      return;
    }
    if (outcome is! PickedFiles) return;
    final text = outcome.single.text.trim();
    _ctrl(f).text = text;
    _typed(f, text);
  }

  String? _hint(FormFieldSpec f) => switch (f.path) {
    'username' => getLocalText.s(
      "Leave empty if the server signs in by certificate only",
    ),
    'tls.client_certificate' => getLocalText.s(
      "Leave both empty if the server signs in by username and password only",
    ),
    'data_ciphers' => getLocalText.s(
      "Comma-separated, in order of preference. Empty = the core's own list",
    ),
    'data_ciphers_fallback' => getLocalText.s(
      "For old servers that do not negotiate the cipher (cipher in .ovpn)",
    ),
    'servers' => getLocalText.s(
      "Tried when the main one does not answer. One per line: address port protocol",
    ),
    'tls.server_name' => getLocalText.s(
      "Checked against the server certificate (verify-x509-name). Empty = not checked",
    ),
    'compression_lzo' => getLocalText.s(
      "Must match the server. Leave off unless the server requires it",
    ),
    'mtu' => getLocalText.s(
      "Empty = from server; lower it if HTTPS stalls (%1\$s…%2\$s)",
      '${f.min ?? ''}',
      '${f.max ?? ''}',
    ),
    'mss_fix' => getLocalText.s(
      "Limits TCP packet size inside the tunnel. Empty = automatic",
    ),
    'route_no_pull' => getLocalText.s("route-nopull in .ovpn"),
    _ => null,
  };

  // l10n-exempt: samples of values and OpenVPN file markers
  static const _samples = {
    'server': 'vpn.example.com',
    'server_port': '1194',
    'tls.certificate': '-----BEGIN CERTIFICATE-----',
    'tls.client_certificate': '-----BEGIN CERTIFICATE-----',
    'tls.client_key': '-----BEGIN PRIVATE KEY-----',
    'tls.control_wrap.key': '-----BEGIN OpenVPN Static key V1-----',
    'data_ciphers': 'AES-256-GCM, CHACHA20-POLY1305',
    'data_ciphers_fallback': 'AES-256-CBC',
    'servers': 'de2.example.com 1194 udp',
    'mtu': '1500',
  };

  // l10n-exempt: protocol names and OpenVPN option values
  static const _valueLabels = {
    'network': {
      'udp': 'UDP',
      'udp4': 'UDP (IPv4)',
      'udp6': 'UDP (IPv6)',
      'tcp': 'TCP',
      'tcp4': 'TCP (IPv4)',
      'tcp6': 'TCP (IPv6)',
    },
    _wrapType: {
      'tls_auth': 'tls-auth',
      'tls_crypt': 'tls-crypt',
      'tls_crypt_v2': 'tls-crypt-v2',
    },
    'tls.control_wrap.direction': {
      'client': '1 (client)',
      'server': '0 (server)',
    },
  };

  /// Предлагаемые значения, где реестр принимает и синонимы «выключено»:
  /// их место занимает пустой пункт.
  static const _offered = {
    'compression': ['stub', 'stub-v2', 'lz4', 'lz4-v2', 'lzo'],
    'compression_lzo': ['no', 'yes', 'adaptive', 'asym'],
  };

  String _valueLabel(String path, String value) =>
      _valueLabels[path]?[value] ?? value;

  /// Подпись пустого пункта списка: ключ в тело не пишется.
  String _emptyLabel(FormFieldSpec f) => switch (f.path) {
    _wrapType => getLocalText.s("None"),
    'tls.control_wrap.direction' => getLocalText.s("Not set"),
    'compression' || 'compression_lzo' => getLocalText.s("Off"),
    _ => switch (f.defaultValue) {
      null => getLocalText.s("Default"),
      final d => getLocalText.s("Default (%s)", _valueLabel(f.path, '$d')),
    },
  };

  String? _blockTitle(String block) => switch (block) {
    'certificates' => getLocalText.s("Certificates and keys"),
    'control_channel' => getLocalText.s("Control channel protection"),
    'encryption' => getLocalText.s("Encryption"),
    'advanced' => getLocalText.s("Advanced"),
    _ => null,
  };

  String? _error(FormFieldSpec f, rf.FormState st) {
    if (f.rows != null && _rowsError != null) return _rowsError;
    final range = st.outOfRangeAt(f.path);
    if (range != null) {
      return getLocalText.s(
        "Allowed range: %1\$s…%2\$s",
        '${range.min ?? ''}',
        '${range.max ?? ''}',
      );
    }
    if (widget.showErrors && st.isMissing(f.path)) {
      return getLocalText.s("Required");
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final layout = _layout;
    if (layout == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final body = _lifted;
    final st = layout.stateOf(body);
    final children = <Widget>[];
    for (final (i, block) in layout.blocks.indexed) {
      final fields =
          layout
              .fieldsIn(block)
              .where((f) => !f.isContainer && openVpnFieldShown(st, f.path))
              .sortedBy<num>((f) => _order.indexOf(f.path));
      final items = [for (final f in fields) ..._fieldWidgets(f, st, body)];
      if (items.isEmpty) continue;
      if (i == 0) {
        children.addAll(items);
        continue;
      }
      final title = _blockTitle(block);
      if (title == null) continue;
      children.add(const SizedBox(height: 8));
      children.add(
        Theme(
          data: theme.copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            key: ValueKey('ovpn-block-$block'),
            initiallyExpanded: _openBlocks.contains(block),
            onExpansionChanged: (v) =>
                v ? _openBlocks.add(block) : _openBlocks.remove(block),
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(bottom: 8),
            expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
            title: Text(
              title,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            children: items,
          ),
        ),
      );
    }
    final column = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
    if (widget.enabled) return column;
    return ExcludeFocus(
      child: IgnorePointer(child: Opacity(opacity: 0.5, child: column)),
    );
  }

  List<Widget> _fieldWidgets(
    FormFieldSpec f,
    rf.FormState st,
    Map<String, dynamic> body,
  ) {
    final theme = Theme.of(context);
    final label = _fieldLabel(f.path);
    final hint = _hint(f);
    final value = formValueAt(body, f.path);
    if (f.type == 'bool') {
      return [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(label),
          subtitle: hint == null ? null : Text(hint),
          value: value == true,
          // Булево пишется только `true` (дефолт ядра — false).
          onChanged: (v) => _set(f.path, v ? true : null),
        ),
      ];
    }
    final multiline = f.multiline || f.rows != null;
    return [
      const SizedBox(height: 12),
      Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text(
          label,
          style: theme.textTheme.labelMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      if (f.type == 'enum' && (f.values?.isNotEmpty ?? false))
        _dropdown(f, st, value)
      else
        _input(f, st, multiline: multiline),
      if (hint != null) ...[
        const SizedBox(height: 6),
        Text(
          hint,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
      if (f.multiline)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: ValueKey('ovpn-file-${f.path}'),
            onPressed: () => _fromFile(f),
            icon: const Icon(Icons.file_open_outlined, size: 18),
            label: Text(getLocalText.s("From file…")),
          ),
        ),
    ];
  }

  InputDecoration _decoration(FormFieldSpec f, rf.FormState st) =>
      InputDecoration(
        hintText: _samples[f.path] ?? '',
        errorText: _error(f, st),
        errorMaxLines: 3,
        border: const OutlineInputBorder(),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 10,
        ),
      );

  Widget _dropdown(FormFieldSpec f, rf.FormState st, Object? value) {
    final current = value == null ? null : '$value';
    final values = _offered[f.path] ?? [for (final v in f.values!) '$v'];
    return DropdownButtonFormField<String?>(
      key: ValueKey('ovpn-${f.path}-$current'),
      initialValue: current,
      isExpanded: true,
      decoration: _decoration(f, st),
      items: [
        if (!f.required) DropdownMenuItem(child: Text(_emptyLabel(f))),
        for (final v in values)
          DropdownMenuItem(value: v, child: Text(_valueLabel(f.path, v))),
        // Значение из текста узла, которого в списке нет, не теряется.
        if (current != null && !values.contains(current))
          DropdownMenuItem(
            value: current,
            child: Text(_valueLabel(f.path, current)),
          ),
      ],
      onChanged: (v) => _set(f.path, v),
    );
  }

  Widget _input(
    FormFieldSpec f,
    rf.FormState st, {
    required bool multiline,
  }) {
    final isInt = f.type == 'int' || f.type == 'uint16';
    // Ключи PEM видны, как в тексте узла; маскируется только пароль.
    final masked = f.secret && !multiline;
    return TextFormField(
      key: ValueKey('ovpn-${f.path}'),
      controller: _ctrl(f),
      obscureText: masked && !_showPassword,
      autocorrect: false,
      enableSuggestions: false,
      minLines: multiline ? 3 : null,
      maxLines: multiline ? 8 : 1,
      style: multiline ? const TextStyle(fontFamily: 'monospace') : null,
      keyboardType: multiline
          ? TextInputType.multiline
          : isInt
          ? TextInputType.number
          : f.path == 'server'
          ? TextInputType.url
          : TextInputType.text,
      inputFormatters: isInt ? [FilteringTextInputFormatter.digitsOnly] : null,
      decoration: _decoration(f, st).copyWith(
        suffixIcon: masked
            ? IconButton(
                tooltip: _showPassword
                    ? getLocalText.s("Hide")
                    : getLocalText.s("Show"),
                icon: Icon(
                  _showPassword ? Icons.visibility_off : Icons.visibility,
                  size: 20,
                ),
                onPressed: () => setState(() => _showPassword = !_showPassword),
              )
            : null,
      ),
      onChanged: (t) => _typed(f, t),
    );
  }
}
