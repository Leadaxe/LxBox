import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/contract/body_sanitizer.dart';

/// Контракт 1.1.248 — зеркало `resolveSessionID` ядра и
/// `nodeflow.TestIDSpaceSufficient` лаунчера: те же случаи, те же ответы.
void main() {
  const named = <String, dynamic>{
    'Base62': '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz',
    'hex': '0123456789abcdef',
    'number': '0123456789',
  };
  const min = 2147483648;
  const cases = <(String, String, bool)>[
    ('Base62', '4', false), // 4PDA 22.12.2026: 62^4 < 2^31
    ('Base62', '5', false),
    ('Base62', '6', true),
    ('Base62', '6-8', true),
    ('Base62', '8-4', false), // перевёрнутая пара: нижняя граница 4
    ('hex', '7', false),
    ('hex', '8', true),
    ('number', '9', false),
    ('number', '10', true),
    ('number', '4', false),
    ('base62', '12', true), // регистр значим: литерал из 6 символов
    ('ab', '31', true), // 2^31 ровно — порог включительно
    ('ab', '30', false),
    ('a', '100', false),
    ('абв', '40', false), // не ASCII
    ('Base62', '0', false),
    ('Base62', 'x', false),
    ('Base62', '6-x', false),
    ('Base62', '6 - 8', true),
  ];
  for (final (table, length, want) in cases) {
    test('idSpaceSufficient($table, $length) = $want', () {
      expect(idSpaceSufficient(table, length, named, min), want);
    });
  }
}
