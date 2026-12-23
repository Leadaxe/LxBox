// Тело подписки без charset в Content-Type читается как UTF-8.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:lxbox/services/subscription/sources.dart';

void main() {
  const text = 'vless://u@h:443#🇪🇪 Таллин';

  String body(List<int> bytes, String? type) => subscriptionBodyText(
      http.Response.bytes(bytes, 200,
          headers: {'content-type': ?type}));

  test('без charset и без заголовка — UTF-8', () {
    expect(body(utf8.encode(text), 'text/plain'), text);
    expect(body(utf8.encode(text), null), text);
  });

  test('названный charset действует, не-UTF-8 читается как раньше', () {
    expect(body(latin1.encode('é'), 'text/plain; charset=iso-8859-1'), 'é');
    expect(body(latin1.encode('é'), 'text/plain'), 'é');
  });
}
