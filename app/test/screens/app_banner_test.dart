import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/home_state.dart';
import 'package:lxbox/screens/home/widgets/app_banner.dart';
import 'package:lxbox/services/source_update_notice.dart';

/// §116 — `activeBanners` это чистая проекция состояния → список плашек.
/// Тестируем маппинг каждого guard'а и взаимные исключения.
void main() {
  final actions = BannerActions(
    onRebuild: () {},
    onConfirmStop: () {},
    onClearError: () {},
    onShareCrash: () {},
    onDismissCrash: () {},
    onShowCoreRejected: () {},
    onDismissCoreRejected: () {},
  );

  Set<String> keys(
    HomeState s, {
    bool configDirty = false,
    bool busy = false,
    bool crashPending = false,
  }) =>
      activeBanners(s,
              configDirty: configDirty,
              busy: busy,
              crashPending: crashPending,
              actions: actions)
          .map((b) => b.key)
          .toSet();

  AppBanner byKey(
    HomeState s,
    String key, {
    bool configDirty = false,
    bool busy = false,
    bool crashPending = false,
  }) =>
      activeBanners(s,
              configDirty: configDirty,
              busy: busy,
              crashPending: crashPending,
              actions: actions)
          .firstWhere((b) => b.key == key);

  group('§116 activeBanners', () {
    test('пустое состояние → нет плашек', () {
      expect(keys(HomeState()), isEmpty);
    });

    // §316 — плашка про краш ядра приходит не из HomeState (файловая
    // система + storage-отметка), поэтому передаётся отдельным флагом.
    test('crashPending → core_crash с крестиком (dismiss = «больше не надо»)',
        () {
      expect(keys(HomeState(), crashPending: true), {'core_crash'});
      final b = byKey(HomeState(), 'core_crash', crashPending: true);
      expect(b.palette, BannerPalette.error);
      expect(b.onTap, isNotNull, reason: 'тап = поделиться репортом');
      expect(b.onDismiss, isNotNull, reason: 'крестик гасит плашку навсегда');
      expect(b.autoDismiss, isNull,
          reason: 'не таймер: гаснет только явным действием юзера');
    });

    test('core_crash сосуществует с остальными плашками', () {
      final s = HomeState(configLoadError: true);
      expect(keys(s, crashPending: true), {'core_crash', 'config_load_error'});
    });

    test('configDirty && !busy → settings_changed', () {
      expect(keys(HomeState(), configDirty: true), {'settings_changed'});
    });

    test('configDirty && busy → плашки нет (idle-guard)', () {
      expect(keys(HomeState(), configDirty: true, busy: true), isEmpty);
    });

    test('tunnelUp + configChangedNeedRestart + !configDirty → restart', () {
      final s = HomeState(
        tunnel: TunnelStatus.connected,
        configChangedNeedRestart: true,
      );
      expect(keys(s), {'restart'});
    });

    test('restart НЕ показывается при configDirty (сначала Apply)', () {
      final s = HomeState(
        tunnel: TunnelStatus.connected,
        configChangedNeedRestart: true,
      );
      // configDirty=true перебивает restart → только settings_changed.
      expect(keys(s, configDirty: true), {'settings_changed'});
    });

    test('§338 restart подавлен на окно autoApplying (§667 — из state)', () {
      final s = HomeState(
        tunnel: TunnelStatus.connected,
        configChangedNeedRestart: true,
      );
      expect(keys(s.copyWith(autoApplying: true)), isEmpty,
          reason: 'reload вот-вот случится сам — звать юзера нельзя');
      // Окно закрылось (reload сорвался, флаг не снят) → честный fallback.
      expect(keys(s), {'restart'});
    });

    // 801 — расхождение только от загрузок подписок: флаг честный, плашки нет.
    test('801 restartQuiet гасит restart, флаг не трогает', () {
      final s = HomeState(
        tunnel: TunnelStatus.connected,
        configChangedNeedRestart: true,
        restartQuiet: true,
      );
      expect(keys(s), isEmpty);
      expect(keys(s.copyWith(restartQuiet: false)), {'restart'});
      // Видимая плашка «Settings changed» от правки человека — как прежде.
      expect(keys(s, configDirty: true), {'settings_changed'});
    });

    // VPN остановлен, потому что ядро не поднялось: красная плашка сверху с
    // причиной, крестик снимает; при поднятом VPN её нет.
    test('core_stopped: причина сверху, крестик, при поднятом VPN нет', () {
      var dismissed = 0;
      const reason = 'Stopped: Failed to start service: start or reload service: '
          'initialize outbound[81] vless[bad]: create client transport';
      List<AppBanner> banners(HomeState s, String coreStop) =>
          activeBanners(s,
              configDirty: false,
              busy: false,
              coreStop: coreStop,
              actions: BannerActions(
                onRebuild: () {},
                onConfirmStop: () {},
                onClearError: () {},
                onShareCrash: () {},
                onDismissCrash: () {},
                onShowCoreRejected: () {},
                onDismissCoreRejected: () {},
                onDismissCoreStop: () => dismissed++,
              ));
      expect(banners(HomeState(), ''), isEmpty);
      final b = banners(HomeState(), reason).single;
      expect(b.key, 'core_stopped');
      expect(b.message, reason);
      expect(b.palette, BannerPalette.error);
      b.onDismiss!();
      expect(dismissed, 1);
      expect(
          banners(HomeState(tunnel: TunnelStatus.connected), reason), isEmpty);
    });

    // 801 (часть 2) — плашка автообновления: синяя, тап и крестик гасят,
    // текст называет, что обновилось.
    test('801 source_updated: тексты, палитра, тап и крестик скрывают', () {
      final n = SourceUpdateNotice.I..clear();
      var dismissed = 0;
      List<AppBanner> banners() => activeBanners(HomeState(),
          configDirty: false,
          busy: false,
          sourceUpdate: n,
          actions: BannerActions(
            onRebuild: () {},
            onConfirmStop: () {},
            onClearError: () {},
            onShareCrash: () {},
            onDismissCrash: () {},
            onShowCoreRejected: () {},
            onDismissCoreRejected: () {},
            onDismissSourceUpdate: () => dismissed++,
          ));
      expect(banners(), isEmpty);

      n.reportSubscriptions(24);
      var b = banners().single;
      expect(b.key, 'source_updated');
      expect(b.palette, BannerPalette.info);
      expect(b.message, 'Subscriptions updated: 24 servers');
      b.onTap!();
      b.onDismiss!();
      expect(dismissed, 2);

      n.reportRuleSets();
      expect(banners().single.message,
          'Subscriptions and rule sets updated: 24 servers');

      n.clear();
      n.reportRuleSets();
      expect(banners().single.message, 'Rule sets updated');
      n.reportSubscriptions(1);
      expect(banners().single.message,
          'Subscriptions and rule sets updated: 1 server');

      n.clear();
      expect(banners(), isEmpty);
    });

    test('§338 autoApplying НЕ трогает синюю (там свой busy-гейт)', () {
      expect(keys(HomeState(autoApplying: true), configDirty: true),
          {'settings_changed'});
    });

    test('restart НЕ показывается при выключенном туннеле', () {
      final s = HomeState(configChangedNeedRestart: true);
      expect(keys(s), isEmpty);
    });

    test('configLoadError → config_load_error (error-палитра, рестарт-иконка)',
        () {
      final s = HomeState(configLoadError: true);
      expect(keys(s), {'config_load_error'});
      final b = byKey(s, 'config_load_error');
      expect(b.palette, BannerPalette.error);
      expect(b.autoDismiss, isNull, reason: 'persistent до загрузки');
      expect(b.onTap, isNotNull, reason: 'тап = рестарт');
    });

    test('§166 — lastError НЕ даёт баннер (перенесён в SnackBar снизу)', () {
      // §166: ошибки (вкл. пинг) рисуются всплывашкой снизу, не верхним
      // красным баннером. activeBanners больше не содержит last_error.
      final s = HomeState(lastError: const RawMsg('boom'));
      final list = activeBanners(s,
          configDirty: false, busy: false, actions: actions);
      expect(list.where((b) => b.key == 'last_error'), isEmpty,
          reason: 'last_error-баннер убран в §166');
    });

    test('§166 — несколько условий → стабильный порядок (без last_error)', () {
      final s = HomeState(
        tunnel: TunnelStatus.connected,
        configChangedNeedRestart: true,
        configLoadError: true,
        lastError: const RawMsg('boom'),
      );
      final list = activeBanners(s,
          configDirty: false, busy: false, actions: actions);
      // last_error больше не баннер (§166) → остаются только actionable плашки.
      expect(list.map((b) => b.key).toList(),
          ['restart', 'config_load_error']);
    });
  });
}
