# Черновик к следующему релизу — правило ведёт прямо на сервер

Готовые строки для `RELEASE_NOTES.md` (EN + RU). Перенести при подготовке
релиза по RELEASE_PROCESS §2.3, после этого файл удалить.

---

EN, раздел `## ✨ New`:

- **A rule can go straight to a server.** The Action of a rule, the outbound
  variable of a preset rule and the detour of a DNS server now have a
  collapsed **Servers** section after the Directions: your single servers,
  Tailscale nodes, hop chains and auto groups. Subscription and folder nodes
  are not listed, because their names change on refresh. Renaming a server
  updates the rules that use it. Deleting a server, chain or group that rules
  or DNS servers use asks where to send them, `vpn-1` by default. Default
  traffic still goes only to `direct`, a Direction or `block`.

RU, раздел `## ✨ Новое`:

- **Правило может вести прямо на сервер.** В поле Action правила, в цели
  пресетного правила и в detour DNS-сервера после Направлений появился
  свёрнутый раздел **Servers**: ваши одиночные серверы, узлы Tailscale,
  цепочки хопов и авто-группы. Узлов подписок и папок там нет: их имена
  меняются при обновлении. Переименование сервера переводит правила за ним.
  Удаление сервера, цепочки или группы, на которые ссылаются правила или
  DNS-серверы, спрашивает, куда их перевести, по умолчанию `vpn-1`. Трафик по
  умолчанию по-прежнему идёт только в `direct`, Направление или `block`.

---

EN, раздел `## 🐛 Fixes`:

- **URL Check shows the route of a domain rule.** The check entered the core
  without the inbound real traffic uses, so the domain was not sniffed and a
  rule on a domain was skipped: the check showed the default route while the
  real traffic went by the rule. On Connect, which sends no data, a note
  says that rules by domain are not matched there.

RU, раздел `## 🐛 Исправления`:

- **URL Check показывает маршрут доменного правила.** Проверка входила в ядро
  не через тот inbound, что настоящий трафик, домен не определялся, и правило
  по домену пропускалось: проверка показывала маршрут по умолчанию, а
  настоящий трафик шёл по правилу. На глубине Connect, которая не
  отправляет данных, подсказка говорит, что правила по домену там не
  срабатывают.
