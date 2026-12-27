import '../../controllers/home_controller.dart';
import '../../controllers/subscription_controller.dart';
import '../rule_set_auto_updater.dart';
import '../subscription/auto_updater.dart';

/// Singleton-хранилище ссылок на long-lived контроллеры приложения.
/// Биндится в `HomeScreen.initState` после создания HomeController/
/// SubscriptionController. Handlers получают Registry внутри [DebugContext].
///
/// Поля nullable: до первой инициализации handlers бросают
/// [Conflict('controller not ready')] — сервер ещё мог стартануть раньше
/// чем UI догрузился, это ожидаемое состояние.
class DebugRegistry {
  DebugRegistry._();
  static final DebugRegistry I = DebugRegistry._();

  /// Тот же набор с другим контроллером источников: проба правки на копии
  /// настроек.
  factory DebugRegistry.withSub(
          DebugRegistry base, SubscriptionController sub) =>
      DebugRegistry._()
        ..home = base.home
        ..sub = sub
        ..autoUpdater = base.autoUpdater
        ..ruleSetAutoUpdater = base.ruleSetAutoUpdater;

  HomeController? home;
  SubscriptionController? sub;
  AutoUpdater? autoUpdater;

  /// 027F — проход наборов правил по просьбе будильника (окно свёрнуто).
  RuleSetAutoUpdater? ruleSetAutoUpdater;

  bool get ready => home != null && sub != null;
}
