# Черновик к следующему релизу — параллельное обновление подписок

Готовые строки для `RELEASE_NOTES.md` (EN + RU). Перенести при подготовке
релиза по RELEASE_PROCESS §2.3, после этого файл удалить.

---

EN, раздел `## 🔄 Other changes`:

- **Updating all subscriptions by hand is much faster.** ⟳ on the Servers
  screen now downloads subscriptions in parallel, up to 10 at a time and up
  to 4 from one host, with no pause between them. Before, each subscription
  waited 10 seconds after the previous one, so ten subscriptions took about
  two minutes. Background updates still go one by one with the pause, so
  providers get no extra load. The config is rebuilt once at the end of the
  update, not after every subscription.

RU, раздел `## 🔄 Прочее`:

- **Ручное обновление всех подписок стало намного быстрее.** ⟳ на экране
  Servers теперь загружает подписки параллельно: до 10 одновременно и до 4 с
  одного хоста, без пауз. Раньше каждая подписка ждала 10 секунд после
  предыдущей, и десять подписок обновлялись около двух минут. Фоновое
  обновление по-прежнему идёт по одной, с паузой, чтобы не нагружать
  провайдеров. Конфиг пересобирается один раз в конце обновления, а не после
  каждой подписки.
