import 'package:flutter/material.dart';

import '../../controllers/home_controller.dart';
import '../../services/l10n/locale_controller.dart';
import '../speed_test_screen.dart';
import 'network_quality_tab.dart';
import 'path_mtu_tab.dart';
import 'stun_tab.dart';
import 'url_check_tab.dart';
import '../../widgets/focus_safe_tab_bar_view.dart';

/// §687 — вкладки раздела Diagnostics в порядке показа.
enum DiagnosticsTab { urlCheck, stun, networkQuality, speedTest, pathMtu }

/// §687 — раздел Diagnostics: Address check | STUN [UDP] (§774) | Network Quality (§778) | Speed Test | Path MTU (§725). Вкладки держат
/// состояние при переключении (идущий тест не обрывается).
class DiagnosticsScreen extends StatelessWidget {
  const DiagnosticsScreen({
    super.key,
    required this.homeController,
    this.initialTab = DiagnosticsTab.urlCheck,
  });

  final HomeController homeController;
  final DiagnosticsTab initialTab;

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: DiagnosticsTab.values.length,
      initialIndex: initialTab.index,
      child: Scaffold(
        appBar: AppBar(
          title: Text(getLocalText.s("Diagnostics")),
          // §778 — четыре вкладки не влезают даже на 411 dp: прокрутка,
          // как у других экранов со многими вкладками.
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(
                icon: const Icon(Icons.travel_explore),
                text: getLocalText.s("Address check"),
              ),
              Tab(
                icon: const Icon(Icons.swap_vert),
                text: getLocalText.s("STUN [UDP]"),
              ),
              Tab(
                icon: const Icon(Icons.network_check),
                text: getLocalText.s("Network Quality"),
              ),
              Tab(
                icon: const Icon(Icons.speed_outlined),
                text: getLocalText.s("Speed Test"),
              ),
              Tab(
                icon: const Icon(Icons.straighten),
                text: getLocalText.s("Path MTU"),
              ),
            ],
          ),
        ),
        body: FocusSafeTabBarView(
          children: [
            UrlCheckTab(homeController: homeController),
            StunTab(homeController: homeController),
            NetworkQualityTab(homeController: homeController),
            SpeedTestScreen(homeController: homeController, embedded: true),
            const PathMtuTab(),
          ],
        ),
      ),
    );
  }
}
