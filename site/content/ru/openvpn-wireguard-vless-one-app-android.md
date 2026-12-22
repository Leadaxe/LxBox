---
title: OpenVPN, WireGuard, VLESS и Tailscale в одном приложении
desc: Как добавить сервер OpenVPN в L×Box на Android рядом с WireGuard, VLESS и Tailscale: файл .ovpn в виде JSON для sing-box, пример, проверка и ограничения.
card: Сервер OpenVPN добавляется в виде JSON и работает в одном приложении с WireGuard, VLESS и Tailscale.
route: телефон → OpenVPN → роутер или офис | телефон → WireGuard или VLESS → интернет | телефон → tailnet
topic: protocols
kind: case
order: 240
date: 2026-12-22
related: work-vpn-anyconnect-and-personal-vpn-android, tailscale-and-wireguard-android, vless-over-warp-android
---
# Можно ли держать OpenVPN, WireGuard, VLESS и Tailscale в одном приложении на Android?

Да, с одним неудобством: файлы `.ovpn` L×Box не открывает. Сервер OpenVPN добавляется в виде JSON
в формате ядра sing-box. JSON составляют один раз по строкам своего `.ovpn`, дальше это такая же
запись в списке, как остальные.

Это пригодится, если старый роутер или офис умеют только OpenVPN, а остальные ваши серверы —
WireGuard или VLESS. Android держит
[одну активную службу VPN](https://developer.android.com/develop/connectivity/vpn), и отдельные
приложения вытесняли бы друг друга.

## Что работает

В ядре есть
[клиент OpenVPN](https://sing-box.sagernet.org/configuration/endpoint/openvpn-client/). Он умеет:

- UDP и TCP, несколько адресов сервера по очереди;
- `tls-auth`, `tls-crypt` и `tls-crypt-v2`;
- вход по сертификатам, по логину и паролю или по тому и другому вместе;
- сжатие;
- маршруты и DNS, которые передаёт сервер.

## Файл .ovpn и тот же сервер в JSON

Файл:

```
client
dev tun
proto udp
remote vpn.example.com 1194
remote-cert-tls server
data-ciphers AES-256-GCM:AES-128-GCM
cipher AES-256-CBC
auth SHA256
auth-user-pass
key-direction 1
<ca> … </ca>
<cert> … </cert>
<key> … </key>
<tls-auth> … </tls-auth>
```

JSON:

```
{
  "type": "openvpn-client",
  "tag": "office-openvpn",
  "server": "vpn.example.com",
  "server_port": 1194,
  "network": "udp",
  "username": "user",
  "password": "password",
  "tls": {
    "certificate": ["-----BEGIN CERTIFICATE-----", "…", "-----END CERTIFICATE-----"],
    "client_certificate": ["-----BEGIN CERTIFICATE-----", "…", "-----END CERTIFICATE-----"],
    "client_key": ["-----BEGIN PRIVATE KEY-----", "…", "-----END PRIVATE KEY-----"],
    "control_wrap": {
      "type": "tls_auth",
      "key": ["-----BEGIN OpenVPN Static key V1-----", "…", "-----END OpenVPN Static key V1-----"],
      "direction": "client"
    }
  },
  "data_ciphers": ["AES-256-GCM", "AES-128-GCM"],
  "data_ciphers_fallback": "AES-256-CBC",
  "auth": "SHA256"
}
```

Каждая строка сертификата или ключа — отдельная строка списка.

| В `.ovpn` | В JSON |
|---|---|
| `remote адрес порт` | `server`, `server_port` |
| несколько строк `remote` | `servers` — список из `server`, `server_port`, `network` |
| `proto udp`, `proto tcp` | `network`: `udp` или `tcp` |
| `<ca>`, `<cert>`, `<key>` | `tls.certificate`, `tls.client_certificate`, `tls.client_key` |
| `<tls-auth>` и `key-direction 1` | `tls.control_wrap`, тип `tls_auth`, направление `client` |
| `<tls-crypt>` | `tls.control_wrap`, тип `tls_crypt`, без направления |
| `cipher` | `data_ciphers_fallback` |

`remote-cert-tls server` — значение ядра по умолчанию, поле для него не нужно. Что означает каждая
строка `.ovpn`, написано в
[руководстве OpenVPN](https://openvpn.net/community-docs/community-articles/openvpn-2-6-manual/).

## Шаги в L×Box

Названия кнопок — из английского интерфейса.

1. Откройте **≡ → Subscriptions & proxy**, нажмите **⋮ → Add server…** и перейдите на вкладку
   **Paste JSON**.
2. Вставьте JSON и нажмите **Add**.
3. Чтобы пустить через OpenVPN весь трафик, выберите этот сервер на главном экране.
4. Чтобы открывать только сеть за ним, зайдите в сервер и на вкладке **Node** включите
   **Only its own networks**. Затем проверьте, что в **Routing → Rules** включено
   **Tunnel routes**. Остальное продолжит идти через
   [сервер, выбранный в Направлении](guide:серверы-ведут-трафик-только-через-направления).
5. Нажмите **Start**.

Конфиги WireGuard и ссылки VLESS добавляются через **⋮ → Paste from clipboard**, а у Tailscale
своя вкладка в **Add server…**.

## Как проверить

Откройте адрес за сервером OpenVPN и нажмите на соединение в **Statistics**: там указан сервер.
Если это ваш общий выход, вкладка **Diagnostics** сервера
[отправит через него проверочный запрос](guide:вкладка-diagnostics-отправляет-проверочный-запрос-через-один-узел).
При включённом **Only its own networks** вместо пинга стоит `no route`, это норма.

## Ограничения и частые ошибки

**`cipher` перенесён как есть.** В JSON поле с таким именем относится к режиму статического ключа.
При входе по сертификатам нужно `data_ciphers_fallback`.

**Пути к файлам.** Строка вида `ca ca.crt` указывает на файл рядом с конфигом. На телефоне его
нет: вставьте содержимое.

**`dev tap` не работает.** Ядро поддерживает только `tun`. Контейнеры PKCS#12 и маскировка
`scramble` тоже не поддерживаются.

**В JSON лежат ваши ключ и пароль.** Составляйте его на своём устройстве и не вставляйте в
онлайн-сервисы.

Для офиса с AnyConnect или FortiGate вместо JSON есть форма:
[рабочий и личный VPN одновременно](case:work-vpn-anyconnect-and-personal-vpn-android). Как
разделить два туннеля, по шагам показано в статье
[Tailscale и WireGuard вместе](case:tailscale-and-wireguard-android). В руководстве описано
[добавление одного сервера](guide:одиночный-сервер--одна-запись-добавленная-вручную).
