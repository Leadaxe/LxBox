/// §688 / §774 — этапы теста соединения ядра (SPEC 139): дерево с линиями,
/// значок исхода, раскрытие строки, пояснение к `kind`, выделение корневой
/// причины. Общий для URL Check и STUN-теста по правилам маршрутизации.
library;

import 'package:flutter/material.dart';

import '../services/diagnostics/connection_test.dart';
import '../services/l10n/locale_controller.dart';
import 'banner_palette.dart';

/// Этапы [trace] столбцом. Раскрытые вручную строки сбрасываются, когда
/// приходит другой [trace].
class ConnectionTestStages extends StatefulWidget {
  const ConnectionTestStages({
    super.key,
    required this.trace,
    required this.running,
    this.focus = const {},
  });

  final ConnectionTestTrace trace;

  /// Тест ещё идёт: незавершённый этап крутится, иначе — «остановлен».
  final bool running;

  /// Этапы выбранной находки: раскрыты и подсвечены.
  final Set<int> focus;

  @override
  State<ConnectionTestStages> createState() => _ConnectionTestStagesState();
}

class _ConnectionTestStagesState extends State<ConnectionTestStages> {
  /// Этапы, которые пользователь переключил против умолчания [_autoOpen].
  final Set<int> _toggled = {};

