import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/builder/node_successor.dart';

import '../contract_paths.dart';

// Корпус `successor` (контракт 1.1.254): узлы конфига → новая форма под ядро
// цели. Тот же корпус гоняет лаунчер (`core/build/successor_test.go`).
// Обратный ход L×Box не нужен: конфиг прошлой версии приложения до старта
// пересобирается, а ядро приходит вместе с приложением.
void main() {
  setUpAll(loadTestRegistry);

  final dir = Directory('$kVendorRoot/corpus/successor');
  if (!dir.existsSync()) {
    test('корпус successor', () {}, skip: 'нет app/contract');
    return;
  }
  final cases = [
    for (final f in dir.listSync().whereType<File>())
      if (f.path.endsWith('.config.json'))
        f.path.substring(0, f.path.length - '.config.json'.length),
  ]..sort();

  test('корпус не пуст', () => expect(cases, isNotEmpty));

  for (final path in cases) {
    test(path.split('/').last, () {
      Map<String, dynamic> read(String suffix) =>
          jsonDecode(File('$path$suffix').readAsStringSync())
              as Map<String, dynamic>;
      final input = read('.config.json');
      final config = input['config'] as Map<String, dynamic>;
      final lost =
          promoteNodes(config, coreVersion: input['core'] as String).lost;
      expect(
        [for (final l in lost) [l.tag, l.warning.path, l.warning.code]],
        input['notes'] ?? isEmpty,
      );
      expect(config, read('.expected.json'));
    });
  }
}
