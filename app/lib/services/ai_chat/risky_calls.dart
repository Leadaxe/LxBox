/// Вызовы помощника, после которых сервер открывает вход на телефон,
/// запускает на нём программу или пишет в свою папку (`own_access.dart`). О
/// них спрашивают всегда, и при Bypass: имя узла или объявление провайдера,
/// прочитанные моделью, не должны это включать.
library;

import '../own_access.dart';
import 'batch_runner.dart';

Set<OwnAccess> aiOwnAccess(AiCall call) {
  if (call.method == 'GET' || call.method == 'DELETE') return const {};
  final uri = Uri.tryParse(call.api);
  final query = uri?.queryParametersAll.values ?? const [];
  final body = call.body;
  return {
    // Общее разрешение SSH-сервера Tailscale; снять его — обычное изменение.
    if (uri?.path == '/settings/vpn/allow_tailscale_ssh' &&
        !(body is Map && body['enabled'] == false))
      OwnAccess.remoteLogin,
    ...findOwnAccess([call.body, ...query]),
    // Цель миксина называет поле словом, а не ключом объекта.
    if (call.path.startsWith('/mixins'))
      ...ownAccessNamedIn([call.body, ...query]),
  };
}

bool aiAsksRemoteAccess(AiCall call) => aiOwnAccess(call).isNotEmpty;
