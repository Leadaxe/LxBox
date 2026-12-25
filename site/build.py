import json, html, os, pathlib, sys
import articles
REPO = pathlib.Path(__file__).resolve().parents[1]
# Куда собирать: рабочее дерево ветки сайта
OUT = pathlib.Path(os.environ.get('LANDING_OUT', pathlib.Path(__file__).resolve().parent / '_out'))
BASE = 'https://leadaxe.github.io/LxBox/'
GH = 'https://github.com/Leadaxe/LxBox'
PLAY = 'https://play.google.com/store/apps/details?id=com.leadaxe.lxbox'
REL = GH + '/releases/latest'
LAUNCHER = 'https://github.com/Leadaxe/singbox-launcher'
CORE = 'https://github.com/Leadaxe/sing-box-lx'
PROTO = ['VLESS (REALITY, XHTTP)', 'VMess', 'Trojan', 'Shadowsocks', 'Hysteria2', 'TUIC v5', 'NaïveProxy', 'AnyTLS', 'TrustTunnel', 'WireGuard', 'AmneziaWG', 'MASQUE', 'Tailscale', 'OpenVPN', 'SSH', 'SOCKS']

L = {}
L['en'] = dict(
 lang='en', path='', og='en_US',
 title='L×Box: sing-box VPN client for Android (VLESS, WARP, Tailscale)',
 desc='Free open-source sing-box client for Android: VLESS, Hysteria2, AmneziaWG, Cloudflare WARP and Tailscale at the same time, routed by app and domain.',
 h1='A sing-box VPN client for Android that runs several tunnels at once',
 lead='L×Box (LxBox) is a free, open-source VPN and proxy client. VLESS, Cloudflare WARP, AmneziaWG and Tailscale work side by side in one core, and your rules decide which app or site goes where.',
 get='Get L×Box', fdroid='https://f-droid.org/en/packages/com.leadaxe.lxbox/',
 under='Android 7.0 or later. No root needed.',
 easy=dict(h='New to VPN apps? Three steps and it works', p='You do not need to know what a protocol or a config is.',
   steps=[('Copy the link', 'The one your provider or the server owner gave you: a subscription, one server or several, a WireGuard file or an OpenVPN .ovpn profile. Any of them will do. An lxbox:// link is added with one tap.'),
          ('Paste it into L×Box', 'The app works out the format on its own and shows what it found before adding it.'),
          ('Press Start', 'L×Box measures the servers and connects through the fastest one. If it stops answering, the app moves to the next.')],
   warp='No link yet? Get WARP inside the app sets up a free Cloudflare WARP tunnel: no server of your own and no sign-up form.',
   more='Step-by-step guide', slug='sing-box-android-import-config'),
 dg=dict(apps=['Browser', 'Work app', 'NAS app'], rules='rules', exits=['VLESS server', 'WARP', 'Your tailnet'],
   alt='Diagram: three apps go through the rules in the L×Box core and leave through three exits at the same time: a VLESS server, Cloudflare WARP and a tailnet.',
   cap='An example setup: three exits live at once in the single VPN slot Android allows.'),
 uses_h='What people use it for',
 uses=[
  ('Several VPNs at the same time', 'Android allows one active VPN app. The VLESS app, the WARP app and the Tailscale app push each other out: whichever starts last takes the tunnel. L×Box runs all three inside one core.', ['VLESS', '+ WARP', '+ Tailscale']),
  ('A proxy that exits through WARP', 'Traffic goes through your VLESS server and then through Cloudflare WARP, so the destination site does not see your VPS address. The app checks the chain before it builds the config and shows the latency of each hop.', ['phone', '→ VLESS server', '→ WARP', '→ site']),
  ('Your tailnet without the Tailscale app', 'The phone joins the tailnet as a node inside the core, with MagicDNS, exit nodes and device ping. The rest of your traffic keeps its own route.', ['phone', '→ tailnet device']),
  ('Different exits for different apps and sites', 'A rule matches an app, a domain, an IP address, a port or a Wi-Fi network and sends it to a named group of servers. Any number of groups work at the same time.', ['banking app', '→ direct']),
  ('Many subscriptions in one list', 'Import by URL, file, QR code or pasted link. L×Box removes duplicate nodes, lets you switch off single servers, rewrites nodes with filter rules and updates subscriptions on its own.', ['URL, file, QR, link', '→ one node list']),
  ('A first tunnel without a server', 'Get WARP registers a free Cloudflare WARP account and creates WireGuard or MASQUE keys on the device. The private key never leaves the phone.', ['Get WARP', '→ connected']),
 ],
 shots_h='Screens',
 shots=[('home', 'Node list: VLESS REALITY, WARP over MASQUE and WARP over AmneziaWG, each with its ping'),
        ('profiler', 'Profiler: which app opened a connection, and which rule and exit it used'),
        ('dns', 'DNS servers over UDP, DoT and DoH, direct or through the VPN')],
 num_h='Numbers',
 proto='More than 12 protocols, in any combination:',
 num=[('Config rebuild with the VPN on, 1,000 nodes (5.6–7.5 s before the November–December 2026 rework)', '0.41–1.01 s'),
      ('Config rebuild with the VPN on, 6,000 nodes', '0.49–0.82 s'),
      ('Longest pause of the app window during that rebuild', '0.28 s'),
      ('Reading a subscription of 4,669 lines', '1.31–1.52 s')],
 cond='Measured on an Android emulator with a release build on 1 December 2026. The 6,000-node run used a raised node limit; the default is 1,000. Times on a phone will differ.',
 eco_h='Same author, same core',
 eco=[('Sing-Box Launcher', LAUNCHER, 'The desktop client for Windows and macOS, with subscriptions, routing rules and a traffic profiler.'),
      ('sing-box-lx', CORE, 'The core inside both apps: a sing-box fork that adds native XHTTP, AmneziaWG 2.0, a MASQUE outbound, a round-robin load balancer and idle suspend for tunnels.')],
 priv_h='No ads, no third-party analytics, no account',
 priv='Usage statistics are optional. The app asks once at first run: the box is ticked in the Google Play and GitHub versions and unticked in the F-Droid version. You can turn statistics off any time.',
 links=[('User guide', GH+'/blob/main/docs/USER_GUIDE.md'), ('Privacy policy', GH+'/blob/main/docs/PRIVACY_POLICY.md'), ('How usage statistics work', BASE+'stats/#lang=en'), ('Usage statistics', BASE+'stats/report/'), ('Support the project', GH+'/blob/main/docs/DONATE.md'), ('Source code', GH), ('License: GPLv3', GH+'/blob/main/LICENSE')],
 terms='L×Box may be used only in compliance with the laws of the country where it is used.',
 langs='Language')
