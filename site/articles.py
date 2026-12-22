"""Кейсы и статьи: читает content/<en|ru>/<slug>.md, пишет /<slug>/, /ru/<slug>/, /cases/, /ru/cases/."""
import json, pathlib, re, sys
from md import render, inline, e
HERE = pathlib.Path(__file__).parent
FIND = {'en': ('Search the cases', 'Topics', 'All topics', 'Shown %1 of %2', 'Nothing found. Try another word or choose all topics.'), 'ru': ('Поиск по кейсам', 'Темы', 'Все темы', 'Показано %1 из %2', 'Ничего не найдено. Попробуйте другое слово или выберите все темы.')}
FIELDS = ('title', 'desc', 'card', 'route', 'topic', 'kind', 'date', 'related')
TOPICS = [('combos', 'Several networks at once', 'Несколько сетей сразу'),
          ('protocols', 'Chains and complex protocols', 'Цепочки и сложные протоколы'),
          ('security', 'Security', 'Безопасность'),
          ('setup', 'Setup', 'Настройка'),
          ('flexibility', 'Flexible routes', 'Гибкие маршруты'),
          ('stability', 'Stability', 'Стабильность'),
          ('availability', 'Reachability', 'Доступность')]
STOP = re.compile(r'обход\w* блокиров|цензур|заблокир|роскомнадзор|\bркн\b|censor|\bbypass|unblock|circumvent', re.I)
T = {
 'en': dict(cases='Cases', crumbs='Breadcrumb', route='Route', install='Install L×Box', more='Related cases', lang='Language',
   install_p='Free and open source, Android 7.0 or later, no root.',
   list_title='Cases: WARP, Tailscale, VLESS and WireGuard on Android',
   list_desc='Step-by-step answers for Android: two Tailscale networks, Tailscale with WireGuard, WireGuard with WARP, VLESS through WARP, all in one VPN slot.',
   list_h1='How do I do this on Android?',
   list_lead='Each case answers one question: what goes where, which buttons to press in L×Box and how to check the result.',
   articles='Articles', all='All cases', read='Read the walkthrough'),
 'ru': dict(cases='Кейсы', crumbs='Путь по сайту', route='Маршрут', install='Установить L×Box', more='Соседние кейсы', lang='Язык',
   install_p='Бесплатно, код открыт, Android 7.0 и новее, root не нужен.',
   list_title='Кейсы: WARP, Tailscale, VLESS и WireGuard на Android',
   list_desc='Пошаговые ответы для Android: две сети Tailscale, Tailscale вместе с WireGuard, WireGuard вместе с WARP, VLESS через WARP — в одном VPN-слоте.',
   list_h1='Как сделать это на Android?',
   list_lead='Каждый кейс отвечает на один вопрос: что куда идёт, какие кнопки нажать в L×Box и как проверить результат.',
   articles='Статьи', all='Все кейсы', read='Читать разбор'),
 'zh': dict(all='全部案例（英文）', read='阅读详解（英文）', cases='案例（英文）'),
}
CSS = '\n' + ''.join(l for l in (pathlib.Path(__file__).parent / 'theme/article.css').read_text(encoding='utf-8').splitlines(True) if not l.startswith('/*'))

