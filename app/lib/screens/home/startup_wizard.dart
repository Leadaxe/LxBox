import 'package:flutter/widgets.dart';

import '../../vpn/box_vpn_client.dart';
import 'home_dialogs.dart';
import 'usage_stats_prompt.dart';

/// Единый last-mile движок first-run-онбординга. Прогоняет шаги
/// **последовательно** (await каждый) — следующий показывается только после
/// закрытия предыдущего. Это и упорядочивает онбординг в одном месте, и чинит
/// гонку, когда несколько barrier-диалогов запускались параллельно через
/// `unawaited` и наезжали друг на друга.
///
/// Каждый шаг идемпотентен и сам хранит свой persist-флаг (показывается один
/// раз) — движок не дублирует эту логику. Порядок: от «нужно для работы»
/// (notification / battery) к «приятно иметь» (add-tile).
///
/// НЕ включает событийные промпты (nudge по факту подключения,
/// update-snackbar по приходу новой версии) — они не онбординг.
class StartupWizard {
  StartupWizard(this.context, this.vpn);

  final BuildContext context;
  final BoxVpnClient vpn;

  Future<void> run() async {
    // 0. Задача 782 — разовое уведомление о миграции «все узлы» (что удалено
    //    и что переведено на vpn-1). Payload нет — шаг молчит.
    if (!context.mounted) return;
    await maybeShowFolderAutoNodesNotice(context);

    // 1. Notification permission (Android 13+ runtime perm) — сам гейтит
    //    по persist-флагу и наличию разрешения.
    if (!context.mounted) return;
    await maybeShowNotificationPermissionDialog(context);

    // 2. Battery optimization — сам гейтит по whitelist + persist-флагу.
    if (!context.mounted) return;
    await maybeShowBatteryOptimizationDialog(context, vpn);

    // 3. Add QS tile — на API 33+ системный промпт, на старых тихо no-op.
    if (!context.mounted) return;
    await maybeShowAddTilePrompt(context, vpn);

    // 4. §395 — автопроверка обновлений: спрашиваем явно, потому что фоновый
    //    запрос к github.com без согласия — anti-feature Tracking у F-Droid.
    //    Последним: работе не мешает, в отличие от шагов выше.
    if (!context.mounted) return;
    await maybeShowUpdateCheckPrompt(context);

    // 5. Статистика использования — разовый вопрос, после вопроса об
    //    обновлениях.
    if (!context.mounted) return;
    await maybeShowUsageStatsPrompt(context);
  }
}
