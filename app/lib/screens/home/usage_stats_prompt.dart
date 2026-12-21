import 'package:flutter/material.dart';

import '../../services/install_source.dart';
import '../../services/l10n/locale_controller.dart';
import '../../services/usage_stats/usage_identity.dart';
import '../../services/usage_stats/usage_sender.dart';
import '../usage_stats_screen.dart';

/// Разовый вопрос о статистике: не задан, статистика не включена и сервер её
/// не останавливал. Отметка «задан» — в файле статистики, вне настроек.
bool shouldAskUsageStats(UsageStatsState s) => !s.asked && !s.share && !s.stopped;

/// Статистика использования — разовый вопрос после вопроса об обновлениях.
/// Новая установка видит его на первом запуске, обновившаяся — на первом
/// запуске новой версии. Галочка в окне для GitHub и Play поставлена, для
/// F-Droid снята; при поставленной галочке кнопка одна — OK, при снятой две:
/// «No, thanks» и выделенная «OK, send»; «назад» и тап мимо окна статистику не
/// включают.
Future<void> maybeShowUsageStatsPrompt(BuildContext context,
    {UsageSender? sender}) async {
  final u = sender ?? UsageSender.I;
  if (_usagePromptOpen) return;
  if (!shouldAskUsageStats(await u.state())) return;
  if (!context.mounted) return;
  // Отметка «задан» ставится после ответа: приложение, убитое с вопросом на
  // экране, задаст его при следующем запуске.
  _usagePromptOpen = true;
  bool? share;
  final noRoaming = ValueNotifier<bool>(true);
  try {
    share = await showDialog<bool>(
      context: context,
      builder: (_) => UsageStatsPromptDialog(noRoaming: noRoaming),
    );
  } finally {
    _usagePromptOpen = false;
  }
  if (!await u.markAsked()) return;
  if (share == true) {
    // Галочка роуминга — до включения: первая проверка уже видит её.
    await u.setNoRoaming(noRoaming.value);
    await u.setShare(true);
  }
  noRoaming.dispose();
}

bool _usagePromptOpen = false;

/// Окно вопроса. Возвращает `true` по OK и «OK, send», `false` по
/// «No, thanks»; «назад» и тап мимо окна — `null`. Галочка «Don't send while
/// roaming» — в [noRoaming] (по умолчанию поставлена, активна только при
/// поставленной главной).
class UsageStatsPromptDialog extends StatefulWidget {
  const UsageStatsPromptDialog({super.key, this.noRoaming});

  final ValueNotifier<bool>? noRoaming;

  @override
  State<UsageStatsPromptDialog> createState() => _UsageStatsPromptDialogState();
}

class _UsageStatsPromptDialogState extends State<UsageStatsPromptDialog> {
  final bool _fdroid = InstallSourceResolver.current == InstallSource.fdroid;
  late bool _share = !_fdroid;
  late bool _noRoaming = widget.noRoaming?.value ?? true;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AlertDialog(
      scrollable: true,
      title: Text(getLocalText.s("Help improve L×Box")),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(getLocalText.s("L×Box sends anonymous usage data to help improve the app. You can turn it off any time in App Settings → General.")),
          const SizedBox(height: 8),
          CheckboxListTile(
            key: const ValueKey('usage-prompt-share'),
            value: _share,
            onChanged: (v) => setState(() => _share = v ?? false),
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: EdgeInsets.zero,
            title: Text(getLocalText.s("Share anonymous usage statistics")),
          ),
          CheckboxListTile(
            key: const ValueKey('usage-prompt-roaming'),
            value: _noRoaming,
            onChanged: _share
                ? (v) {
                    setState(() => _noRoaming = v ?? true);
                    widget.noRoaming?.value = _noRoaming;
                  }
                : null,
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: EdgeInsets.zero,
            title: Text(getLocalText.s("Don't send while roaming")),
          ),
          if (!_share)
            Container(
              key: const ValueKey('usage-prompt-warning'),
              margin: const EdgeInsets.only(top: 4),
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
              decoration: BoxDecoration(
                color: cs.errorContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _fdroid
                        ? getLocalText.s("This data is critically important for the development of the app and is truly anonymous. By ticking the box you help the project grow.")
                        : getLocalText.s("This data is critically important for the development of the app and is truly anonymous. By keeping the box ticked you help the project grow."),
                    style: TextStyle(color: cs.onErrorContainer),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: cs.onErrorContainer,
                      padding: EdgeInsets.zero,
                    ),
                    onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                            builder: (_) => const UsageStatsScreen())),
                    child: Text(
                      getLocalText.s("See the full list of what is sent"),
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        decoration: TextDecoration.underline,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
      // Галочка снята — вместо OK две кнопки: слева отказ, справа выделенная
      // «отправлять», чтобы подтолкнуть к согласию.
      actions: _share
          ? [
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: Text(getLocalText.s("OK")),
              ),
            ]
          : [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: Text(getLocalText.s("No, thanks")),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: Text(getLocalText.s("OK, send")),
              ),
            ],
    );
  }
}