L['ru'] = dict(
 lang='ru', path='ru/', og='ru_RU',
 title='L×Box: VPN-клиент sing-box для Android (VLESS, WARP, Tailscale)',
 desc='Бесплатный клиент sing-box для Android с открытым кодом: VLESS, Hysteria2, AmneziaWG, WARP и Tailscale одновременно, маршруты по приложениям и доменам.',
 h1='VPN-клиент sing-box для Android, в котором несколько туннелей работают сразу',
 lead='L×Box (LxBox) — бесплатный VPN- и прокси-клиент с открытым кодом. VLESS, Cloudflare WARP, AmneziaWG и Tailscale работают рядом в одном ядре, а ваши правила решают, какое приложение и какой сайт куда идёт.',
 get='Скачать L×Box', fdroid='https://f-droid.org/ru/packages/com.leadaxe.lxbox/',
 under='Android 7.0 и новее. Root не нужен.',
 easy=dict(h='Впервые ставите VPN-клиент? Три шага — и работает', p='Не нужно знать, что такое протокол или конфиг.',
   steps=[('Скопируйте ссылку', 'Ту, что дал провайдер или владелец сервера: подписку, один сервер или несколько, файл WireGuard или профиль OpenVPN (.ovpn). Подойдёт любая. Ссылка lxbox:// добавляется одним нажатием.'),
          ('Вставьте её в L×Box', 'Приложение само определит формат и покажет, что нашло, прежде чем добавить.'),
          ('Нажмите Start', 'L×Box измерит серверы и подключится через самый быстрый. Если он перестанет отвечать, приложение перейдёт на следующий.')],
   warp='Ссылки пока нет? Get WARP в приложении сам настроит бесплатный туннель Cloudflare WARP: без своего сервера и без формы регистрации.',
   more='Пошаговая инструкция', slug='sing-box-android-import-config'),
 dg=dict(apps=['Браузер', 'Работа', 'Клиент NAS'], rules='правила', exits=['Сервер VLESS', 'WARP', 'Ваш tailnet'],
   alt='Схема: три приложения проходят через правила в ядре L×Box и одновременно выходят тремя путями: через сервер VLESS, Cloudflare WARP и tailnet.',
   cap='Пример настройки: три выхода работают сразу в единственном VPN-слоте, который даёт Android.'),
 uses_h='Для чего его ставят',
 uses=[
  ('Несколько VPN одновременно', 'Android разрешает одно активное VPN-приложение. Приложения VLESS, WARP и Tailscale вытесняют друг друга: туннель забирает то, что стартовало последним. L×Box запускает все три внутри одного ядра.', ['VLESS', '+ WARP', '+ Tailscale']),
  ('Прокси с выходом через WARP', 'Трафик идёт через ваш сервер VLESS, затем через Cloudflare WARP, и сайт назначения не видит адрес VPS. Приложение проверяет цепочку до сборки конфига и показывает задержку каждого хопа.', ['телефон', '→ сервер VLESS', '→ WARP', '→ сайт']),
  ('Свой tailnet без приложения Tailscale', 'Телефон входит в tailnet узлом внутри ядра: MagicDNS, exit node, пинг устройств. Остальной трафик идёт своим маршрутом.', ['телефон', '→ устройство tailnet']),
  ('Разные выходы для приложений и сайтов', 'Правило выбирает приложение, домен, IP-адрес, порт или сеть Wi-Fi и ведёт трафик в Направление — именованную группу серверов. Одновременно работает любое число Направлений.', ['приложение банка', '→ напрямую']),
  ('Много подписок в одном списке', 'Импорт по URL, из файла, по QR-коду или вставленной ссылке. L×Box убирает повторы, переписывает узлы правилами фильтра и сам обновляет подписки. Отдельные серверы можно выключить.', ['URL, файл, QR, ссылка', '→ один список']),
  ('Первый туннель без своего сервера', '«Получить WARP» регистрирует бесплатную учётную запись Cloudflare WARP и создаёт ключи WireGuard или MASQUE на устройстве. Приватный ключ не покидает телефон.', ['Получить WARP', '→ подключено']),
 ],
 shots_h='Экраны',
 shots=[('home', 'Список узлов: VLESS REALITY, WARP через MASQUE и WARP через AmneziaWG, у каждого свой пинг'),
        ('profiler', 'Профайлер: какое приложение открыло соединение, какое правило и какой выход сработали'),
        ('dns', 'Серверы DNS по UDP, DoT и DoH, напрямую или через VPN')],
 num_h='Числа',
 proto='Более 12 протоколов в любых сочетаниях:',
 num=[('Пересборка конфига при включённом VPN, 1000 узлов (5,6–7,5 с до переработки в ноябре–декабре 2026)', '0,41–1,01 с'),
      ('Пересборка конфига при включённом VPN, 6000 узлов', '0,49–0,82 с'),
      ('Самая долгая пауза окна во время этой пересборки', '0,28 с'),
      ('Разбор подписки на 4669 строк', '1,31–1,52 с')],
 cond='Замер на эмуляторе Android, release-сборка, 01.12.2026. Для 6000 узлов лимит узлов был поднят, по умолчанию он 1000. На телефоне время будет другим.',
 eco_h='Тот же автор, то же ядро',
 eco=[('Sing-Box Launcher', LAUNCHER, 'Клиент для Windows и macOS: подписки, правила маршрутизации, профайлер трафика.'),
      ('sing-box-lx', CORE, 'Ядро обоих приложений: форк sing-box с нативным XHTTP, AmneziaWG 2.0, исходящим MASQUE, балансировщиком round-robin и приостановкой простаивающих туннелей.')],
 priv_h='Без рекламы, без сторонней аналитики, без учётной записи',
 priv='Статистика использования — по желанию. Приложение спрашивает один раз при первом запуске: в версиях из Google Play и с GitHub галочка поставлена, в версии из F-Droid снята. Выключить статистику можно в любой момент.',
 links=[('Руководство пользователя', GH+'/blob/main/docs/USER_GUIDE.ru.md'), ('Политика приватности', GH+'/blob/main/docs/PRIVACY_POLICY.ru.md'), ('Как устроена статистика', BASE+'stats/#lang=ru'), ('Статистика использования', BASE+'stats/report/ru/'), ('Поддержать проект', GH+'/blob/main/docs/DONATE.ru.md'), ('Исходный код', GH), ('Лицензия GPLv3', GH+'/blob/main/LICENSE')],
 terms='Использовать L×Box можно только при соблюдении законов страны, где он применяется.',
 langs='Язык')
