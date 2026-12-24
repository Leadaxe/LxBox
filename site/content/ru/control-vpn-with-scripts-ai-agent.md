---
title: Управление VPN из скрипта или ИИ-агентом: локальный HTTP API
desc: Включить и выключить VPN, узнать состояние и причину, почему сайт не открывается, из скрипта или через ИИ-агента: локальный HTTP API с токеном.
card: Локальный HTTP API с токеном на телефоне и на компьютере. Готовые запросы для curl и то, что нужно передать ИИ-агенту.
route: Скрипт или ИИ-агент → 127.0.0.1 с токеном → VPN-клиент
topic: flexibility
kind: article
order: 980
date: 2026-12-22
related: automate-vpn-tasker-wifi, vpn-quick-toggle-tile-autostart-android, custom-sing-box-options-android-mixins
---
# Можно ли управлять VPN из скрипта или поручить это ИИ-агенту?

Да. У [L×Box](https://github.com/Leadaxe/LxBox/blob/main/README.ru.md) на Android и у
[Sing-Box Launcher](https://github.com/Leadaxe/singbox-launcher/blob/main/README.ru.md) на компьютере
есть локальный HTTP API. По умолчанию он выключен, слушает только `127.0.0.1` и требует токен в
запросах. Скрипт обращается к нему через `curl`, а ИИ-агент, который умеет выполнять команды,
пользуется теми же запросами. Названия кнопок даны по английскому интерфейсу.

| | L×Box на телефоне | Sing-Box Launcher на компьютере |
|---|---|---|
| Где включить | **App Settings → Diagnostics → Developer → Debug API** | **Settings → Debug API (localhost)** |
| Порт по умолчанию | 9269 | 9263 |
| Как достучаться с компьютера | через `adb forward` | напрямую на том же компьютере |
| Все запросы | [справочник L×Box](https://github.com/Leadaxe/LxBox/blob/main/docs/api/debug-api-reference.md) | [справочник лаунчера](https://github.com/Leadaxe/singbox-launcher/blob/main/docs/API.ru.md) |

## На компьютере

1. Откройте **Settings**, включите **Debug API (localhost)** и нажмите **Copy token**.
2. Положите токен в переменную и проверьте связь:

```bash
export TOKEN="<paste-here>"
export API="http://127.0.0.1:9263"
curl -s "$API/ping"
curl -s -H "Authorization: Bearer $TOKEN" "$API/state" | jq
```

3. Отправьте нужный запрос. Эти обновляют подписки, выключают и включают VPN и считают соединения за
   последние 30 секунд:

```bash
curl -s -X POST -H "Authorization: Bearer $TOKEN" "$API/action/update-subs"
curl -s -X POST -H "Authorization: Bearer $TOKEN" "$API/action/stop"
curl -s -X POST -H "Authorization: Bearer $TOKEN" "$API/action/start"
curl -s -H "Authorization: Bearer $TOKEN" "$API/traffic/live?last=30s" | jq '.events | length'
```

Ответ форматирует `jq`, это [отдельная программа](https://jqlang.org/).

Для ИИ-агента нажмите **Copy API info**. Лаунчер скопирует одним блоком адрес, токен и ссылку на
документацию. API описывает себя сам: `GET /help` возвращает список запросов с пояснениями, и агенту
не приходится угадывать.

## На телефоне

1. В L×Box откройте **App Settings → Diagnostics → Developer**, включите **Debug API** и скопируйте
   токен.
2. Включите на телефоне отладку по USB и подключите его к компьютеру. Как это сделать, написано
   [на странице adb](https://developer.android.com/tools/adb).
3. Пробросьте порт и отправляйте запросы с компьютера:

```bash
adb forward tcp:9269 tcp:9269
TOK="<token>"
BASE="http://127.0.0.1:9269"
HDR="Authorization: Bearer $TOK"

# почему сайт не открывается в этом приложении
curl -s -X POST -H "$HDR" -H "Content-Type: application/json" \
  -d '{"url":"https://example.com","app":"org.example.chat"}' "$BASE/assistant/check-url"

# состояние телефона одним ответом
curl -s -H "$HDR" "$BASE/assistant/overview"

# пересобрать конфиг и перезапустить VPN
curl -s -X POST -H "$HDR" "$BASE/action/reload-vpn"
```

Первый запрос проходит соединение по шагам: DNS, маршрут, туннель, TLS и HTTP. В ответе назван шаг,
на котором оно остановилось. Агенту это пригодится, когда он разбирает,
[почему сайт не открывается через VPN](case:site-not-opening-through-vpn-android).

## Ассистент на самом телефоне

L×Box отдаёт функции ассистентам и через Android
[AppFunctions](https://developer.android.com/ai/appfunctions). Для них нужен Android 16 или новее, и
эта часть экспериментальная: на большинстве устройств голосовой запрос пока не доходит до L×Box.
Управляют ею два переключателя в **App Settings → Automation → AI assistants**: **AI assistant
control** и **Let assistants change settings**. Оба по умолчанию выключены.

Конфиг, ключи, ссылки подписок и журналы ассистент не получает, добавлять и удалять серверы не может.
Все функции перечислены
[в документе про ассистентов](https://github.com/Leadaxe/LxBox/blob/main/docs/AI_ASSISTANT.ru.md).

Чтобы включать VPN по Wi-Fi или по времени, ни API, ни компьютер не нужны: смотрите
[автоматизацию через Tasker](case:automate-vpn-tasker-wifi).

## Как проверить

- `curl -s "$API/ping"` на компьютере отвечает `{"ok":true}`.
- Ответ `GET /state` меняется после включения и выключения VPN.
- Запрос с неверным токеном получает `401`. В этом случае скопируйте токен заново.

## Ограничения и частые ошибки

- **Токен открывает клиент целиком.** Тот, у кого он есть, может менять настройки. В лаунчере
  `/state/full` возвращает всю конфигурацию вместе с ключами серверов. Давайте токен агенту, только
  если готовы показать ему эти данные.
- **Токен утёк.** Нажмите **Regenerate**, старый перестанет работать.
- **Телефон отвечает Connection refused.** Повторите `adb forward` после переподключения кабеля и
  проверьте, что Debug API включён.
- **Нужно обратиться к лаунчеру с другого компьютера.** Сеть он не слушает. Поможет
  [SSH-туннель](https://man.openbsd.org/ssh): `ssh -L 9263:127.0.0.1:9263 user@host`.
- **Запроса для смены сервера на своём компьютере в API лаунчера нет.** Сервер выбирают в окне или в трее.
- **Готового MCP-сервера в комплекте нет.** API работает по обычному HTTP, обернуть его в инструмент
  [MCP](https://modelcontextprotocol.io/) можно самому.
- **Закончили работу.** Выключите Debug API. Переключатели ассистента на телефоне от него не зависят.
