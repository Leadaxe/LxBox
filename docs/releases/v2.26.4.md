# L×Box v2.26.4

**A stable release on top of [v2.26.3](https://github.com/Leadaxe/LxBox/releases/tag/v2.26.3).**

**Core `v1.14.8-lx.52`** on upstream sing-box 1.14.8: a corrupt Tailscale
state or a Tailscale node that fails to start no longer stops the VPN, and a
lost DNS packet is sent again after 1 second instead of a 10-second wait.
**The screen of an auto group shows its check**: when the group was last
checked, when the next check comes, the ping and the penalties of each member.
**The QR scanner reads codes anywhere in the camera frame**, Start no
longer loops after an update with a locked config, and subscription updates
are quiet.

**Стабильный релиз поверх [v2.26.3](https://github.com/Leadaxe/LxBox/releases/tag/v2.26.3).**

**Ядро `v1.14.8-lx.52`** на апстримном sing-box 1.14.8: испорченное состояние
Tailscale или узел Tailscale, который не стартовал, больше не останавливают
VPN, а потерянный DNS-пакет уходит повторно через 1 секунду вместо ожидания в
10 секунд. **Экран авто-группы показывает её проверку**: когда группу
проверяли последний раз, когда следующая проверка, пинг и штрафы каждого
участника. **QR-сканер читает код в любом месте кадра**, Start больше не
зацикливается после обновления с заблокированным конфигом, а обновление
подписок проходит тихо.

<details open>
<summary><h2>🇬🇧 English</h2></summary>

## ✨ New

- **Core sing-box-lx `v1.14.8-lx.52`, on upstream sing-box 1.14.8.**
  A `tailscaled.state` that does not parse no longer stops the core: it is
  set aside, and the node starts unregistered and logs in again with its
  auth key or through the login link. A Tailscale node that fails to start
  fails alone: the other servers keep working, and connections through that
  node report the error.

  A DNS query over plain UDP that gets no answer is sent again after 1
  second, then after 2 and 4 more. Before, one lost packet left the name
  unresolved for 10 seconds.

  A server with a uTLS fingerprint and ALPN `http/1.1` (WebSocket and
  HTTPUpgrade) no longer announces `h2` application settings in its
  handshake, and an ECH rejection makes it repeat the handshake with the
  server's configs. A MASQUE node whose JSON carries `tls` keys MASQUE does
  not use (`utls`, `ech`, `reality`) now starts; before, such a key stopped
  the whole config from loading.

  From upstream 1.14.8: TLS fragmentation also splits the second ClientHello
  after a HelloRetryRequest, UDP through the tunnel no longer drops bursts,
  and sniffing of UDP and QUIC waits within one deadline.

  The core now sends a short list of each group, and the app reads the full
  membership of a group separately, so groups of any size keep every node on
  the main screen, in Tasker and for the assistant.

  A balancer no longer loses a pool slot for up to a whole check when two
  servers outside the pool answer at the same moment. A `fastest` group that
  holds its server now counts each scheduled check of that server as a check.

- **The screen of an auto group shows its check.**
  The Overview tab of an auto group (the Direction's Auto, an auto-select
  node, an auto group) has two rows under Mode while the VPN runs:
  `Last check` (`2 min ago`) and `Next check` (`in 1 min`, `Checking…` while
  a check runs, `Paused, group idle` when the core stopped checking a group
  without traffic). The times tick while the screen is open. In the Members
  list each member shows its last ping (dimmed when it is old), the node in use is marked with a dot, and a
  member with penalties shows them; from 3 penalties the row turns red.

- **Current speed on the home screen and in Statistics.**
  A tap on the traffic bar of the home screen switches its ↑ / ↓ chips
  between volume and speed (`128.0 KB/s`); the choice survives a restart. A
  long press on the bar opens Statistics (before, a tap did). In Statistics,
  Upload and Download show the speed, with the session volume under it.

- **Clear a folder: delete all its servers and keep the folder.**
  `Clear folder…` in the ⋮ menu above a folder's server list, or
  `Clear folder` in the Delete folder? dialog, deletes every server of the
  folder after a confirmation. The folder keeps its name, settings, auto
  nodes and its place in Directions, so a fresh set of servers can be added
  to it. Links to the deleted servers go as on any server deletion.

- **Subscription and rule-set updates no longer show the Settings changed banner.**
  The config is rebuilt quietly after an update, and with the VPN on the new
  servers apply on the next start, without the restart banner (unless the
  subscription or auto-reload is set to reload the tunnel). A manual update
  ends with a short message: how many servers there are now, that the
  subscriptions are up to date, or that the update failed. Downloading a rule
  set on Routing is quiet too. A change you make yourself still shows the
  banners.

- **Long member lists open with the first 50 rows.**
  In Add member, a folder or subscription with more than 50 servers shows 50
  and `Show all N…`, which searches the tree by its name. In View details of
  a group with more than 50 members, Members shows 50, the members in use
  first, and `View all N…` opens the full list. Lists of 50 or fewer look as
  before.

## 🩹 Fixed

- **After an update, Start no longer loops on "L×Box was updated. Open the app once" when Lock config (debug) is on.**
  The pinned config starts, and Start says it was not rebuilt. A failed
  config rebuild after an update now shows its reason and is written to the
  log.

- **The saved log (Debug → Log, exported debug log) keeps warnings and errors of earlier app runs instead of only the last one.**

- **The QR scanner reads codes anywhere in the camera frame.**
  Before, it looked only inside the central square, and a dense code held a
  little off-center was not read. The square is gone; the scan still asks
  before importing.

</details>

<details open>
<summary><h2>🇷🇺 Русский</h2></summary>

## ✨ Новое

- **Ядро sing-box-lx `v1.14.8-lx.52` на апстримном sing-box 1.14.8.**
  `tailscaled.state`, который не разбирается, больше не останавливает ядро:
  файл откладывается, узел стартует без регистрации и входит заново по
  ключу или по ссылке входа. Узел Tailscale, который не стартовал, отказывает
  один: остальные серверы работают, а соединения через этот узел получают
  ошибку.

  DNS-запрос по обычному UDP без ответа уходит повторно через 1 секунду,
  потом ещё через 2 и 4. Раньше один потерянный пакет оставлял имя без
  ответа на 10 секунд.

  Сервер с отпечатком uTLS и ALPN `http/1.1` (WebSocket и HTTPUpgrade)
  больше не объявляет в рукопожатии настройки приложения для `h2`, а отказ
  ECH заставляет повторить рукопожатие с конфигами сервера. Узел MASQUE, в
  JSON которого есть ключи `tls`, не используемые MASQUE (`utls`, `ech`,
  `reality`), теперь стартует; раньше такой ключ не давал загрузиться всему
  конфигу.

  Из апстрима 1.14.8: TLS-фрагментация режет и второй ClientHello после
  HelloRetryRequest, UDP через туннель больше не теряет пачки пакетов,
  сниффинг UDP и QUIC укладывается в один срок.

  Ядро теперь отдаёт короткий список каждой группы, а полный состав группы
  приложение читает отдельно, поэтому группы любого размера сохраняют все
  узлы на главной, в Tasker и для ассистента.

  Балансер больше не теряет слот пула на время целой проверки, когда два
  сервера вне пула отвечают одновременно. Группа `fastest`, которая
  удерживает сервер, теперь считает проверкой каждую плановую проверку этого
  сервера.

- **Экран авто-группы показывает её проверку.**
  На вкладке Overview авто-группы (Auto Направления, узел автовыбора,
  авто-группа) под Mode, пока VPN работает, две строки: `Last check`
  (`2 min ago`) и `Next check` (`in 1 min`, `Checking…` во время проверки,
  `Paused, group idle`, когда ядро перестало проверять группу без трафика).
  Время тикает, пока экран открыт. В списке Members у каждого участника
  последний пинг (бледный, если он старый), узел в работе отмечен точкой, а у участника со штрафами они
  показаны; с 3 штрафов строка красная.

- **Текущая скорость на главной и в Statistics.**
  Тап по панели трафика на главной переключает её ↑ / ↓ между объёмом и
  скоростью (`128.0 KB/s`); выбор сохраняется после перезапуска. Долгое
  нажатие на панель открывает Statistics (раньше — тап). В Statistics у
  Upload и Download показана скорость, под ней объём за сессию.

- **Очистка папки: удалить все её серверы, папку оставить.**
  `Clear folder…` в меню ⋮ над списком серверов папки или `Clear folder` в
  диалоге Delete folder? удаляет все серверы папки после подтверждения.
  Папка сохраняет имя, настройки, авто-узлы и место в Направлениях, и в неё
  можно залить новый набор серверов. Ссылки на удалённые серверы снимаются,
  как при любом удалении сервера.

- **Обновление подписок и rule-set больше не показывает баннер Settings changed.**
  После обновления конфиг пересобирается тихо, а при включённом VPN новые
  серверы применяются при следующем старте, без баннера перезапуска (если
  подписка или автоперезагрузка не настроены перезапускать туннель). Ручное
  обновление заканчивается коротким сообщением: сколько теперь серверов,
  что подписки актуальны или что обновить не удалось. Скачивание rule set на
  Routing тоже тихое. Изменение, сделанное вами, по-прежнему показывает
  баннеры.

- **Длинные списки участников открываются первыми 50 строками.**
  В Add member папка или подписка, где больше 50 серверов, показывает 50 и
  `Show all N…`, которая ищет по её имени в дереве. В View details группы,
  где больше 50 участников, Members показывает 50, первыми те, что в работе,
  а `View all N…` открывает полный список. Списки до 50 выглядят как раньше.

## 🩹 Исправлено

- **После обновления Start больше не зацикливается на «L×Box обновлён. Откройте приложение один раз», когда включён «Блокировать конфиг (debug)».**
  Стартует закреплённый конфиг, а Start сообщает, что он не пересобран.
  Неудачная пересборка конфига после обновления теперь показывает причину и
  пишется в лог.

- **Сохранённый лог (Debug → Log, экспорт отладочного лога) хранит предупреждения и ошибки прошлых запусков приложения, а не только последнего.**

- **QR-сканер читает код в любом месте кадра.**
  Раньше он искал только внутри центрального квадрата, и плотный код чуть
  в стороне от центра не читался. Квадрата больше нет; перед импортом скан
  по-прежнему спрашивает подтверждение.

</details>

---

## Install / Установка

```bash
adb install -r LxBox-v2.26.4-arm64-v8a.apk
```

Без uninstall! Поверх существующей установки. Настройки и подписки сохранятся.

No uninstall needed — install over the existing one. Settings and subscriptions
are preserved.

---

Previous release / Предыдущий релиз: [v2.26.3](docs/releases/v2.26.3.md).
