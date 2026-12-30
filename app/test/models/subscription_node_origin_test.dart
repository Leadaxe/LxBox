// Записи конфига знают, пришёл ли узел из подписки или заведён человеком.
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/parser/parse_all.dart';
import 'package:lxbox/services/parser/body_decoder.dart';

import '../parser/engine_test_setup.dart';

void main() {
  setUpAll(loadEngineSections);

  const body = '{"outbounds":[{"type":"ssh","tag":"a","server":"a.example",'
      '"server_port":22,"user":"u","detour":"b"},{"type":"socks","tag":"b",'
      '"server":"b.example","server_port":1080}]}';

  List<NodeSpec> parse() => parseAll(decode(body));

  SubscriptionServers subscription(List<NodeSpec> nodes) => SubscriptionServers(
        id: 's',
        name: 's',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        url: 'https://example.com/s',
        nodes: nodes,
      );

  test('узел подписки и звенья его цепочки помечены, свой — нет', () {
    final own = parse();
    final sub = subscription(parse()).nodes;
    Iterable<bool> marks(List<NodeSpec> nodes) => [
          for (final n in nodes)
            for (final e in n.getEntries(null).all) e.fromSubscription,
        ];
    expect(marks(own), isNotEmpty);
    expect(marks(own), everyElement(isFalse));
    expect(marks(sub), everyElement(isTrue));
    expect(marks(subscription(parse()).copyWith(name: 'x').nodes),
        everyElement(isTrue));
  });
}
