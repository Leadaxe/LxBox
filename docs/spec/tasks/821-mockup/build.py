"""Рисует mockup.html (адреса вымышленные). Запуск: python3 build.py"""
import pathlib
def ic(p, s=12, c='#46464f'): return f'<svg width="{s}" height="{s}" viewBox="0 0 24 24" fill="{c}"><path d="{p}"/></svg>'
SYNC='M12 4V1L8 5l4 4V6c3.31 0 6 2.69 6 6 0 1.01-.25 1.97-.7 2.8l1.46 1.46A7.93 7.93 0 0020 12c0-4.42-3.58-8-8-8zm0 14c-3.31 0-6-2.69-6-6 0-1.01.25-1.97.7-2.8L5.24 7.74A7.93 7.93 0 004 12c0 4.42 3.58 8 8 8v3l4-4-4-4v3z'
CLOCK='M12 2a10 10 0 100 20 10 10 0 000-20zm0 18a8 8 0 110-16 8 8 0 010 16zm.5-13H11v6l5.2 3.2.8-1.3-4.5-2.7z'
ERR='M11 15h2v2h-2zm0-8h2v6h-2zm1-5a10 10 0 100 20 10 10 0 000-20zm0 18a8 8 0 110-16 8 8 0 010 16z'
INFO='M11 7h2v2h-2zm0 4h2v6h-2zm1-9a10 10 0 100 20 10 10 0 000-20zm0 18a8 8 0 110-16 8 8 0 010 16z'
DNS='M20 13H4c-.55 0-1 .45-1 1v6c0 .55.45 1 1 1h16c.55 0 1-.45 1-1v-6c0-.55-.45-1-1-1zM7 19a2 2 0 110-4 2 2 0 010 4zM20 3H4c-.55 0-1 .45-1 1v6c0 .55.45 1 1 1h16c.55 0 1-.45 1-1V4c0-.55-.45-1-1-1zM7 9a2 2 0 110-4 2 2 0 010 4z'
BACK='M20 11H7.8l5.6-5.6L12 4l-8 8 8 8 1.4-1.4L7.8 13H20z'
REF='M17.65 6.35A8 8 0 1019.73 14h-2.08A6 6 0 1112 6c1.66 0 3.14.69 4.22 1.78L13 11h7V4z'
MORE='M12 8a2 2 0 100-4 2 2 0 000 4zm0 2a2 2 0 100 4 2 2 0 000-4zm0 6a2 2 0 100 4 2 2 0 000-4z'
T={
'en':dict(srv='Servers',sub='Subscriptions &amp; proxy',ph='Subscription URL or proxy link',nodes='8 nodes',ago='just now',
 err='Error: HandshakeException: Handshake error in client (OS Error: CERTIFICATE_VERIFY_FAILED: self signed certificate(handshake.cc:393))',
 fail='(1 fails)',q='Is this a proxy, not a subscription?',act='Add as HTTPS proxy',user='Username: alice',
 rep='Replaces the subscription entry in the list.',
 cert='The server certificate did not pass verification. While verification is on, this proxy will not connect.',
 skip='Do not verify the certificate',
 risk='If turned on, someone on the network could pose as this proxy and see your username, password and unencrypted traffic.',
 cancel='Cancel',add='Add',res='HTTPS server',
 h=['Now','New: hint in the row','Tap: confirmation','Result, switch turned on']),
'ru':dict(srv='Серверы',sub='Подписки и прокси',ph='URL подписки или proxy-ссылка',nodes='8 узлов',ago='только что',
 err='Ошибка: HandshakeException: Handshake error in client (OS Error: CERTIFICATE_VERIFY_FAILED: self signed certificate(handshake.cc:393))',
 fail='(1 сбой)',q='Это прокси, а не подписка?',act='Добавить как HTTPS-прокси',user='Имя пользователя: alice',
 rep='Заменит запись подписки в списке.',
 cert='Сертификат сервера не прошёл проверку. Пока проверка включена, этот прокси не подключится.',
 skip='Не проверять сертификат',
 risk='Если включить, кто-то в сети сможет выдать себя за этот прокси и увидеть имя пользователя, пароль и незашифрованный трафик.',
 cancel='Отмена',add='Добавить',res='Сервер HTTPS',
 h=['Было','Стало: подсказка в строке','Нажатие: подтверждение','Итог, переключатель включён'])}
def row(title,body,right=''):
    return f'<div class=row><div class=grab>⠿</div><div class="sw on"><i></i></div><div class=tx><b>{title}</b>{body}</div><div class=rt>{right}</div></div>'
