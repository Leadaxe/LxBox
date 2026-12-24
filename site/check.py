"""Проверка собранного сайта: python3 check.py [--offline]
Требует только собранный сайт; папку берёт из LANDING_OUT (по умолчанию — как в build.py)."""
import re, json, html, os, sys, pathlib, subprocess, xml.dom.minidom as mini
from urllib.parse import urljoin, unquote, urldefrag
from concurrent.futures import ThreadPoolExecutor
O = pathlib.Path(os.environ.get('LANDING_OUT', pathlib.Path(__file__).resolve().parent / '_out'))
REPO = pathlib.Path(__file__).resolve().parents[1]
BASE = 'https://leadaxe.github.io/LxBox/'
bad = []; ext = {}
def err(p, t): bad.append(f'{p}: {t}')

def slugs(md):
    out, seen, code = set(), {}, False
    for l in md.split('\n'):
        if l.startswith('```'): code = not code
        m = None if code else re.match(r'#{1,6} (.*)', l)
        if m:
            t = re.sub(r'\[([^\]]*)\]\([^)]*\)', r'\1', m[1]).replace('`', '').strip().lower()
            s = re.sub(r'[^\w\- ]', '', t).replace(' ', '-')
            n = seen.get(s, 0); seen[s] = n + 1; out.add(s + (f'-{n}' if n else ''))
    return out
docs = {}
def guide(path):
    if path not in docs:
        docs[path] = slugs(subprocess.check_output(['git', '-C', str(REPO), 'show', 'origin/main:' + path], text=True))
    return docs[path]

pages = {str(p.relative_to(O)): p.read_text() for p in O.rglob('*.html') if p.relative_to(O).parts[0] != 'stats'}
url = lambda f: BASE + (f[:-10] if f.endswith('index.html') else f)
by = {url(f): f for f in pages}
alts = {}
for f, s in sorted(pages.items()):
    u = url(f)
    title = html.unescape(re.search(r'<title>(.*?)</title>', s, re.S)[1])
    d = re.search(r'<meta name="description" content="([^"]*)"', s); desc = html.unescape(d[1]) if d else ''
    if f != '404.html':
        if len(title) > 65: err(f, f'title {len(title)}')
        if not 50 <= len(desc) <= (165 if '<article' in s else 200): err(f, f'description {len(desc)}')
        c = re.search(r'<link rel="canonical" href="([^"]+)"', s)
        if not c or c[1] != u: err(f, f'canonical {c and c[1]}')
        for k in ('og:title', 'og:description', 'og:url', 'og:image'):
            if f'property="{k}"' not in s: err(f, 'нет ' + k)
        alts[u] = dict(re.findall(r'<link rel="alternate" hreflang="([^"]+)" href="([^"]+)"', s))
        if 'x-default' not in alts[u]: err(f, 'нет hreflang')
        if 'ld+json' not in s: err(f, 'нет JSON-LD')
    if len(re.findall(r'<h1\b', s)) != 1: err(f, 'h1 не один')
    for j in re.findall(r'ld\+json">(.*?)</script>', s, re.S): json.loads(j)
    for x in re.findall(r'<(?:img|script|iframe|source)[^>]+src(?:set)?="(https?:[^"]+)"', s) + re.findall(r'<link rel="(?:stylesheet|preload|icon)"[^>]+href="(https?:[^"]+)"', s) + re.findall(r'url\([\'"]?(https?:[^)]+)', s): err(f, 'чужой ресурс ' + x)
    ids = re.findall(r'\bid="([^"]+)"', s)
    if len(ids) != len(set(ids)): err(f, 'повтор id')
    art = re.search(r'<article.*?</article>', s, re.S); n = 0
    for h in {html.unescape(h) for h in re.findall(r'<a [^>]*?href="([^"]+)"', art[0] if art else '')}:
        n += 1
    if art and not f.endswith('cases/index.html') and not 8 <= n <= 20: err(f, f'ссылок в статье {n}')
    if art: print(f'{f}: ссылок {n}, title {len(title)}, desc {len(desc)}, слов {len(re.sub("<[^>]+>", " ", art[0]).split())}')
    for h in re.findall(r'(?:href|src)="([^"]+)"', s):
        a = urljoin(u, html.unescape(h)); t, frag = urldefrag(a)
        if t.startswith(BASE):
            if t in by:
                if frag and f'id="{unquote(frag)}"' not in pages[by[t]]: err(f, 'нет якоря ' + a)
            elif not ((p := O / unquote(t[len(BASE):].split('?')[0])).is_file() or (p / 'index.html').is_file()): err(f, 'нет страницы ' + a)
        elif t.startswith('http'):
            m = re.match(r'https://github\.com/Leadaxe/LxBox/blob/main/(.+\.md)$', t)
            if m and frag and unquote(frag) not in guide(m[1]): err(f, 'нет якоря в руководстве ' + unquote(frag))
            ext.setdefault(t, f)
for u, a in alts.items():
    for t in a.values():
        if t not in alts: err(by[u], 'hreflang в никуда ' + t)
        elif u not in alts[t].values(): err(by[u], 'hreflang без ответа ' + t)
sm = {n.firstChild.data for n in mini.parse(str(O / 'sitemap.xml')).getElementsByTagName('loc')}
for x in sm ^ set(alts): err('sitemap.xml', 'расходится со страницами: ' + x)
def get(u):  # curl: у системного Python на этой машине нет корневых сертификатов
    m = re.match(r'https://github\.com/Leadaxe/LxBox/blob/main/(.+)$', u)
    if m:  # свои файлы сверяем с origin/main: на частые запросы GitHub отвечает 429
        return u, 200 if not subprocess.run(['git', '-C', str(REPO), 'cat-file', '-e', 'origin/main:' + unquote(m[1])], capture_output=True).returncode else 'нет в main'
    for _ in range(2):
        r = subprocess.run(['curl', '-sL', '-m', '30', '-o', '/dev/null', '-w', '%{http_code}', '-A', 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 Chrome/140 Safari/537.36', u], capture_output=True, text=True).stdout
        if r == '200': return u, 200
    return u, r
if '--offline' not in sys.argv:
    with ThreadPoolExecutor(6) as ex:
        for u, c in ex.map(get, sorted(ext)):
            if c != 200: err(ext[u], f'{c} {u}')
print(f'страниц {len(pages)}, внешних адресов {len(ext)}' + (' (не проверялись)' if '--offline' in sys.argv else ''))
print('\n'.join(bad) or 'ЗЕЛЁНАЯ'); sys.exit(bool(bad))
