import 'dart:async';

import 'package:flutter/foundation.dart';

import 'chat_client.dart';
import 'model_path.dart';

/// Ответ сервера чата на «есть ли связь».
final class AiServerProbe {
  const AiServerProbe(
      {required this.ok,
      required this.url,
      this.took = Duration.zero,
      this.backup = false});

  final bool ok;

  /// Адрес, который ответил; не ответил никто — основной.
  final String url;
  final Duration took;

  /// Ответил только запасной путь.
  final bool backup;
}

/// Ответ модели: чем кончилось, сколько думала, каким путём шёл запрос, если
/// не дошёл.
typedef AiModelProbe = ({
  AiChatReply reply,
  Duration? took,
  Future<AiModelPath>? lostPath,
});

/// «Проверить»: сервер чата и своя модель, у каждого свой путь. Строки
/// появляются по готовности, путь дописывается к готовой.
class AiLinkCheck extends ChangeNotifier {
  AiLinkCheck({
    required this.probeServer,
    this.findPath = AiModelPath.find,
  });

  final Future<AiServerProbe> Function() probeServer;
  final Future<AiModelPath> Function(String url) findPath;

  bool _running = false;
  bool get running => _running;

  /// Проверяется ли модель: в режиме промокода её нет.
  bool withModel = false;

  AiServerProbe? server;
  AiModelPath? serverPath;
  AiModelProbe? model;
  AiModelPath? modelPath;

  /// Модель не проверяли: спрашивает её сервер, а связи с ним нет.
  bool get modelSkipped => withModel && server?.ok == false;

  /// Номер прогона: путь прошлого к новым строкам не относится.
  int _run = 0;
  bool _gone = false;

  /// Введённое изменили: прошлый итог не о нём.
  void clear() {
    if (_running) return;
    _run++;
    server = null;
    serverPath = null;
    model = null;
    modelPath = null;
    _tell();
  }

  /// [modelUrl] — адрес поставщика, для пути. Второй прогон, пока идёт первый,
  /// не начинается: проверка модели тратит запрос с ключа человека.
  Future<void> run({
    Future<AiModelProbe> Function()? askModel,
    String modelUrl = '',
  }) async {
    if (_running) return;
    clear();
    _running = true;
    withModel = askModel != null;
    final run = _run;
    _tell();
    try {
      final s = server = await probeServer();
      _tell();
      _path(run, findPath(s.url), (p) => serverPath = p);
      // Экран уже закрыли — модель не спрашивать.
      if (askModel != null && s.ok && !_gone) {
        final m = model = await askModel();
        _tell();
        _path(run, m.lostPath ?? findPath(modelUrl), (p) => modelPath = p);
      }
    } finally {
      _running = false;
      _tell();
    }
  }

  void _path(int run, Future<AiModelPath> path, void Function(AiModelPath) set) {
    unawaited(path.then((p) {
      if (run != _run) return;
      set(p);
      _tell();
    }));
  }

  void _tell() {
    if (!_gone) notifyListeners();
  }

  @override
  void dispose() {
    _gone = true;
    super.dispose();
  }
}
