# L×Box v2.27.5

**In 2.27.4 the VPN did not start after a new Direction was created (“duplicate outbound/endpoint tag”). Fixed. Nothing has to be repaired by hand: the extra record goes away after the update.**

**В 2.27.4 после создания нового Направления VPN не запускался («duplicate outbound/endpoint tag»). Исправлено. Вручную ничего чинить не нужно: лишняя запись убирается сама после обновления.**

<details open>
<summary><h2>🇬🇧 English</h2></summary>

## 🐞 Fixed

- **The VPN starts again after a new Direction is created.** 2.27.4 stored a new Direction twice, and the core refused such a config. The Direction you set up stays, the extra record is removed. The same for workspaces and for backups made in 2.27.4.
- **After a restore from a backup, subscriptions are requested with the User-Agent and device data from the backup at once.** Before, the old ones were used until the app was restarted, and the first update went to the provider with them. The same when you switch workspaces.
- **Start works again at once after you refuse the VPN permission.** Before, it stayed grey for about 45 seconds.
- **No start error if the system VPN request stays open for more than 30 seconds** and you then accept it.
- **DNS tab:** the badges “rule”, “preset” and “node” and the line “(no DNS rules emitted)” are translated into Russian and Chinese.

## ✨ New

- **A new preset, “China internet segment”.** Chinese sites, the Chinese servers of Microsoft, Apple and games, and Chinese IP ranges go directly. The names of these sites are resolved by a Chinese DNS server: AliDNS or DNSPod. Off by default, you can add it in Routing → Presets.
- **Android TV remote:** the left and right arrows reach the switch and the button inside a row of a list. The button or switch in focus has a visible frame. After the system VPN request the focus returns to Start.

## 🔧 Changed

- **Direction on the home screen is a drop-down list again,** as before 2.27.4. Rules, DNS, detour, chains and groups keep the window with search.
- **A new Direction with both direct and block starts with block** until you choose a server. If the Direction has auto selection or a default server, it starts with that. Directions you already have do not change.
- **Merging a backup on a phone without subscriptions takes the HWID from the backup.** If there is at least one subscription, the HWID of the phone stays.
- **Custom User-Agent:** Happ in the list is version 4.13.0. A value you have already saved does not change.
- **AI chat and Debug API:** the help shows how to replace a value in all servers of a subscription, for example the fingerprint.

</details>

<details open>
<summary><h2>🇷🇺 Русский</h2></summary>

## 🐞 Исправлено

- **VPN снова запускается после создания Направления.** 2.27.4 записывала новое Направление дважды, и ядро не принимало такой конфиг. Направление, которое вы настроили, остаётся, лишняя запись убирается. То же с рабочими пространствами и с копиями, сделанными в 2.27.4.
- **После восстановления из копии подписки сразу запрашиваются с User-Agent и данными устройства из копии.** Раньше до перезапуска приложения действовали прежние, и первое обновление уходило провайдеру с ними. То же при переключении рабочих пространств.
- **Если отказать в разрешении VPN, кнопка Start сразу снова работает.** Раньше она около 45 секунд оставалась серой.
- **Нет ошибки запуска, если системный запрос VPN открыт дольше 30 секунд** и вы потом согласились.
- **Вкладка DNS:** пометки «правило», «пресет», «узел» и строка «(DNS-правил нет)» переведены на русский и китайский.

## ✨ Новое

- **Новый пресет «Китайский сегмент интернета».** Китайские сайты, китайские серверы Microsoft, Apple и игр и китайские диапазоны IP идут напрямую. Имена этих сайтов определяет китайский DNS-сервер: AliDNS или DNSPod. По умолчанию выключен, добавить можно в «Маршрутизация» → «Пресеты».
- **Пульт Android TV:** стрелки влево и вправо доходят до переключателя и кнопки внутри строки списка. У кнопки или переключателя в фокусе видна рамка. После системного запроса VPN фокус возвращается на Start.

## 🔧 Изменено

- **Направление на главном экране снова выбирают в выпадающем списке,** как до 2.27.4. У правил, DNS, detour, цепочек и групп остаётся окно с поиском.
- **Новое Направление, где включены и direct, и block, стоит на block,** пока вы не выберете сервер. Если в Направлении есть автовыбор или сервер по умолчанию, оно начинает с него. Прежние Направления не меняются.
- **Объединение с копией на телефоне без подписок берёт HWID из копии.** Если есть хотя бы одна подписка, остаётся HWID телефона.
- **«Свой User-Agent»:** Happ в списке теперь версии 4.13.0. Уже сохранённое значение не меняется.
- **AI-чат и Debug API:** справка показывает, как заменить значение у всех серверов подписки, например fingerprint.

</details>

---

## Install / Установка

```bash
adb install -r LxBox-v2.27.5-arm64-v8a.apk
```

Без uninstall! Поверх существующей установки. Настройки и подписки сохранятся.

No uninstall needed — install over the existing one. Settings and subscriptions
are preserved.

---

Previous release / Предыдущий релиз: [v2.27.4](docs/releases/v2.27.4.md).
