# Черновик к следующему релизу — фильтры главной между запусками

Готовые строки для `RELEASE_NOTES.md` (EN + RU). Перенести при подготовке
релиза по RELEASE_PROCESS §2.3, после этого файл удалить.

---

EN, раздел `## 🔄 Other changes`:

- **Home filters survive a restart.** The node filters on Home (regex,
  protocols, transports, sources, ping) are kept for each Direction, and the
  detour and non-matching toggles are kept too. Before, they were reset on
  every launch. The amber dot on the filter button shows that a filter is on;
  the filter panel lists the active ones, each with ✕.

RU, раздел `## 🔄 Прочее`:

- **Фильтры на главной переживают перезапуск.** Фильтры узлов (регулярка,
  протоколы, транспорт, источники, пинг) запоминаются для каждого
  Направления, тоглы detour и non-matching тоже. Раньше они сбрасывались при
  каждом запуске. Жёлтая точка на кнопке фильтров значит, что фильтр включён;
  панель фильтров перечисляет включённые, у каждого есть ✕.
