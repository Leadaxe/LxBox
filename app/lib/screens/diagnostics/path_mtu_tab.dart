import 'package:flutter/material.dart';

import '../../widgets/path_mtu_island.dart';
import '../../widgets/safe_bottom.dart';

/// §725 — вкладка Path MTU раздела Diagnostics: тот же остров, что на
/// вкладке Diagnostics узла `direct`. Держит состояние при переключении
/// вкладок (идущий замер не обрывается).
class PathMtuTab extends StatefulWidget {
  const PathMtuTab({super.key});

  @override
  State<PathMtuTab> createState() => _PathMtuTabState();
}

class _PathMtuTabState extends State<PathMtuTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return ListView(
      padding: const EdgeInsets.all(16).withSafeBottom(context),
      children: const [PathMtuIsland()],
    );
  }
}