L['zh'] = dict(
 lang='zh-Hans', path='zh/', og='zh_CN',
 title='L×Box：Android 上的 sing-box VPN 客户端（VLESS、WARP、Tailscale）',
 desc='LxBox 是免费开源的 Android sing-box 客户端。VLESS、REALITY、XHTTP、Hysteria2、AmneziaWG、Cloudflare WARP 和 Tailscale 可以同时运行，并按应用和域名分流。',
 h1='能同时运行多条隧道的 Android sing-box 客户端',
 lead='L×Box（LxBox）是免费开源的 VPN 与代理客户端。VLESS、Cloudflare WARP、AmneziaWG 和 Tailscale 在同一个核心里并行工作，哪个应用、哪个网站走哪条路，由你的规则决定。',
 get='获取 L×Box', fdroid='https://f-droid.org/zh_Hans/packages/com.leadaxe.lxbox/',
 under='需要 Android 7.0 或更高版本，不需要 root。',
 easy=dict(h='第一次用这类应用？三步就能用', p='不需要知道什么是协议、什么是配置。',
   steps=[('复制链接', '服务商或服务器主人给你的那条：订阅、一个或多个服务器、WireGuard 文件或 OpenVPN 的 .ovpn 配置，都可以。lxbox:// 链接点一下就能添加。'),
          ('粘贴到 L×Box', '应用自己识别格式，添加之前先显示找到了什么。'),
          ('点 Start', 'L×Box 会测量各个服务器，通过最快的一个连接；它不再响应时，应用换到下一个。')],
   warp='还没有链接？应用里的 Get WARP 会自动配置免费的 Cloudflare WARP 隧道：不需要自己的服务器，也不用填注册表。',
   more='分步说明', slug='sing-box-android-import-config'),
 dg=dict(apps=['浏览器', '办公应用', 'NAS 应用'], rules='规则', exits=['VLESS 服务器', 'WARP', '你的 tailnet'],
   alt='示意图：三个应用经过 L×Box 核心中的规则，同时从三个出口离开：VLESS 服务器、Cloudflare WARP 和 tailnet。',
   cap='配置示例：Android 只提供一个 VPN 位置，三个出口在其中同时工作。'),
 uses_h='它能做什么',
 uses=[
  ('同时使用多个 VPN', 'Android 只允许一个 VPN 应用处于活动状态。VLESS、WARP 和 Tailscale 的应用会互相挤掉，最后启动的那个占用隧道。L×Box 在同一个核心里运行这三者。', ['VLESS', '+ WARP', '+ Tailscale']),
  ('代理之后从 WARP 出口', '流量先经过你的 VLESS 服务器，再经过 Cloudflare WARP，目标网站看不到你的 VPS 地址。应用会在生成配置之前检查这条链，并显示每一跳的延迟。', ['手机', '→ VLESS 服务器', '→ WARP', '→ 网站']),
  ('不装 Tailscale 应用也能进入 tailnet', '手机作为节点在核心内加入 tailnet，支持 MagicDNS、exit node 和设备 ping。其他流量仍走各自的路线。', ['手机', '→ tailnet 设备']),
  ('不同的应用和网站走不同出口', '规则可以匹配应用、域名、IP 地址、端口或 Wi-Fi 网络，并把流量送到一组命名的服务器。多个这样的组可以同时工作。', ['银行应用', '→ 直连']),
  ('大量订阅合并管理', '通过 URL、文件、二维码或粘贴链接导入。L×Box 会去除重复节点，可以单独停用某些服务器，用过滤规则改写节点，并自动更新订阅。', ['URL、文件、二维码、链接', '→ 一个节点列表']),
  ('没有服务器也能建立第一条隧道', '“获取 WARP”会注册免费的 Cloudflare WARP 账号，并在设备上生成 WireGuard 或 MASQUE 密钥。私钥不会离开手机。', ['获取 WARP', '→ 已连接']),
 ],
 shots_h='界面',
 shots=[('home', '节点列表：VLESS REALITY、MASQUE 方式的 WARP、AmneziaWG 方式的 WARP，各自显示延迟'),
        ('profiler', '性能分析：哪个应用建立了连接，命中了哪条规则、走了哪个出口'),
        ('dns', 'UDP、DoT、DoH 的 DNS 服务器，可直连或经过 VPN')],
 num_h='数据',
 proto='12 种以上的协议，可任意组合：',
 num=[('VPN 开启时重新生成配置，1000 个节点（2026 年 11–12 月改进之前为 5.6–7.5 秒）', '0.41–1.01 秒'),
      ('VPN 开启时重新生成配置，6000 个节点', '0.49–0.82 秒'),
      ('上述过程中应用窗口最长的停顿', '0.28 秒'),
      ('解析 4669 行的订阅', '1.31–1.52 秒')],
 cond='测试条件：Android 模拟器，release 版本，2026 年 12 月 1 日。6000 个节点的测试调高了节点上限，默认上限为 1000。手机上的耗时会有所不同。',
 eco_h='同一作者，同一核心',
 eco=[('Sing-Box Launcher', LAUNCHER, 'Windows 和 macOS 桌面客户端，提供订阅、路由规则和流量分析。'),
      ('sing-box-lx', CORE, '两个应用共用的核心：sing-box 的分支，增加了原生 XHTTP、AmneziaWG 2.0、MASQUE outbound、轮询负载均衡和空闲隧道挂起。')],
 priv_h='没有广告，没有第三方统计分析，不需要账号',
 priv='使用情况统计是可选的。应用在首次启动时询问一次：Google Play 版和 GitHub 版默认勾选，F-Droid 版默认不勾选。你可以随时关闭统计。',
 links=[('用户指南（英文）', GH+'/blob/main/docs/USER_GUIDE.md'), ('隐私政策（英文）', GH+'/blob/main/docs/PRIVACY_POLICY.md'), ('使用统计的工作方式（英文）', BASE+'stats/#lang=en'), ('使用统计', BASE+'stats/report/'), ('支持项目（英文）', GH+'/blob/main/docs/DONATE.md'), ('源代码', GH), ('许可证：GPLv3', GH+'/blob/main/LICENSE')],
 terms='使用 L×Box 须遵守使用地所在国家的法律。',
 langs='语言')
