import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/services/rule_hits_poller.dart';

/// Опрос счётчиков правил экрана статистики не идёт, пока приложение
/// свёрнуто, и возобновляется при возврате.
void main() {
  testWidgets('poll stops in background and resumes on return', (tester) async {
    final binding = tester.binding;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final home = HomeController();
    addTearDown(home.dispose);
    final poller = RuleHitsPoller(home);
    addTearDown(poller.dispose);

    poller.setActive(true);
    expect(poller.active, isTrue);

    // Шторка, звонок — не фон.
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(poller.active, isTrue);

    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    expect(poller.active, isFalse);

    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(poller.active, isTrue);

    // Экран закрыли — возврат из фона опрос не поднимает.
    poller.setActive(false);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(poller.active, isFalse);
  });

  testWidgets('screen opened while in background waits for return',
      (tester) async {
    final binding = tester.binding;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    final home = HomeController();
    addTearDown(home.dispose);
    final poller = RuleHitsPoller(home);
    addTearDown(poller.dispose);

    poller.setActive(true);
    expect(poller.active, isFalse);

    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(poller.active, isTrue);
    poller.setActive(false);
  });
}