def load():
    A = {}
    for lang in ('en', 'ru'):
        for f in sorted((HERE / 'content' / lang).glob('*.md')):
            s = f.read_text(encoding='utf-8'); _, fm, body = s.split('---\n', 2)
            a = dict(re.split(r':\s*', l, maxsplit=1) for l in fm.strip().split('\n'))
            err = [f'нет поля {k}' for k in FIELDS if not a.get(k)]
            a['h1'] = re.search(r'^# (.*)', body, re.M)[1]; a['body'] = re.sub(r'^# .*\n', '', body, count=1, flags=re.M)
            a['related'] = re.split(r',\s*', a.get('related', ''))
            if len(a.get('title', '')) > 65: err.append(f'title {len(a["title"])} знаков')
            if len(a.get('desc', '')) > 160: err.append(f'desc {len(a["desc"])} знаков')
            if a.get('topic') not in [t[0] for t in TOPICS]: err.append('неизвестная тема')
            if a.get('kind') not in ('case', 'article'): err.append('kind: case или article')
            if m := STOP.search(s): err.append(f'стоп-слово «{m[0]}»')
            if err: sys.exit(f'{f}: ' + '; '.join(err))
            A.setdefault(f.stem, {})[lang] = a
    for s, p in A.items():
        if set(p) != {'en', 'ru'}: sys.exit(f'{s}: нужны обе версии, en и ru')
        for lang, a in p.items():
            if bad := [r for r in a['related'] if r not in A]: sys.exit(f'{lang}/{s}: related на несуществующие {bad}')
    # порядок на странице-списке — поле order, затем имя
    return dict(sorted(A.items(), key=lambda x: (int(x[1]['en'].get('order', 100)), x[0])))

def route(r):
    parts = re.split(r'\s*(→|\+|\|)\s*', r); o = [f'<span>{e(parts[0])}</span>']
    for sep, x in zip(parts[1::2], parts[2::2]):
        o.append(f'<br><span>{e(x)}</span>' if sep == '|' else f'<span>{sep} {e(x)}</span>')
    return ' '.join(o)