NAMES = [('en', 'English'), ('ru', 'Русский'), ('zh', '简体中文')]

_T = pathlib.Path(__file__).parent / 'theme'
_css = lambda n: '\n' + ''.join(l for l in (_T / n).read_text(encoding='utf-8').splitlines(True) if not l.startswith('/*'))
SITE_CSS = _css('tokens.css') + _css('chrome.css')
BASE_CSS = SITE_CSS + _css('base.css') + _css('live.css')
CSS = BASE_CSS + _css('home.css')
e = html.escape
UI = json.loads((pathlib.Path(__file__).parent / 'content/ui.json').read_text(encoding='utf-8'))
SHOTS = json.loads((pathlib.Path(__file__).parent / 'content/shots.json').read_text(encoding='utf-8'))
AI = json.loads((pathlib.Path(__file__).parent / 'content/assistant.json').read_text(encoding='utf-8'))
PICK = json.loads((pathlib.Path(__file__).parent / 'content/picker.json').read_text(encoding='utf-8'))
ART = articles.load()
# В <head> каждой страницы: тема до первой отрисовки и общий скрипт
HEAD_JS = lambda up: '<script>try{var t=localStorage.getItem("lx-theme");if(t)document.documentElement.dataset.theme=t}catch(e){}</script>\n<script defer src="' + up + 'assets/site.js?v=5"></script>'

CMP = json.loads((pathlib.Path(__file__).parent / 'content/compare.json').read_text(encoding='utf-8')) if (pathlib.Path(__file__).parent / 'content/compare.json').exists() else None

def compare(k):
    """Таблица «что умеет клиент»: данные и источники — content/compare.json."""
    if not CMP or k not in CMP['text']: return ''
    t = CMP['text'][k]; i = 1 if k == 'en' else 2
    head = '<th scope="col"></th>' + ''.join(f'<th scope="col" data-c="{n}">{e(c["name"])}</th>' for n, c in enumerate(CMP['clients']))
    def cell(n, c, fid):
        f = c['f'].get(fid, {}); v = f.get('v', 'none'); s = e(f[k] if v == 'part' else t[v])
        if f.get('url'): s = f'<a href="{e(f["url"])}" rel="noopener">{s}</a>'
        return f'<td data-c="{n}" data-v="{v}">{s}</td>'
    rows = ''.join(f'<tr><th scope="row">{e(f[i])}</th>' + ''.join(cell(n, c, f[0]) for n, c in enumerate(CMP['clients'])) + '</tr>\n' for f in CMP['features'])
    return f'''<section class="w" id="compare">
<h2>{e(t['h'])}</h2>
<p class="s">{e(t['p'])}</p>
<div class="cmpw" tabindex="0"><table class="cmp"><thead><tr>{head}</tr></thead>
<tbody>
{rows}</tbody></table></div>
<p id="cmp-out" aria-live="polite" data-t="{e(t['out'])}" data-empty="{e(t['empty'])}">{e(t['empty'])}</p>
<p class="s">{e(t['note'])}</p>
</section>
'''

