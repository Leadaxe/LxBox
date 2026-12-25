import 'package:flutter/material.dart';

import '../../../services/ai_chat/chat_controller.dart';
import '../../../services/lxbox_chat/lxbox_chat.dart';

/// Кнопка ≡ главного экрана. Оранжевая точка — помощник ответил или ждёт
/// решения в разговоре, которого человек с тех пор не видел, или есть новое в
/// чате «L×Box» (та же точка стоит у пункта в меню).
class HomeMenuButton extends StatelessWidget {
  const HomeMenuButton({super.key, this.chat});

  final AiChatController? chat;

  @override
  Widget build(BuildContext context) {
    final c = chat ?? AiChatController.I;
    return ListenableBuilder(
      listenable: Listenable.merge([c, LxboxChat.I]),
      builder: (context, _) => IconButton(
        icon: Badge(
          isLabelVisible: c.unseenAnywhere ||
              LxboxChat.I.unseen ||
              c.letters.unseen,
          smallSize: 9,
          backgroundColor: Colors.orange,
          child: const Icon(Icons.menu),
        ),
        tooltip: MaterialLocalizations.of(context).openAppDrawerTooltip,
        onPressed: () => Scaffold.of(context).openDrawer(),
      ),
    );
  }
}