  @override
  void didUpdateWidget(ConnectionTestStages old) {
    super.didUpdateWidget(old);
    if (!identical(old.trace, widget.trace)) _toggled.clear();
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final row in widget.trace.rows()) _stageRow(context, row),
        ],
      );

  /// Раскрыта ли стадия без тапа: корневая причина, пустой или ошибочный
  /// ответ DNS приложения, стадии выбранной находки.
  bool _autoOpen(TestStage s) {
    if (s.id != 0 && widget.trace.result?.rootCause == s.id) return true;
    if (widget.focus.contains(s.id)) return true;
    if (s.kind == 'app_dns' && s.result != StageResult.running) {
      final rcode = s.attr('rcode');
      if (rcode.isNotEmpty && rcode != 'NOERROR') return true;
      if (rcode == 'NOERROR' && _answers(s).isEmpty) return true;
    }
    return false;
  }

  /// Записи ответа DNS приложения: атрибут `answer` по одной (ядро SPEC 139
  /// релиз 2). У стадии `dns` атрибут `answers` — число записей, не список.
  static List<String> _answers(TestStage s) => s.attrsOf('answer');

  static const _shownApart = {
    'answer',
    'authority',
    'source',
    'cache_age',
    'stale',
    'type',
    'lost_race',
  };

  Widget _stageRow(BuildContext context, TraceRow row) {
    final s = row.stage;
    final cs = Theme.of(context).colorScheme;
    final isRoot = widget.trace.result?.rootCause == s.id && s.id != 0;
    final auto = _autoOpen(s);
    final open = auto != _toggled.contains(s.id);
    final small = Theme.of(context).textTheme.bodySmall;
    final mono = small?.copyWith(fontFamily: 'monospace');
    final muted = small?.copyWith(color: cs.onSurfaceVariant);
    final rcode = s.attr('rcode');
    final badRcode = rcode.isNotEmpty && rcode != 'NOERROR';
    final details =
        open ? _details(context, s, mono, muted) : const <Widget>[];
    return InkWell(
      onTap: () => setState(
        () => _toggled.contains(s.id)
            ? _toggled.remove(s.id)
            : _toggled.add(s.id),
      ),
      child: Container(
        color: isRoot
            ? cs.errorContainer.withValues(alpha: 0.5)
            : widget.focus.contains(s.id)
                ? cs.tertiaryContainer.withValues(alpha: 0.5)
                : null,
        child: CustomPaint(
          painter: _TreeLinesPainter(
            lastPath: row.lastPath,
            color: cs.outlineVariant,
          ),
          child: Padding(
            padding: EdgeInsets.only(
              left: _TreeLinesPainter.indent(row.depth),
              right: 4,
              top: 4,
              bottom: 4,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    _resultIcon(context, s.result),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: s.kind,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            // Тип DNS-запроса (A/AAAA/HTTPS) — в строке: без него
                            // три app_dns одного домена неразличимы.
                            if (s.attr('type').isNotEmpty)
                              TextSpan(
                                text: ' ${s.attr('type')}',
                                style: TextStyle(color: cs.onSurfaceVariant),
                              ),
                            if (s.subject.isNotEmpty)
                              TextSpan(text: '  ${s.subject}'),
                            if (badRcode)
                              TextSpan(
                                text: '  $rcode',
                                style: TextStyle(color: cs.error),
                              ),
                          ],
                        ),
                        overflow: TextOverflow.ellipsis,
                        maxLines: open ? 4 : 1,
                      ),
                    ),
                    if (s.durationMs > 0)
                      Text(
                        // l10n-exempt: unit
                        '${s.durationMs} ms',
                        style: muted,
                      ),
                    Icon(
                      open ? Icons.expand_less : Icons.expand_more,
                      size: 18,
                      color: cs.onSurfaceVariant,
                    ),
                  ],
                ),
                for (final w in details)
                  Padding(
                    padding: const EdgeInsets.only(left: 22, top: 2),
                    child: w,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Тело раскрытой стадии (§688): что за шаг, почему такой исход, откуда
  /// ответ DNS, записи ответа и authority, прочие атрибуты, ошибка.
  List<Widget> _details(
    BuildContext context,
    TestStage s,
    TextStyle? mono,
    TextStyle? muted,
  ) {
    final cs = Theme.of(context).colorScheme;
    final out = <Widget>[];
    final about = stageKindText(s.kind);
    if (about != null) out.add(Text(about, style: muted));
    final why = _resultNote(s);
    if (why != null) out.add(Text(why, style: muted));
    final source = _sourceText(s);
    if (source != null) out.add(Text(source, style: muted));
    final answers = _answers(s);
    if (answers.isNotEmpty) {
      out.add(Text(getLocalText.s("Answer"), style: muted));
      for (final a in answers) {
        out.add(SelectableText(a, style: mono));
      }
    } else if (s.kind == 'app_dns' && s.attr('rcode') == 'NOERROR') {
      // Без `source` сервер не спрашивали: ответило правило или тип
      // отсекла стратегия домена (SPEC 139 §4).
      out.add(Text(
          s.attr('source').isEmpty
              ? getLocalText.s(
                  "No records: the core answered without asking a DNS server (a rule or the domain strategy)")
              : getLocalText.s("No records"),
          style: muted));
    }
    final authority = s.attrsOf('authority');
    if (authority.isNotEmpty) {
      out.add(Text(getLocalText.s("Authority"), style: muted));
      for (final a in authority) {
        out.add(SelectableText(a, style: mono));
      }
    }
    final rcode = s.attr('rcode');
    final badRcode = rcode.isNotEmpty && rcode != 'NOERROR';
    for (final a in s.attrs) {
      if (_shownApart.contains(a.key)) continue;
      // Код ответа уже в строке этапа.
      if (badRcode && a.key == 'rcode') continue;
      out.add(SelectableText('${a.key}: ${a.value}', style: mono));
    }
    if (s.error.isNotEmpty && !(badRcode && s.error == 'rcode $rcode')) {
      out.add(SelectableText(s.error, style: mono?.copyWith(color: cs.error)));
    }
    return out;
  }

  String? _resultNote(TestStage s) {
    switch (s.result) {
      case StageResult.skipped:
        // SPEC 139 §5.13: проиграл параллельную попытку. Номер победителя —
        // id стадии; 0 — победитель на этом уровне неизвестен.
        if (s.attrs.any((a) => a.key == 'lost_race')) {
          final winner = widget.trace.stage(int.tryParse(s.attr('lost_race')) ?? 0);
          return winner == null
              ? getLocalText.s("Cut short: a parallel attempt answered first")
              : getLocalText.s(
                  "Lost the race: %s answered first",
                  winner.subject.isEmpty ? winner.kind : winner.subject,
                );
        }
        final root = widget.trace.rootStage;
        if (root == null || root.id == s.id) return getLocalText.s("Not run");
        return getLocalText.s(
          "Not run: %s failed",
          '${root.kind} ${root.subject}'.trim(),
        );
      case StageResult.reused:
        return getLocalText.s("Reused: an open connection or a cached answer");
      case StageResult.noAck:
        return getLocalText.s("Sent; the protocol gives no confirmation");
      case StageResult.notEvaluated:
        return getLocalText.s("Not evaluated");
      default:
        return null;
    }
  }

  /// Возраст записи кэша: секунды до 2 мин, минуты до 2 ч, дальше часы.
  // l10n-exempt: units
  static String _ageText(int sec) => sec < 120
      ? '$sec s'
      : sec < 7200
          ? '${sec ~/ 60} min'
          : '${sec ~/ 3600} h';

  String? _sourceText(TestStage s) {
    switch (s.attr('source')) {
      case 'network':
        return getLocalText.s("From the network");
      case 'cache':
        final age = int.tryParse(s.attr('cache_age'));
        final text = age == null
            ? getLocalText.s("From cache")
            : getLocalText.s("From cache, %s old", _ageText(age));
        return s.attr('stale') == 'true'
            ? '$text · ${getLocalText.s("expired, refreshing")}'
            : text;
      case 'local':
        return getLocalText.s("Local answer: fake IP or hosts");
      default:
        return null;
    }
  }

  Widget _resultIcon(BuildContext context, StageResult r) {
    final cs = Theme.of(context).colorScheme;
    // Тест остановлен или оборван: незавершённая стадия больше не идёт.
    if (r == StageResult.running && !widget.running) {
      return Tooltip(
        message: getLocalText.s("Stopped"),
        child: Icon(Icons.stop_circle_outlined, size: 16, color: cs.outline),
      );
    }
    if (r == StageResult.running) {
      return const SizedBox(
        width: 16,
        height: 16,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    }
    final (icon, color, tip) = switch (r) {
      StageResult.ok => (
          Icons.check,
          bannerIconColor(context, BannerSeverity.success),
          getLocalText.s("OK"),
        ),
      StageResult.failed => (Icons.close, cs.error, getLocalText.s("Failed")),
      StageResult.skipped => (
          Icons.remove,
          cs.outline,
          getLocalText.s("Skipped"),
        ),
      StageResult.reused => (
          Icons.replay,
          cs.primary,
          getLocalText.s("Reused"),
        ),
      StageResult.noAck => (
          Icons.help_outline,
          bannerIconColor(context, BannerSeverity.warning),
          getLocalText.s("Sent, not confirmed"),
        ),
      _ => (Icons.block, cs.outline, getLocalText.s("Not evaluated")),
    };
    return Tooltip(
      message: tip,
      child: Icon(icon, size: 16, color: color),
    );
  }
}

/// §688 — одна строка о том, что за шаг, по `kind` ядра (SPEC 139 §4);
/// null — kind неизвестен (словарь ядра открыт), строки нет.
String? stageKindText(String kind) => switch (kind) {
      'app_dns' => getLocalText.s("DNS query the app makes for the site"),
      'route' => getLocalText.s(
          "Routing rule match: which outbound takes the connection",
        ),
      'group' => getLocalText.s("Node selection inside a group"),
      'chain' => getLocalText.s("Chain unfolded into its nodes"),
      'dial' => getLocalText.s("Connection through a node"),
      'detour' =>
        getLocalText.s("Hand-off to the detour that carries this node"),
      'lookup' => getLocalText.s(
          "Resolving the server address of a node or DNS server",
        ),
      'dns' => getLocalText.s("Query to a DNS server"),
      'dns_member' => getLocalText.s(
          "Query to one server of a DNS group",
        ),
      'connection' => getLocalText.s(
          "Connection to the DNS server, already open: idle in the pool or opened by a parallel query",
        ),
      'wake' => getLocalText.s("Waking an endpoint that was idle-suspended"),
      'tcp_connect' => getLocalText.s("TCP connection to the server"),
      'udp' => getLocalText
          .s("UDP socket to the server; UDP has no handshake to confirm"),
      'quic' => getLocalText.s("QUIC connection to the server"),
      'tls' => getLocalText.s("TLS handshake with the server"),
      'reality' => getLocalText.s(
          "REALITY check: did the server recognize the client",
        ),
      'transport' => getLocalText.s(
          "Transport over TLS: WS, gRPC, XHTTP, HTTPUpgrade or H2",
        ),
      'auth' => getLocalText.s(
          "Authentication: the server confirms the credentials",
        ),
      'wg_handshake' => getLocalText.s("WireGuard handshake with the peer"),
      'proxy_header' => getLocalText.s(
          "Protocol header to the server; this protocol sends no confirmation",
        ),
      'target_tls' => getLocalText.s(
          "TLS with the site itself, through the tunnel",
        ),
      'first_byte' => getLocalText.s("First bytes of the site's response"),
      'http' => getLocalText.s("HTTP response of the site"),
      _ => null,
    };

/// §688 — линии дерева слева от строки стадии: вертикаль у предков, у
/// которых ниже есть ещё братья, уголок у самой строки. Высота строки любая
/// (раскрытая выше): вертикали тянутся на всю высоту и стыкуются с соседями.
class _TreeLinesPainter extends CustomPainter {
  _TreeLinesPainter({required this.lastPath, required this.color});

  final List<bool> lastPath;
  final Color color;

  static const double _step = 14;
  static const double _base = 4;

  /// Отступ содержимого строки глубины [depth].
  static double indent(int depth) => _base + depth * _step;

  /// Середина значка исхода по вертикали (top padding 4 + половина 16).
  static const double _elbowY = 12;

  @override
  void paint(Canvas canvas, Size size) {
    final depth = lastPath.length - 1;
    if (depth <= 0) return;
    final p = Paint()
      ..color = color
      ..strokeWidth = 1;
    // Колонка уровня i стоит под значком предка уровня i.
    double col(int i) => _base + i * _step + 7;
    for (var i = 1; i < depth; i++) {
      if (!lastPath[i]) {
        canvas.drawLine(
          Offset(col(i - 1), 0),
          Offset(col(i - 1), size.height),
          p,
        );
      }
    }
    final x = col(depth - 1);
    final last = lastPath[depth];
    canvas.drawLine(Offset(x, 0), Offset(x, last ? _elbowY : size.height), p);
    canvas.drawLine(Offset(x, _elbowY), Offset(indent(depth) - 2, _elbowY), p);
  }

  @override
  bool shouldRepaint(_TreeLinesPainter old) =>
      old.color != color || !_sameList(old.lastPath, lastPath);

  static bool _sameList(List<bool> a, List<bool> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