def easy(k):
    t = L[k]["easy"]
    li = ''.join(f'<li><b>{e(a)}</b><p>{e(b)}</p></li>' for a, b in t['steps'])
    more = '' if k == 'zh' else f' <a href="{t["slug"]}/">{e(t["more"])}</a>'
    return f'<section class="easy"><div class="w"><h2>{e(t["h"])}</h2><p class="ep">{e(t["p"])}</p><ol class="e3">{li}</ol><p class="ew">{e(t["warp"])}{more}</p></div></section>\n'

def figs(items, k, up):
    li = {'en': 0, 'ru': 1, 'zh': 2}[k]
    return ''.join(f'<figure data-t="{e(h["t"][li])}"><img src="{up}assets/shots/{h["f"]}.webp" width="540" height="1200" loading="lazy" alt="{e(h["t"][li])}: {e(h["c"][li])}"><figcaption><b>{e(h["t"][li])}</b> {e(h["c"][li])}</figcaption></figure>\n' for h in items)

def assistant(k, up):
    t = AI['text'][k]
    more = '<p class="ew"><a href="ai-agent-first-day/">Отчёт о первом дне работы помощника: 126 обращений за сутки</a> · <a href="https://habr.com/ru/articles/1125370/" rel="noopener">Как устроен помощник: статья на Хабре</a></p>' if k == 'ru' else ''
    return f'<section class="ai" id="assistant"><div class="w"><p class="tag">{e(t["tag"])}</p><h2>{e(t["h"])}</h2><p class="ep">{e(t["p"])}</p><div class="shots" tabindex="0">\n{figs(AI["shots"], k, up)}</div>{more}</div></section>\n'

def report():
    """Отчёт о первом дне помощника: одна русская страница, данные в content/first-day.json."""
    d = json.loads((pathlib.Path(__file__).resolve().parent / 'content/first-day.json').read_text(encoding='utf-8')); t = L['ru']
    path = 'ru/' + d['slug'] + '/'; url = BASE + path; up = '../../'; n = 0; secs = ''
    for i, p in enumerate(d['parts']):
        lis = ''.join(f'<li>{x}</li>\n' for x in p['items'])
        secs += f'<details{" open" if not i else ""}><summary><b>{e(p["name"])}</b> <span>{e(p["sub"])}</span> <em>{n + 1}–{n + len(p["items"])}</em></summary>\n' + (f'<p class="rn">{p["intro"]}</p>\n' if p['intro'] else '') + f'<ol start="{n + 1}">\n{lis}</ol>\n' + (f'<p class="rn">{p["outro"]}</p>\n' if p['outro'] else '') + '</details>\n'
        n += len(p['items'])
    meta = ''.join(f'<div><dt>{e(a)}</dt><dd>{e(v)}</dd></div>' for a, v in d['meta'])
    kpi = ''.join(f'<li><b>{e(a)}</b> {e(v)}</li>' for a, v in d['kpi'])
    summ = ''.join(f'<tr><th scope="row">{e(a)}</th><td>{e(v)}</td></tr>' for a, v in d['sum'])
    cta = ''.join('<li><a' + ('' if i else ' class="p"') + f' href="{u}">{e(a)}</a></li>' for i, (a, u) in enumerate(d['cta']))
    ld = {'@context': 'https://schema.org', '@type': 'Article', 'headline': d['h1'], 'description': d['desc'], 'inLanguage': 'ru', 'datePublished': d['date'], 'url': url, 'author': {'@type': 'Organization', 'name': 'L×Box'}}
    css = _css('report.css')
    links = ''.join(f'<li><a href="{u}">{e(a)}</a></li>' for a, u in t['links'])
    s = f"""<!doctype html>
<html lang="ru">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>{e(d['title'])}</title>
<meta name="description" content="{e(d['desc'])}">
<link rel="canonical" href="{url}">
<link rel="alternate" hreflang="ru" href="{url}">
<link rel="alternate" hreflang="x-default" href="{url}">
<meta property="og:type" content="article">
<meta property="og:site_name" content="L×Box">
<meta property="og:title" content="{e(d['title'])}">
<meta property="og:description" content="{e(d['desc'])}">
<meta property="og:url" content="{url}">
<meta property="og:locale" content="ru_RU">
<meta property="article:published_time" content="{d['date']}">
<meta property="og:image" content="{BASE}assets/og.png">
<meta name="twitter:card" content="summary_large_image">
<link rel="icon" type="image/png" sizes="180x180" href="{up}assets/icon-180.png">
<script type="application/ld+json">
{json.dumps(ld, ensure_ascii=False, indent=1)}
</script>
<style>{CSS}
{css}</style>
{HEAD_JS(up)}
</head>
<body>
<header class="site-head"><div class="w"><a class="brand" href="../"><img src="{up}assets/icon-180.png" width="36" height="36" alt="">L×Box</a><nav aria-label="Язык"><a href="{up}" hreflang="en" lang="en">English</a><a href="../" hreflang="ru" lang="ru" aria-current="page">Русский</a></nav></div></header>
<main class="w">
<div class="rep">
<p class="rk">Служебный документ · смена № 1</p>
<h1>{e(d['h1'])}</h1>
<p class="rb">{e(d['by'])}</p>
<dl class="rm">{meta}</dl>
<p class="rl">{e(d['lead'])}</p>
<ul class="rkpi">{kpi}</ul>
<p class="ro">{e(d['open'])}</p>
{secs}<h2>{e(d['sum_h'])}</h2>
<table class="rs"><tbody>{summ}</tbody></table>
<p class="rn">{e(d['note'])}</p>
<div class="rc"><h2>{e(d['cta_h'])}</h2><p>{e(d['cta_p'])}</p><ul class="get">{cta}</ul></div>
</div>
</main>
<footer class="site-foot"><div class="w"><ul>{links}</ul><p class="s">{e(t['terms'])}</p></div></footer>
</body>
</html>
"""
    (OUT / path).mkdir(parents=True, exist_ok=True); (OUT / path / 'index.html').write_text(s, encoding='utf-8')
    return f'  <url>\n    <loc>{url}</loc>\n    <xhtml:link rel="alternate" hreflang="ru" href="{url}"/>\n    <xhtml:link rel="alternate" hreflang="x-default" href="{url}"/>\n  </url>\n'

