[English](consent.md) · [Русский](consent.ru.md)

# Согласие — вопрос, два переключателя, «See what is sent», «Delete my data»

Человек сам решает, отправлять ли статистику и как; всё, что он решил, живёт
в одном блоке настроек.

| Поле | Значение |
|------|----------|
| Фича | [034-USAGE_STATISTICS](../FEATURE.ru.md) |
| Обещания | P1 P2 P4 P8 |
| Состояние | ✍ черновик, 2026-12-13; не реализовано |

## Что делает

Спрашивает один раз, хранит ответ в двух переключателях, показывает ту самую
сводку, которая ушла бы сейчас, и по просьбе удаляет отправленное.

## Блок в настройках

```
Usage statistics

[ ] Share usage statistics
    Once a day: app version, Android version, language, which features
    are on and what failed. A random ID, not linked to you.
    Privacy policy

[✓] Send only through the VPN or proxy
    Never send from your real address.

    See what is sent
    Delete my data
```

- **Share usage statistics** — по умолчанию выключен, в любом канале
  установки.
- **Send only through the VPN or proxy** — по умолчанию включён; серый, пока
  выключен первый. Действует одинаково во всех режимах, в том числе «только
  прокси», и есть только в настройках.
- **Privacy policy** открывает раздел политики о статистике.
- **See what is sent** открывает экран со сводкой, которая ушла бы сейчас:
  сверху — расшифровка по словарю (`Auto groups, Fastest: 1`), под ней —
  точный JSON. Доступен и при выключенном первом переключателе: показывает,
  что ушло бы в первой сводке, по последним двум суткам; ничего не
  отправляется.
- **Delete my data** просит сервер удалить всё, что хранится под текущим
  идентификатором, затем стирает идентификатор и накопленное на телефоне.
  Подтверждение: **Delete the statistics sent from this device?** [Cancel]
  [Delete]. Если запрос сейчас не уходит: **Could not reach the server. Try
  again with the VPN on.**

## Разовый вопрос

Новая установка видит его при первом запуске, после вопроса о проверке
обновлений; обновившиеся — один раз при первом запуске новой версии. Закрыть
кнопкой «Назад» — то же, что Skip.

```
Share usage statistics?

Once a day, while the VPN is on, L×Box sends the app version, Android
version, language, which features are on and what failed. A random ID,
not linked to you. No server addresses, no subscriptions, no sites.

See what is sent                                   [Skip]  [Share]
```

## Правила и инварианты

- Включение **Share usage statistics** создаёт новый идентификатор;
  выключение стирает его и обрезает счётчики на телефоне до двух последних
  суток.
- Слово «anonymous» не используется: с постоянным идентификатором данные
  псевдонимные.
- Новая запись словаря в новой версии вопрос заново не поднимает.
- Вопрос появляется только в версии, выпущенной, когда сервер статистики уже
  принимает сводки, и сначала в бете: задаётся он один раз, тратить его на
  мёртвый адрес нельзя.

## Границы

- Декларации в магазинах и текст политики конфиденциальности заполняются вне
  приложения.

## Ревизии

| # | Ревизия | Статус | Кратко |
|---|---|---|---|
| 1 | [Usage statistics (opt-in)](../../../tasks/809-usage-statistics.md) | Черновик | Блок в настройках, разовый вопрос, «See what is sent», «Delete my data» |
