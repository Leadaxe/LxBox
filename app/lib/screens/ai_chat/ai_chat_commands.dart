import 'package:flutter/material.dart';

import '../../services/ai_chat/chat_controller.dart';
import '../../services/l10n/locale_controller.dart';

/// Команда, набранная в поле сообщения после «/». Ни в переписку, ни на сервер
/// она не попадает.
enum AiCommand {
  compact(Icons.compress, ['compact', 'compress', 'сжать']),
  end(Icons.check_circle_outline, ['end', 'close', 'finish', 'закончить']);

  const AiCommand(this.icon, this._names);

  final IconData icon;

  /// Первое — главное, его и видно в списке.
  final List<String> _names;

  String get command => '/${_names.first}';

  /// Подходящие к [text]. «/» не первым знаком, путь, адрес и незнакомое слово
  /// — обычный текст.
  static List<AiCommand> of(String text) {
    if (!text.startsWith('/')) return const [];
    final typed = text.substring(1).trimRight().toLowerCase();
    return [
      for (final c in values)
        if (c._names.any((n) => n.startsWith(typed))) c,
    ];
  }

  String get title => switch (this) {
        compact => getLocalText.s("Compress conversation"),
        end => getLocalText.s("End conversation"),
      };

  String get says => switch (this) {
        compact => getLocalText.s("Compress conversation: the assistant will remember the main things"),
        end => title,
      };

  /// Почему сейчас нельзя; `null` — можно.
  AiCommandBlock? block(AiChatController chat) => switch (this) {
        compact => chat.compressBlock,
        end => chat.finishBlock,
      };
}

String aiCommandBlockText(AiCommandBlock b) => switch (b) {
      AiCommandBlock.short => getLocalText.s("Too short so far"),
      AiCommandBlock.busy => getLocalText.s("The assistant is busy"),
      AiCommandBlock.answer => getLocalText.s("Answer the assistant first"),
      AiCommandBlock.ended => getLocalText.s("Already ended"),
    };
