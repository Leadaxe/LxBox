import 'package:flutter/material.dart';

import '../../../services/ai_chat/chat_controller.dart';

/// Кнопка ≡ главного экрана. Оранжевая точка — AI-чат ответил или ждёт
/// решения, а его экран закрыт (та же точка стоит у пункта в меню).
class HomeMenuButton extends StatelessWidget {
  const HomeMenuButton({super.key, this.chat});

  final AiChatController? chat;

  @override
  Widget build(BuildContext context) {
    final c = chat ?? AiChatController.I;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) => IconButton(
        icon: Badge(
          isLabelVisible: c.unseen,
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