def picker(k):
    if k not in PICK['text']: return ''
    t = PICK['text'][k]; i = 1 if k == 'en' else 2
    slugs = []
    for w in PICK['map'].values():
        for n in w.values():
            for ss in n.values():
                for s in ss:
                    if s not in ART: sys.exit(f'picker.json: нет материала {s}')
                    if s not in slugs: slugs.append(s)
    qs = ''.join(f'<fieldset data-q="{q["id"]}"><legend>{e(q[k])}</legend><div>' + ''.join(f'<button type="button" value="{a[0]}" aria-pressed="false">{e(a[i])}</button>' for a in q['a']) + '</div></fieldset>\n' for q in PICK['q'])
    cards = ''.join(f'<li data-s="{s}" hidden><h3><a href="{s}/">{articles.inline(ART[s][k]["h1"], str)}</a></h3><p>{e(ART[s][k]["card"])}</p></li>\n' for s in slugs)
    get = f'<ul class="get get-phone"><li><a class="p" href="{PLAY}">Google Play</a></li><li><a href="{L[k]["fdroid"]}">F-Droid</a></li><li><a href="{REL}">GitHub Releases</a></li></ul>'
    getpc = f'<div class="get-pc" hidden><p class="s">{e(t["pc"])}</p><ul class="get"><li><a class="p" href="{LAUNCHER}/releases/latest">{e(t["pcget"])}</a></li></ul></div>'
    return f'''<section class="pick" id="pick" hidden data-map="{e(json.dumps(PICK['map'], ensure_ascii=False, separators=(',', ':')))}"><div class="w">
<h2>{e(t['h'])}</h2>
<p class="s">{e(t['p'])}</p>
{qs}<p class="wait">{e(t['wait'])}</p>
<div class="res" hidden><h3>{e(t['res'])}</h3>
<ul class="cards">
{cards}</ul>
{get}{getpc}
<p class="s"><a href="cases/">{e(t['all'])}</a></p></div>
</div></section>
'''
# Разбор к каждому пункту раздела «Для чего его ставят» (по порядку пунктов)
USE_CASE = ['android-one-vpn-three-networks', 'vless-over-warp-android', 'two-tailscale-networks-android', None,None, 'wireguard-and-warp-android']

def diagram(d):
    ys = [40, 130, 220]; o = []
    for i, y in enumerate(ys):
        col = ['var(--hot)', 'var(--ink)', 'var(--hot)'][i]
        dash = ' stroke-dasharray="7 6"' if i == 2 else ''
        o.append('<g class="ln">')
        o.append(f'<rect x="0" y="{y-38}" width="420" height="60" fill="transparent"/>')
        o.append(f'<text x="4" y="{y-17}">{e(d["apps"][i])}</text>')
        o.append(f'<text x="410" y="{y-17}" text-anchor="end">{e(d["exits"][i])}</text>')
        o.append(f'<path d="M12 {y}H100C125 {y} 125 130 150 130" fill="none" stroke="{col}" stroke-width="4"{dash}/>')
        o.append(f'<path d="M270 130C295 130 295 {y} 320 {y}H398" fill="none" stroke="{col}" stroke-width="4"{dash}/>')
        o.append(f'<path d="M396 {y-8}L410 {y}L396 {y+8}Z" fill="{col}"/>')
        o.append(f'<circle cx="12" cy="{y}" r="7" fill="var(--bg)" stroke="{col}" stroke-width="4"/>')
        o.append('</g>')
    o.append('<rect x="148" y="92" width="124" height="76" rx="14" fill="var(--core)"/>')
    o.append('<text class="c" x="210" y="126" text-anchor="middle" style="font-size:20px;font-weight:800">L×Box</text>')
    o.append(f'<text class="c" x="210" y="148" text-anchor="middle">{e(d["rules"])}</text>')
    return f'<svg viewBox="0 0 420 240" role="img" aria-label="{e(d["alt"])}">' + ''.join(o) + '</svg>'