def build(B):
    """B — пространство имён build.py (CSS, L, BASE, OUT и ссылки)."""
    A = load(); BASE, OUT, GH = B['BASE'], B['OUT'], B['GH']
    pre = {'en': '', 'ru': 'ru/'}
    def shell(lang, path, title, desc, ld, main, date=None):
        t, x = B['L'][lang], T[lang]; up = '../' * (len(pre[lang] + path) and (pre[lang] + path).count('/')); url = BASE + pre[lang] + path
        alts = ''.join(f'<link rel="alternate" hreflang="{l}" href="{BASE}{pre[l]}{path}">\n' for l in pre) + f'<link rel="alternate" hreflang="x-default" href="{BASE}{path}">'
        nav = ''.join(f'<a href="{up}{pre[l]}{path}" hreflang="{l}" lang="{l}"' + (' aria-current="page"' if l == lang else '') + f'>{n}</a>' for l, n in (('en', 'English'), ('ru', 'Русский')))
        other = 'ru_RU' if lang == 'en' else 'en_US'
        links = f'<li><a href="{up}{pre[lang]}cases/">{x["all"]}</a></li>' + ''.join(f'<li><a href="{u}">{e(n)}</a></li>' for n, u in t['links'])
        return f'''<!doctype html>
<html lang="{lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>{e(title)}</title>
<meta name="description" content="{e(desc)}">
<link rel="canonical" href="{url}">
{alts}
<meta property="og:type" content="{'article' if date else 'website'}">
<meta property="og:site_name" content="L×Box">
<meta property="og:title" content="{e(title)}">
<meta property="og:description" content="{e(desc)}">
<meta property="og:url" content="{url}">
<meta property="og:locale" content="{t['og']}">
<meta property="og:locale:alternate" content="{other}">
{f'<meta property="article:published_time" content="{date}">{chr(10)}' if date else ''}<meta property="og:image" content="{BASE}assets/og.png">
<meta property="og:image:width" content="1200">
<meta property="og:image:height" content="630">
<meta property="og:image:alt" content="L×Box, a sing-box VPN client for Android">
<meta name="twitter:card" content="summary_large_image">
<link rel="icon" type="image/png" sizes="180x180" href="{up}assets/icon-180.png">
<link rel="apple-touch-icon" href="{up}assets/icon-180.png">
<script type="application/ld+json">
{json.dumps(ld, ensure_ascii=False, indent=1)}
</script>
<style>{B['CSS']}{CSS}</style>
</head>
<body>
<header class="site-head"><div class="w"><a class="brand" href="{up}{pre[lang] or './' if not up else pre[lang]}"><img src="{up}assets/icon-180.png" width="36" height="36" alt="">L×Box</a><nav aria-label="{x['lang']}">{nav}</nav></div></header>
<main class="w">
{main}
</main>
<footer class="site-foot"><div class="w"><ul>{links}</ul><p class="s">{e(t['terms'])}</p></div></footer>
</body>
</html>
'''
    def crumbs(lang, *names):
        items = [('L×Box', BASE + pre[lang]), (T[lang]['cases'], BASE + pre[lang] + 'cases/')] + list(names)
        return {'@type': 'BreadcrumbList', 'itemListElement': [{'@type': 'ListItem', 'position': i + 1, 'name': n, 'item': u} for i, (n, u) in enumerate(items)]}
    def write(p, s): (OUT / p).mkdir(parents=True, exist_ok=True); (OUT / p / 'index.html').write_text(s, encoding='utf-8')
    LGH = 'https://github.com/Leadaxe/singbox-launcher'
    LT = {'en': ('Get Sing-Box Launcher', 'Free and open source. Windows, macOS and Linux (built from source).', 'Download from GitHub Releases', 'Source and README', 'L×Box for Android'),
          'ru': ('Скачать Sing-Box Launcher', 'Бесплатно, код открыт. Windows, macOS и Linux (сборка из исходников).', 'Скачать с GitHub Releases', 'Исходный код и README', 'L×Box для Android')}
    linstall = lambda lang: f'<h2>{LT[lang][0]}</h2><p>{LT[lang][1]}</p><ul class="get"><li><a class="p" href="{LGH}/releases/latest">{LT[lang][2]}</a></li><li><a href="{LGH}{"/blob/main/README.ru.md" if lang == "ru" else ""}">{LT[lang][3]}</a></li><li><a href="../">{LT[lang][4]}</a></li></ul>'
    install = lambda lang: f'<ul class="get"><li><a class="p" href="{B["PLAY"]}">Google Play</a></li><li><a href="{B["L"][lang]["fdroid"]}">F-Droid</a></li><li><a href="{B["REL"]}">GitHub Releases</a></li></ul>'
    for s, pair in A.items():
        for lang, a in pair.items():
            x = T[lang]; url = f'{BASE}{pre[lang]}{s}/'
            guide = GH + '/blob/main/docs/USER_GUIDE' + ('.ru' if lang == 'ru' else '') + '.md'
            def link(u):
                if u == 'guide:': return guide
                if u.startswith('guide:'): return guide + '#' + u[6:]
                if u.startswith('case:'):
                    if u[5:].split('#')[0] not in A: sys.exit(f'{lang}/{s}: нет кейса {u}')
                    return f'../{u[5:]}/'
                if not u.startswith(('https://', '#')): sys.exit(f'{lang}/{s}: ссылка {u}')
                return u
            ld = {'@context': 'https://schema.org', '@graph': [
                {'@type': 'TechArticle', 'headline': a['h1'], 'description': a['desc'], 'url': url, 'mainEntityOfPage': url, 'inLanguage': lang,
                 'datePublished': a['date'], 'dateModified': a.get('updated', a['date']), 'image': BASE + 'assets/og.png',
                 'author': {'@type': 'Person', 'name': 'Leadaxe', 'url': 'https://github.com/Leadaxe'},
                 'about': ({'@type': 'SoftwareApplication', 'name': 'Sing-Box Launcher', 'operatingSystem': 'Windows, macOS, Linux', 'applicationCategory': 'UtilitiesApplication', 'url': LGH} if a.get('product') == 'launcher' else
                           {'@type': 'SoftwareApplication', 'name': 'L×Box', 'operatingSystem': 'Android', 'applicationCategory': 'UtilitiesApplication', 'url': BASE + pre[lang]})},
                crumbs(lang, (a['h1'], url))]}
            rel = ''.join(f'<li><a href="../{r}/">{inline(A[r][lang]["h1"], link)}</a></li>' for r in a['related'])
            main = f'''<nav class="crumb" aria-label="{x['crumbs']}"><a href="{'../' if lang == 'en' else '../'}">L×Box</a> › <a href="../cases/">{x['cases']}</a></nav>
<article class="art">
<h1>{inline(a['h1'], link)}</h1>
<p class="route">{route(a['route'])}</p>
{render(a['body'], link)}
</article>
<section class="end">
{linstall(lang) if a.get('product') == 'launcher' else f"<h2>{x['install']}</h2><p>{x['install_p']}</p>{install(lang)}"}
<h2>{x['more']}</h2>
<ul class="rel">{rel}<li><a href="../cases/">{x['all']}</a></li></ul>
</section>'''
            write(pre[lang] + s, shell(lang, s + '/', a['title'], a['desc'], ld, main, a['date']))
    for i, lang in enumerate(('en', 'ru')):
        x = T[lang]; url = f'{BASE}{pre[lang]}cases/'
        card = lambda s: (lambda a: f'<li><h3><a href="../{s}/">{inline(a["h1"], str)}</a></h3><p>{e(a["card"])}</p><p class="route">{route(a["route"])}</p></li>')(A[s][lang])
        groups = [(t[i + 1], [s for s in A if A[s][lang]['kind'] == 'case' and A[s][lang]['topic'] == t[0]]) for t in TOPICS]
        groups.append((x['articles'], [s for s in A if A[s][lang]['kind'] == 'article']))
        body = ''.join(f'<section class="group"><h2>{e(n)}</h2><ul class="cards">{"".join(map(card, ss))}</ul></section>\n' for n, ss in groups if ss)
        ld = {'@context': 'https://schema.org', '@graph': [
            {'@type': 'CollectionPage', 'name': x['list_title'], 'description': x['list_desc'], 'url': url, 'inLanguage': lang},
            {'@type': 'ItemList', 'itemListElement': [{'@type': 'ListItem', 'position': n + 1, 'url': f'{BASE}{pre[lang]}{s}/', 'name': A[s][lang]['h1']} for n, s in enumerate(s for _, ss in groups for s in ss)]},
            crumbs(lang)]}
        main = f'<nav class="crumb" aria-label="{x["crumbs"]}"><a href="../">L×Box</a> › {x["cases"]}</nav>\n<div class="art" style="padding-bottom:12px"><h1>{x["list_h1"]}</h1><p class="lead">{x["list_lead"]}</p></div>\n<div class="find" id="find" hidden data-search="{FIND[lang][0]}" data-topics="{FIND[lang][1]}" data-all="{FIND[lang][2]}" data-shown="{FIND[lang][3]}" data-none="{FIND[lang][4]}"></div>\n{body}<script defer src="{"../" * (2 if lang != "en" else 1)}assets/cases.js?v=1"></script><section class="end"><h2>{x["install"]}</h2><p>{x["install_p"]}</p>{install(lang)}</section>'
        write(pre[lang] + 'cases', shell(lang, 'cases/', x['list_title'], x['list_desc'], ld, main))
    # записи для sitemap.xml
    urls = ''
    newest = max(a.get('updated', a['date']) for p in A.values() for a in p.values())
    for p, d in [('cases/', newest)] + [(s + '/', max(a.get('updated', a['date']) for a in A[s].values())) for s in A]:
        alts = ''.join(f'    <xhtml:link rel="alternate" hreflang="{l}" href="{BASE}{pre[l]}{p}"/>\n' for l in pre) + f'    <xhtml:link rel="alternate" hreflang="x-default" href="{BASE}{p}"/>\n'
        for l in pre: urls += f'  <url>\n    <loc>{BASE}{pre[l]}{p}</loc>\n    <lastmod>{d}</lastmod>\n{alts}  </url>\n'
    return A, urls
