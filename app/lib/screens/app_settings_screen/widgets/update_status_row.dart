import 'dart:async';

import 'package:flutter/material.dart';

import '../../../services/relative_time.dart';
import '../../../services/settings_storage.dart';
import '../../../services/update_checker.dart';
import '../../../services/version_info.dart';
import '../../../services/l10n/locale_controller.dart';
import '../../../widgets/blocks.dart';

/// Строка «Check now» с итогом прошлой проверки под Updates-toggle. Подписан на
/// `UpdateChecker.latest` чтобы при успешном fetch'е результат сразу
/// отрендерился.
class UpdateStatusRow extends StatefulWidget {
  const UpdateStatusRow({super.key});

  @override
  State<UpdateStatusRow> createState() => _UpdateStatusRowState();
}

class _UpdateStatusRowState extends State<UpdateStatusRow> {
  DateTime? _lastCheck;
  bool _checking = false;
  String? _resultLine;

  @override
  void initState() {
    super.initState();
    unawaited(_loadLastCheck());
  }

  Future<void> _loadLastCheck() async {
    final dt = await SettingsStorage.getLastUpdateCheck();
    if (mounted) setState(() => _lastCheck = dt);
  }

  Future<void> _checkNow() async {
    setState(() {
      _checking = true;
      _resultLine = null;
    });
    final result = await UpdateChecker.I.forceCheck(
      localVersion: VersionInfo.I.version,
    );
    final dt = await SettingsStorage.getLastUpdateCheck();
    if (!mounted) return;
    // §279 — screen-local transient render (mounted-гейт выше): строка живёт
    // до следующего чека, смену локали не переживает сознательно.
    setState(() {
      _checking = false;
      _lastCheck = dt;
      switch (result.kind) {
        case UpdateCheckKind.newer:
          _resultLine = getLocalText.s(1, "%s available", result.info!.tag);
        case UpdateCheckKind.upToDate:
          _resultLine = getLocalText.s("You're up to date");
        case UpdateCheckKind.failed:
          _resultLine = getLocalText.s("Check failed: %s", result.message ?? '');
        case UpdateCheckKind.skipped:
          _resultLine = null;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final lastCheckText = _lastCheck == null
        ? getLocalText.s("Last check: never")
        : getLocalText.s("Last check: %s",
            relativeTime(DateTime.now(), _lastCheck!));
    return BlockRow(
      title: getLocalText.s("Check now"),
      subtitle: _resultLine ?? lastCheckText,
      onTap: _checking ? null : _checkNow,
      trailing: SizedBox.square(
        dimension: 24,
        child: _checking
            ? const Padding(
                padding: EdgeInsets.all(3),
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Icon(Icons.refresh,
                color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    );
  }
}