def head_links(path):
    u = BASE + path
    alts = ''.join(f'<link rel="alternate" hreflang="{L[k]["lang"]}" href="{BASE}{L[k]["path"]}">\n' for k, _ in NAMES)
    return f'<link rel="canonical" href="{u}">\n{alts}<link rel="alternate" hreflang="x-default" href="{BASE}">'

def page(k):
    t = L[k]; up = '../' if t['path'] else ''
    url = BASE + t['path']
    ld = {'@context': 'https://schema.org', '@type': 'SoftwareApplication', 'name': 'L×Box', 'alternateName': 'LxBox',
          'description': t['desc'], 'url': url, 'inLanguage': t['lang'], 'image': BASE + 'assets/icon-180.png',
          'screenshot': [f'{BASE}assets/shots/{h["f"]}.webp' for h in SHOTS],
          'operatingSystem': 'Android', 'applicationCategory': 'UtilitiesApplication',
          'offers': {'@type': 'Offer', 'price': '0', 'priceCurrency': 'USD'},
          'license': 'https://www.gnu.org/licenses/gpl-3.0.html', 'downloadUrl': REL,
          'sameAs': [GH, PLAY, L['en']['fdroid']],
          'author': {'@type': 'Person', 'name': 'Leadaxe', 'url': 'https://github.com/Leadaxe'}}
    langs = ''.join(f'<a href="{(up + L[c]["path"]) or "./"}" hreflang="{L[c]["lang"]}" lang="{L[c]["lang"]}"' + (' aria-current="page"' if c == k else '') + f'>{n}</a>' for c, n in NAMES)
    x = articles.T[k]; cup = up if k == 'zh' else ''
    more = lambda s: f'<p class="more"><a href="{cup}{s}/">{x["read"]}</a></p>' if s else ''
    uses = ''.join(f'<li><h3>{e(h)}</h3><p>{e(p)}</p><p class="r">' + ' '.join(f'<span>{e(v)}</span>' for v in r) + f'</p>{more(s)}</li>\n' for (h, p, r), s in zip(t['uses'], USE_CASE))
    shots = figs(SHOTS, k, up)
    num = ''.join(f'<tr><th scope="row">{e(a)}</th><td>{e(b)}</td></tr>\n' for a, b in t['num'])
    eco = ''.join(f'<div><h3><a href="{u}">{e(n)}</a></h3><p>{e(d)}</p></div>\n' for n, u, d in t['eco'])
    links = ''.join(f'<li><a href="{u}">{e(n)}</a></li>' for n, u in t['links'])
    ogalts = ''.join(f'<meta property="og:locale:alternate" content="{L[c]["og"]}">\n' for c, _ in NAMES if c != k)
    sep = '、' if k == 'zh' else ', '
    return f'''<!doctype html>
<html lang="{t['lang']}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>{e(t['title'])}</title>
<meta name="description" content="{e(t['desc'])}">
{head_links(t['path'])}
<meta property="og:type" content="website">
<meta property="og:site_name" content="L×Box">
<meta property="og:title" content="{e(t['title'])}">
<meta property="og:description" content="{e(t['desc'])}">
<meta property="og:url" content="{url}">
<meta property="og:locale" content="{t['og']}">
{ogalts}<meta property="og:image" content="{BASE}assets/og.png">
<meta property="og:image:width" content="1200">
<meta property="og:image:height" content="630">
<meta property="og:image:alt" content="L×Box, a sing-box VPN client for Android">
<meta name="twitter:card" content="summary_large_image">
<meta name="twitter:title" content="{e(t['title'])}">
<meta name="twitter:description" content="{e(t['desc'])}">
<meta name="twitter:image" content="{BASE}assets/og.png">
<link rel="icon" type="image/png" sizes="180x180" href="{up}assets/icon-180.png">
<link rel="apple-touch-icon" href="{up}assets/icon-180.png">
<script type="application/ld+json">
{json.dumps(ld, ensure_ascii=False, indent=1)}
</script>
<style>{CSS}</style>
{HEAD_JS(up)}
</head>
<body>
<header class="site-head"><div class="w"><a class="brand" href="./"><img src="{up}assets/icon-180.png" width="36" height="36" alt="">L×Box</a><nav aria-label="{t['langs']}">{langs}</nav></div></header>
<main>
<section class="hero w">
<div>
<h1>{e(t['h1']).replace('sing-box', '<span class="n">sing-box</span>')}</h1>
<p class="lead">{e(t['lead'])}</p>
<ul class="get" aria-label="{e(t['get'])}"><li><a class="p" href="{PLAY}">Google Play</a></li><li><a href="{t['fdroid']}">F-Droid</a></li><li><a href="{REL}">GitHub Releases</a></li></ul>
<p class="s">{e(t['under'])}</p>
<p class="live" id="live" hidden data-repo="Leadaxe/LxBox" data-href="{REL}"></p>
</div>
<figure class="dg">{diagram(t['dg'])}<figcaption>{e(t['dg']['cap'])}</figcaption></figure>
</section>
{easy(k)}<section class="w">
<h2>{e(t['shots_h'])}</h2>
<div class="shots" id="shots" tabindex="0">
{shots}</div>
</section>
{picker(k)}<section class="w">
<h2>{e(t['uses_h'])}</h2>
<ul class="uses">
{uses}</ul>
<p class="allc"><a href="{cup}cases/">{x['all']}</a></p>
</section>
{assistant(k, up)}{compare(k)}<section class="w">
<h2>{e(t['num_h'])}</h2>
<p class="proto"><b>{e(t['proto'])}</b> {sep.join(PROTO)}{'。' if k == 'zh' else '.'}</p>
<table>
{num}</table>
<p class="s">{e(t['cond'])}</p>
</section>
<section class="w">
<h2>{e(t['eco_h'])}</h2>
<div class="two">
{eco}</div>
</section>
<section class="priv"><div class="w">
<h2>{e(t['priv_h'])}</h2>
<p>{e(t['priv'])}</p>
</div></section>
</main>
<footer class="site-foot"><div class="w"><ul>{links}</ul><p class="s">{e(t['terms'])}</p></div></footer>
</body>
</html>
'''

