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
    Future<AiModelPath> Function(String url)? findModelPath,
  }) : findModelPath = findModelPath ?? findPath;

  final Future<AiServerProbe> Function() probeServer;
  final Future<AiModelPath> Function(String url) findPath;
  final Future<AiModelPath> Function(String url) findModelPath;

  bool _running = false;
  bool get running => _running;

  /// Проверяется ли модель: в режиме промокода её нет.
  bool withModel = false;

  AiServerProbe? server;
  AiModelPath? serverPath;

  /// Итог по сервису: первая подошедшая модель, нет такой — последняя.
  AiModelProbe? model;
  AiModelPath? modelPath;

  /// Итог у каждой модели и та, которую спрашивают сейчас.
  final Map<String, AiModelProbe> models = {};
  String? asking;

  static bool fits(AiModelProbe? p) => p?.reply.check?['tools'] == true;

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
    models.clear();
    asking = null;
    _tell();
  }

  /// [names] спрашиваются по одной; [enough] — после такого ответа остальных
  /// спрашивать незачем: ключ не принят, связи нет. [modelUrl] — адрес сервиса,
  /// для пути. Второй прогон, пока идёт первый, не начинается: проверка модели
  /// тратит запрос с ключа человека.
  Future<void> run({
    Future<AiModelProbe> Function(String name)? askModel,
    List<String> names = const [],
    bool Function(AiModelProbe)? enough,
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
        for (final name in names) {
          asking = name;
          _tell();
          final m = models[name] = await askModel(name);
          if (!fits(model)) model = m;
          if (_gone || m.lostPath != null || (enough?.call(m) ?? false)) break;
        }
        asking = null;
        _tell();
        if (model case final m?) {
          _path(run, m.lostPath ?? findModelPath(modelUrl), (p) => modelPath = p);
        }
      }
    } finally {
      asking = null;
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
