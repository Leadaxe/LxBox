import 'package:flutter/material.dart';

import '../../../controllers/home_controller.dart';
import '../../../controllers/subscription_controller.dart';
import '../../../services/subscription/auto_updater.dart';
import '../../about_screen.dart';
import '../../ai_chat/ai_chats_screen.dart';
import '../../app_settings_screen.dart';
import '../../config_screen.dart';
import '../../debug_screen.dart';
import '../../routing_screen.dart';
import '../../settings_screen.dart';
import '../../diagnostics/diagnostics_screen.dart';
import '../../stats_screen.dart';
import '../../subscriptions_screen.dart';
import '../../../services/ai_chat/chat_controller.dart';
import '../../../services/l10n/locale_controller.dart';
import '../../../services/lxbox_chat/lxbox_chat.dart';
import '../../../services/nudges/nudge_nav.dart';

/// Навигационное меню (Drawer) главного экрана: переход в разделы приложения.
/// Каждый пункт закрывает drawer и push'ит экран. «Statistics» доступен только
/// при поднятом туннеле (данные из CommandClient push-стримов, §122).
class HomeDrawer extends StatelessWidget {
  const HomeDrawer({
    super.key,
    required this.controller,
    required this.subController,
    required this.autoUpdater,
    required this.buildRouteScreen,
    this.chat,
  });

  final AiChatController? chat;

  final HomeController controller;
  final SubscriptionController subController;
  final AutoUpdater autoUpdater;

  /// Экран по внутренней ссылке — для кнопок в ответах AI-чата.
  final Widget? Function(NudgeLinkAction action) buildRouteScreen;

  void _go(BuildContext context, Widget screen, {String? name}) {
    Navigator.of(context).pop();
    Navigator.of(context).push(MaterialPageRoute<void>(
        settings: RouteSettings(name: name), builder: (_) => screen));
  }

  @override
  Widget build(BuildContext context) {
    final talks = chat ?? AiChatController.I;
    return Drawer(
      child: SafeArea(
        child: ListView(
          children: [
            const SizedBox(height: 12),
            ListTile(
              leading: const Icon(Icons.dns_outlined),
              title: Text(getLocalText.s("Servers")),
              subtitle: Text(getLocalText.s("Subscriptions & proxy")),
              onTap: () => _go(
                context,
                SubscriptionsScreen(
                  subController: subController,
                  homeController: controller,
                  autoUpdater: autoUpdater,
                ),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.alt_route_outlined),
              title: Text(getLocalText.s("Routing")),
              subtitle: Text(getLocalText.s("Directions, rules and DNS")),
              onTap: () => _go(
                context,
                RoutingScreen(
                  subController: subController,
                  homeController: controller,
                ),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.tune_outlined),
              title: Text(getLocalText.s("VPN Settings")),
              subtitle: Text(getLocalText.s("Config variables")),
              onTap: () => _go(
                context,
                SettingsScreen(
                  subController: subController,
                  homeController: controller,
                ),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.settings_outlined),
              title: Text(getLocalText.s("App Settings")),
              subtitle: Text(getLocalText.s("General, appearance, diagnostics, automation")),
              onTap: () => _go(context, const AppSettingsScreen()),
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.troubleshoot_outlined),
              title: Text(getLocalText.s("Diagnostics")),
              subtitle: Text(getLocalText.s("URL check and speed test")),
              onTap: () =>
                  _go(context, DiagnosticsScreen(homeController: controller)),
            ),
            ListenableBuilder(
              listenable: Listenable.merge([talks, LxboxChat.I]),
              builder: (context, _) => ListTile(
                leading: const Icon(Icons.forum_outlined),
                title: Text(getLocalText.s("Chats")),
                subtitle: Text(getLocalText.s("Ask for help with the setup")),
                // Где-то в разговорах есть непрочитанное.
                trailing: talks.unseenAnywhere ||
                        LxboxChat.I.unseen ||
                        talks.letters.unseen
                    ? const Icon(Icons.circle, size: 10, color: Colors.orange)
                    : null,
                onTap: () =>
                    _go(
                        context,
                        AiChatsScreen(
                            chat: chat,
                            buildScreen: (a) => (currentRouteScreen ??
                                buildRouteScreen)(a)),
                        name: kAiChatRouteName),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.bar_chart_outlined),
              title: Text(getLocalText.s("Statistics")),
              subtitle: Text(getLocalText.s("Traffic by outbound")),
              enabled: controller.state.tunnelUp,
              onTap: () => _go(
                context,
                StatsScreen(
                  configRaw: controller.state.activeConfigRaw, // §311 — срез ядра
                  subController: subController,
                  homeController: controller,
                ),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.description_outlined),
              title: Text(getLocalText.s("Config Editor")),
              subtitle: Text(getLocalText.s("View, edit, import JSON")),
              onTap: () => _go(
                context,
                ConfigScreen(
                  controller: controller,
                  subController: subController,
                ),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.bug_report_outlined),
              title: Text(getLocalText.s("Debug")),
              subtitle: Text(getLocalText.s("App and core logs, crashes, profiling")),
              onTap: () => _go(context, const DebugScreen()),
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: Text(getLocalText.s("About")),
              onTap: () => _go(context, const AboutScreen()),
            ),
          ],
        ),
      ),
    );
  }
}