for k, _ in NAMES:
    p = OUT / L[k]['path']; p.mkdir(exist_ok=True); (p / 'index.html').write_text(page(k), encoding='utf-8')

(OUT / '404.html').write_text(f'''<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="robots" content="noindex">
<title>Page not found | L×Box</title>
<link rel="icon" type="image/png" href="/LxBox/assets/icon-180.png">
<style>{CSS}</style>
</head>
<body>
<header class="site-head"><div class="w"><a class="brand" href="/LxBox/"><img src="/LxBox/assets/icon-180.png" width="36" height="36" alt="">L×Box</a></div></header>
<main class="w"><section>
<h1>This page does not exist</h1>
<p class="lead">Open the L×Box page in your language:</p>
<ul class="get"><li><a class="p" href="/LxBox/">English</a></li><li><a href="/LxBox/ru/" lang="ru">Русский</a></li><li><a href="/LxBox/zh/" lang="zh-Hans">简体中文</a></li></ul>
</section></main>
</body>
</html>
''', encoding='utf-8')
urls = ''
for k, _ in NAMES:
    alts = ''.join(f'    <xhtml:link rel="alternate" hreflang="{L[c]["lang"]}" href="{BASE}{L[c]["path"]}"/>\n' for c, _ in NAMES)
    urls += f'  <url>\n    <loc>{BASE}{L[k]["path"]}</loc>\n{alts}    <xhtml:link rel="alternate" hreflang="x-default" href="{BASE}"/>\n  </url>\n'
A, extra = articles.build(globals()); urls += extra
urls += report()
print('статей:', len(A), '(en и ru)')
(OUT / 'sitemap.xml').write_text(f'<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" xmlns:xhtml="http://www.w3.org/1999/xhtml">\n{urls}</urlset>\n', encoding='utf-8')
(OUT / 'robots.txt').write_text(f'User-agent: *\nAllow: /\n\nSitemap: {BASE}sitemap.xml\n')
# Общая основа оформления отдельным файлом: её подключают страницы вне сборщика (статистика)
(OUT / 'assets').mkdir(exist_ok=True)
import shutil
(OUT / 'assets/shots').mkdir(parents=True, exist_ok=True)
for _f in sorted((pathlib.Path(__file__).parent / 'shots').glob('*.webp')): shutil.copyfile(_f, OUT / 'assets/shots' / _f.name)
(OUT / 'assets/site.js').write_text('var UI=' + json.dumps(UI, ensure_ascii=False, separators=(',', ':')) + ';\n' + (_T / 'site.js').read_text(encoding='utf-8'), encoding='utf-8')
(OUT / 'assets/site.css').write_text('/* L×Box: цвета, шрифт, шапка и подвал сайта. Собирается из темы, руками не править. */' + SITE_CSS, encoding='utf-8')

# Картинки пересобираются только по ключу --assets: повторное сжатие меняет байты без причины
if '--assets' not in sys.argv: sys.exit()
from PIL import Image, ImageDraw, ImageFont, ImageFilter  # нужен только для картинок
A = OUT / 'assets'; A.mkdir(exist_ok=True)
ss = REPO / 'fastlane/metadata/android/en-US/images/phoneScreenshots'
icon = Image.open(REPO / 'app/assets/icons/app_icon.png').convert('RGBA')
icon.resize((180, 180), Image.LANCZOS).save(A / 'icon-180.png', optimize=True)
for n, f in (('home', '1'), ('profiler', '6'), ('dns', '3')):
    im = Image.open(ss / f'{f}.png').convert('RGB').crop((0, 0, 1080, 2320)).resize((540, 1160), Image.LANCZOS)
    im.save(A / f'{n}.webp', quality=82, method=6)
def font(sz, i):
    return ImageFont.truetype('/System/Library/Fonts/Avenir Next.ttc', sz, index=i)
og = Image.new('RGB', (1200, 630), '#101a33'); d = ImageDraw.Draw(og)
og.paste(icon.resize((116, 116), Image.LANCZOS), (72, 72), icon.resize((116, 116), Image.LANCZOS))
d.text((212, 80), 'L×Box', font=font(82, 0), fill='white')
d.multiline_text((72, 246), 'sing-box VPN client\nfor Android', font=font(60, 0), fill='#ff9440', spacing=8)
d.multiline_text((72, 444), 'VLESS, WARP, AmneziaWG and Tailscale\nat the same time. Free and open source.', font=font(33, 5), fill='#c9d1e4', spacing=10)
sh = Image.open(ss / '1.png').convert('RGB').crop((0, 0, 1080, 1650)); sh = sh.resize((360, 550), Image.LANCZOS)
m = Image.new('L', sh.size, 0); ImageDraw.Draw(m).rounded_rectangle((0, 0, 360, 620), 28, fill=255)
og.paste(sh, (770, 80), m)
og.save(A / 'og.png', optimize=True)
