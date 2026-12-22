# Сайт L×Box

Исходники сайта <https://leadaxe.github.io/LxBox/>. Готовые страницы лежат в ветке `gh-pages`;
их собирает и выкладывает `.github/workflows/site.yml` при каждом изменении этой папки в `develop`.

## Что где

| Папка или файл | Что в нём | Кто меняет |
|---|---|---|
| `content/<язык>/<слаг>.md` | тексты материалов, по файлу на страницу и язык | автор |
| `theme/` | оформление: `tokens.css` — цвета и шрифт, `chrome.css` — шапка и подвал, `base.css`, `home.css`, `article.css`, `cases.js` — поиск на странице кейсов | дизайнер |
| `build.py`, `articles.py`, `md.py` | сборщик; в `build.py` пока лежат и тексты главной, меню, языки | разработчик |
| `check.py` | проверка собранного сайта: ссылки, якоря, длины заголовков, карта сайта | — |

`theme/tokens.css` и `theme/chrome.css` сборщик склеивает в `assets/site.css`. Этот файл подключают
и страницы статистики (`stats/`, `stats/report/`), поэтому имена переменных и классы
`.site-head`, `.site-foot`, `.brand`, `.w` без согласования не меняют.

## Чего сборщик не трогает

- `stats/` в ветке `gh-pages`: страницу «Как устроена статистика» правят прямо в ветке, а
  `stats/report/` каждую ночь перезаписывает `.github/workflows/stats-report.yml`.
- `assets/*.png`, `assets/*.webp`: картинки пересобираются только вручную, `python3 build.py --assets`
  (нужны Pillow и macOS-шрифт Avenir Next).

## Собрать у себя

```bash
mkdir -p site/_out && git archive origin/gh-pages assets stats | tar -x -C site/_out
python3 site/build.py && python3 site/check.py --offline
```

Папка `site/_out` в git не попадает. Другую папку задаёт переменная `LANDING_OUT`.
Проверке нужна ветка `origin/main`: по ней сверяются якоря руководства пользователя.

## Добавить материал

Образец: `content/ru/vpn-drops-traffic-leak-android.md` и его пара в `content/en/`.

- Два файла на материал: `content/en/<слаг>.md` и `content/ru/<слаг>.md`, слаг одинаковый, латиницей, через дефис.
- Шапка между `---`: `title` (до 65 знаков), `desc` (до 155), `card` (строка для списка), `route`
  (части через `→`, строки через `|`), `topic` (combos | protocols | security | setup | flexibility |
  stability | availability), `kind` (case | article), `order`, `date`, `related` (2–3 слага существующих материалов).
- Первая строка тела: `# Вопрос человека`, как его задают в поиске. Дальше короткий ответ, шаги с
  точными английскими названиями кнопок, «Как проверить», «Ограничения и частые ошибки».
- Ссылок 8–20: `guide:<якорь>` — раздел руководства пользователя, `case:<слаг>` — другой материал,
  остальное `https://` на первоисточники.
- Пишем только о том, что уже сделано и работает. Обещаний и сроков на сайте нет.
