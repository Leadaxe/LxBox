"""Небольшой разбор Markdown: заголовки, абзацы, списки (с одним вложением и блоками внутри), таблицы, код, цитаты."""
import html, re
e = html.escape

def slug(t):
    return re.sub(r'[^\w\- ]', '', re.sub(r'\[([^\]]*)\]\([^)]*\)', r'\1', t).replace('`', '').strip().lower()).replace(' ', '-')

def inline(t, link):
    keep = []
    def code(m): keep.append(f'<code>{e(m[1])}</code>'); return f'\0{len(keep)-1}\0'
    t = e(re.sub(r'`([^`]+)`', code, t), quote=False)
    t = re.sub(r'\[([^\]]+)\]\(([^)\s]+)\)', lambda m: f'<a href="{e(link(html.unescape(m[2])))}">{m[1]}</a>', t)
    t = re.sub(r'\*\*(.+?)\*\*', r'<b>\1</b>', t)
    t = re.sub(r'\*(.+?)\*', r'<i>\1</i>', t)
    return re.sub('\0(\\d+)\0', lambda m: keep[int(m[1])], t)

ITEM = re.compile(r'(\d+\.|-) +(.*)')

def render(src, link):
    L = src.strip('\n').split('\n'); out = []; i = 0
    while i < len(L):
        l = L[i]
        if not l.strip(): i += 1; continue
        if l.startswith('```'):
            j = i + 1
            while not L[j].startswith('```'): j += 1
            out.append('<pre tabindex="0"><code>' + e('\n'.join(L[i+1:j])) + '</code></pre>'); i = j + 1; continue
        if m := re.match(r'(#{2,3}) (.*)', l):
            n = len(m[1]); out.append(f'<h{n} id="{slug(m[2])}">{inline(m[2], link)}</h{n}>'); i += 1; continue
        if l.startswith('>'):
            j = i
            while j < len(L) and L[j].startswith('>'): j += 1
            out.append('<blockquote>' + render('\n'.join(x[1:].removeprefix(' ') for x in L[i:j]), link) + '</blockquote>'); i = j; continue
        if l.startswith('|'):
            j = i
            while j < len(L) and L[j].startswith('|'): j += 1
            rows = [[c.strip() for c in x.strip().strip('|').split('|')] for x in L[i:j]]
            h = ''.join(f'<th scope="col">{inline(c, link)}</th>' for c in rows[0])
            b = ''.join('<tr>' + ''.join(f'<td>{inline(c, link)}</td>' for c in r) + '</tr>' for r in rows[2:])
            out.append(f'<div class="tw" tabindex="0"><table><thead><tr>{h}</tr></thead><tbody>{b}</tbody></table></div>'); i = j; continue
        if m := ITEM.match(l):
            tag = 'ul' if m[1] == '-' else 'ol'; items = []; first = m[1].rstrip('.')
            while i < len(L):
                m = ITEM.match(L[i])
                if not m or (m[1] == '-') != (tag == 'ul'): break
                pad = m.start(2); body = [m[2]]; i += 1
                while i < len(L) and (L[i][:1] == ' ' or (not L[i].strip() and i + 1 < len(L) and L[i+1][:1] == ' ')):
                    body.append(L[i][min(pad, len(L[i]) - len(L[i].lstrip())):]); i += 1
                h = render('\n'.join(body), link)
                items.append('<li>' + (h[3:-4] if h.startswith('<p>') and h.count('<p>') == 1 and h.endswith('</p>') else h) + '</li>')
                k = i
                while k < len(L) and not L[k].strip(): k += 1
                if k < len(L) and ITEM.match(L[k]) and (ITEM.match(L[k])[1] == '-') == (tag == 'ul'): i = k
            out.append(f'<{tag}' + (f' start="{first}"' if first not in ('-', '1') else '') + '>' + ''.join(items) + f'</{tag}>'); continue
        j = i + 1
        while j < len(L) and L[j].strip() and not re.match(r'```|#{2,3} |>|\||(\d+\.|-) ', L[j]): j += 1
        out.append('<p>' + inline(' '.join(x.strip() for x in L[i:j]), link) + '</p>'); i = j
    return '\n'.join(out)