def phone(t,mode):
    nord=row('Nord Cloud',f'<p>{t["nodes"]} {ic(SYNC)} 12h {ic(CLOCK)} {t["ago"]}</p>')
    base=f'<p>{t["err"]} {ic(SYNC)} 1d <span class=red>{t["fail"]}</span></p>'
    hint=f'<p class=hint>{ic(ERR,14,"#B45F00")}<span>{t["q"]} <a>{t["act"]}</a></span></p>'
    if mode==0: r=row('proxy.example.com',base)
    elif mode in(1,2): r=row('proxy.example.com',base+hint)
    else: r=row('Office',f'<p>{ic(INFO,14)} {t["res"]}</p>',ic(DNS,20))
    dlg=''
    if mode==2: dlg=f'''<div class=scrim><div class=dlg><h3>{t["act"]}</h3><b>Office</b><p class=m>proxy.example.com:8443<br>{t["user"]}</p><p class=m>{t["rep"]}</p>
<p class="hint c">{ic(ERR,14,"#B45F00")}<span>{t["cert"]}</span></p><div class=opt><div><div>{t["skip"]}</div><p class=m>{t["risk"]}</p></div><div class=sw><i></i></div></div>
<div class=btn><a class=tb>{t["cancel"]}</a><a class=fb>{t["add"]}</a></div></div></div>'''
    return f'<div class=col><h2>{t["h"][mode]}</h2><div class=ph><div class=bar>{ic(BACK,22,"#1b1b21")}<div><div class=ti>{t["srv"]}</div><small>{t["sub"]}</small></div><span></span>{ic(REF,22)}{ic(MORE,22)}</div><div class=inp><div>{t["ph"]}</div><i>+</i></div>{nord}{r}{dlg}</div></div>'
css='''*{box-sizing:border-box}body{margin:0;padding:28px;background:#e9e8ef;font-family:Roboto,"Helvetica Neue",Arial,sans-serif;color:#1b1b21;width:1580px}
h1{font-size:22px;margin:0 0 6px}.in{font:14px ui-monospace,Menlo,monospace;margin:0 0 18px}.set{display:flex;gap:20px;margin-bottom:28px}.col h2{font-size:15px;margin:0 0 8px}
.ph{position:relative;width:366px;height:480px;background:#fbf8ff;border-radius:22px;padding:14px 10px;overflow:hidden;box-shadow:0 1px 5px #0003}
.bar{display:flex;align-items:center;gap:16px;padding:6px 6px 14px}.bar span{flex:1}.ti{font-size:20px}.bar small{font-size:12px}
.inp{display:flex;gap:8px;align-items:center;margin-bottom:12px}.inp div{flex:1;border:1px solid #777680;border-radius:4px;padding:9px 12px;font-size:13px;color:#46464f}.inp i{width:36px;height:36px;border-radius:50%;background:#515b92;color:#fff;font:26px/34px Arial;text-align:center}
.row{display:flex;align-items:center;gap:8px;border-bottom:1px solid #c7c5d0;padding:8px 0}.grab{width:16px;align-self:stretch;background:#e4e1e9;border-radius:4px;display:flex;align-items:center;justify-content:center;font-size:12px}
.sw{flex:none;width:46px;height:28px;border-radius:14px;border:2px solid #777680;background:#e4e1e9;position:relative}.sw i{position:absolute;left:5px;top:5px;width:14px;height:14px;border-radius:50%;background:#777680}.sw.on{background:#515b92;border-color:#515b92}.sw.on i{left:20px;top:2px;width:20px;height:20px;background:#fff}
.tx{flex:1;min-width:0;font-size:13px}.tx b{font-weight:500}.tx p{margin:3px 0 0;font-size:12px;line-height:1.4;color:#46464f;overflow-wrap:anywhere}svg{vertical-align:-2px;flex:none}.red{color:#ba1a1a}
p.hint{display:flex;gap:4px;color:#B45F00!important}.hint svg{margin-top:2px}.hint a{color:#515b92;text-decoration:underline dashed;text-underline-offset:3px;margin-left:4px}
.scrim{position:absolute;inset:0;background:#0007;display:flex;align-items:center;justify-content:center}.dlg{width:318px;background:#e9e7ef;border-radius:26px;padding:22px;font-size:14px}.dlg h3{font-size:21px;font-weight:400;margin:0 0 14px}.dlg p{margin:4px 0 0;font-size:12.5px;line-height:1.4}.m{color:#46464f}.dlg p.m+p.m{margin-top:10px}.dlg p.c{margin-top:12px}
.opt{display:flex;gap:10px;align-items:center;margin-top:12px}.opt>div:first-child{flex:1}.btn{display:flex;justify-content:flex-end;gap:8px;margin-top:18px}.btn a{padding:9px 18px;border-radius:20px;font-weight:500;color:#515b92}.btn .fb{background:#515b92;color:#fff}'''
body=''.join(f'<h1>{n}</h1><p class=in>https://alice:secret@proxy.example.com:8443#Office</p><div class=set>{"".join(phone(T[l],m) for m in range(4))}</div>' for l,n in(('en','English'),('ru','Русский')))
pathlib.Path(__file__).with_name('mockup.html').write_text(f'<!doctype html><html lang=ru><meta charset=utf-8><title>HTTPS proxy hint</title><style>{css}</style><body>{body}</body></html>')
