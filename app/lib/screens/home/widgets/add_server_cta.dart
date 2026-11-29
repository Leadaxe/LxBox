import 'package:flutter/material.dart';

import '../../../controllers/home_controller.dart';
import '../../../controllers/subscription_controller.dart';
import '../../../services/subscription/auto_updater.dart';
import '../../subscriptions_screen.dart';
import '../../chain_edit/chain_edit_flow.dart' show regenerateSourcesConfig;
import '../../warp_wizard_screen.dart';
import '../../../services/l10n/locale_controller.dart';

/// Гайд пустого состояния главного экрана (нет конфига/нод): заголовок, FAB
/// «Add a server» → [SubscriptionsScreen] и ссылка restore-from-backup
/// ([onRestoreFromBackup] живёт в `_HomeScreenState` — это async flow с
/// file-picker'ом и ScaffoldMessenger).
class AddServerCta extends StatelessWidget {
  const AddServerCta({
    super.key,
    required this.controller,
    required this.subController,
    required this.autoUpdater,
    required this.onRestoreFromBackup,
    this.onReceiveFromPhone,
  });

  final HomeController controller;
  final SubscriptionController subController;
  final AutoUpdater autoUpdater;
  final VoidCallback onRestoreFromBackup;

  /// §622 — приём настроек с телефона; null вне TV (пункта нет, P10).
  final VoidCallback? onReceiveFromPhone;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.dns_outlined,
                size: 64, color: cs.onSurfaceVariant.withAlpha(140)),
            const SizedBox(height: 20),
            Text(
              getLocalText.s("Add a server"),
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
            ),
            const SizedBox(height: 8),
            Text(
              getLocalText.s("Connect a subscription or add a node manually to get started."),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
            ),
            const SizedBox(height: 28),
            Builder(
              builder: (innerCtx) => FloatingActionButton(
                heroTag: null,
                onPressed: () => Navigator.push(
                  innerCtx,
                  MaterialPageRoute(
                    builder: (_) => SubscriptionsScreen(
                      subController: subController,
                      homeController: controller,
                      autoUpdater: autoUpdater,
                    ),
                  ),
                ),
                tooltip: getLocalText.s("Add a server"),
                child: const Icon(Icons.add, size: 32),
              ),
            ),
            const SizedBox(height: 16),
            // WARP quick start (spec 015-WARP P18): only with the VPN off —
            // the residual branch (tunnel up, empty config) has no button.
            if (!controller.state.tunnelUp) ...[
              Builder(
                builder: (innerCtx) => FilledButton.icon(
                  onPressed: () => Navigator.push(
                    innerCtx,
                    MaterialPageRoute<void>(
                      builder: (_) => WarpWizardScreen(
                        subController: subController,
                        onAdded: () async {
                          await regenerateSourcesConfig(
                              subController, controller);
                        },
                        autoStart: true,
                        onConnect: controller.start,
                      ),
                    ),
                  ),
                  icon: const Icon(Icons.cloud_outlined),
                  label: Text(getLocalText.s("Get free WARP servers")),
                ),
              ),
              const SizedBox(height: 8),
            ],
            if (onReceiveFromPhone != null)
              TextButton.icon(
                onPressed: onReceiveFromPhone,
                icon: const Icon(Icons.tv, size: 18),
                label: Text(getLocalText.s("Receive from phone")),
                style: TextButton.styleFrom(
                  foregroundColor: cs.onSurfaceVariant,
                ),
              ),
            TextButton.icon(
              onPressed: onRestoreFromBackup,
              icon: const Icon(Icons.restore, size: 18),
              label: Text(getLocalText.s("Restore from backup")),
              style: TextButton.styleFrom(
                foregroundColor: cs.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
