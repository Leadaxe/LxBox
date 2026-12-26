/// Сохранённая запись, из которой эта версия приложения узла не получает
/// (правило реестра появилось позже записи, текст повреждён): почему и как её
/// назвать. Сама запись не меняется.
library;

import '../../models/node_warning.dart';
import '../../models/server_list.dart';
import 'body_decoder.dart';
import 'parse_all.dart';

final _reasons = Expando<List<NodeWarning>>('unreadableReasons');

/// Причины, по которым у своего сервера [list] нет узла; узел есть — пусто.
List<NodeWarning> unreadableServerReasons(UserServer list) =>
    list.nodes.isNotEmpty
        ? const []
        : _reasons[list] ??= unreadableTextReasons(list.rawBody);

/// То же у члена папки.
List<NodeWarning> unreadableMemberReasons(FolderMember member) =>
    member.node != null
        ? const []
        : _reasons[member] ??= unreadableTextReasons(member.raw);

/// Коды, с которыми разбор отбросил текст [raw]; без кода — «запись не
/// прочитана».
List<NodeWarning> unreadableTextReasons(String raw) {
  final dropped = <NodeWarning>[];
  try {
    parseAll(decode(raw), own: true, dropped: dropped);
  } catch (_) {
    // Причину называет общий код ниже.
  }
  // Одни info-коды строки под именем не дают — причина обязана быть видна.
  return dropped.any((w) => w.severity != WarningSeverity.info)
      ? dropped
      : [const RegistryWarning(code: 'form_unrecognized'), ...dropped];
}

/// Имя такой записи: хранимое [name], иначе `tag` из JSON или имя после `#` у
/// ссылки. Пусто — имени нет: сам текст именем не служит, в нём бывают ключи.
String unreadableName(String name, String raw) {
  if (name.isNotEmpty) return name;
  final text = raw.trim();
  if (text.startsWith('{') || text.startsWith('[')) {
    return _tag.firstMatch(text)?.group(1) ?? '';
  }
  final link = text.split('\n').first.trim();
  final hash = link.contains('://') ? link.indexOf('#') : -1;
  if (hash < 0) return '';
  final tail = link.substring(hash + 1);
  try {
    return Uri.decodeComponent(tail).trim();
  } catch (_) {
    return tail.trim();
  }
}

final _tag = RegExp(r'"tag"\s*:\s*"([^"]+)"');
