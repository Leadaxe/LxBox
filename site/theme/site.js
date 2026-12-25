// Живое поведение сайта. Данные — сама разметка страниц; тексты — content/ui.json (сборщик кладёт их в UI).
// Без скрипта каждая страница остаётся обычной страницей.
(function () {
  var doc = document, root = doc.documentElement;
  var ROOT = new URL('../', doc.currentScript.src).href;
  var LS = {
    get: function (k) { try { return localStorage.getItem(k); } catch (e) { return null; } },
    set: function (k, v) { try { localStorage.setItem(k, v); } catch (e) {} }
  };
  var LANG_KEY = 'statsmap-lang', THEME_KEY = 'lx-theme';
  function lang() { var l = (root.lang || 'en').slice(0, 2); return UI[l] ? l : 'en'; }
  function tx() { return UI[lang()]; }
  function el(tag, attrs, text) {
    var n = doc.createElement(tag);
    for (var k in attrs || {}) n.setAttribute(k, attrs[k]);
    if (text != null) n.textContent = text;
    return n;
  }
  function norm(s) { return s.toLowerCase().replace(/ё/g, 'е'); }
  function all(sel, from) { return [].slice.call((from || doc).querySelectorAll(sel)); }
  function hopText(label) {
    var hops = tx().hops || [];
    for (var i = 0; i < hops.length; i++) if (new RegExp(hops[i].re, 'i').test(label)) return hops[i].x;
    return '';
  }

  // ---------- шапка: поиск по сайту и тема ----------
  var idx = null, idxFor = null;
  function loadIndex(cb) {
    var u = ROOT + (lang() === 'ru' ? 'ru/' : '') + 'cases/';
    if (idx && idxFor === u) return cb(u);
    fetch(u).then(function (r) { return r.text(); }).then(function (h) {
      var d = new DOMParser().parseFromString(h, 'text/html');
      idx = all('.cards > li', d).map(function (li) {
        var a = li.querySelector('a');
        return { t: a.textContent, n: norm(a.textContent), u: new URL(a.getAttribute('href'), u).href, x: norm(li.textContent) };
      });
      idxFor = u; cb(u);
    }).catch(function () {});
  }
  function head() {
    var w = doc.querySelector('.site-head .w'); if (!w || w.querySelector('.tools')) return;
    var t = tx(), tools = el('div', { 'class': 'tools' });
    var box = el('div', { 'class': 'hs' });
    var inp = el('input', { type: 'search', placeholder: t.search, 'aria-label': t.search, autocomplete: 'off', role: 'combobox', 'aria-expanded': 'false', 'aria-controls': 'hs-list', 'aria-autocomplete': 'list' });
    var list = el('ul', { 'class': 'hs-list', id: 'hs-list', role: 'listbox', hidden: '' });
    box.appendChild(inp); box.appendChild(list); tools.appendChild(box);
    var cur = -1;
    function close() { list.hidden = true; cur = -1; inp.setAttribute('aria-expanded', 'false'); }
    function mark() { all('a', list).forEach(function (a, i) { a.classList.toggle('on', i === cur); a.setAttribute('aria-selected', String(i === cur)); }); }
    function show(u) {
      var words = norm(inp.value).split(/\s+/).filter(Boolean); list.textContent = ''; cur = -1;
      if (!words.length) return close();
      var hit = idx.filter(function (c) { return words.every(function (w) { return c.x.indexOf(w) >= 0; }); });
      hit.sort(function (a, b) {
        var f = function (c) { return words.every(function (w) { return c.n.indexOf(w) >= 0; }) ? 0 : 1; };
        return f(a) - f(b);
      });
      hit.slice(0, 7).forEach(function (c) { var li = el('li'); li.appendChild(el('a', { href: c.u, role: 'option' }, c.t)); list.appendChild(li); });
      var last = el('li', { 'class': 'm' });
      if (hit.length) last.appendChild(el('a', { href: u + '#q=' + encodeURIComponent(inp.value.trim()), role: 'option' }, t.searchAll.replace('%1', hit.length)));
      else last.textContent = t.searchNone;
      list.appendChild(last); list.hidden = false; inp.setAttribute('aria-expanded', 'true');
    }
    inp.addEventListener('focus', function () { loadIndex(function () {}); });
    inp.addEventListener('input', function () { loadIndex(show); });
    inp.addEventListener('keydown', function (e) {
      var links = all('a', list);
      if (e.key === 'Escape') { close(); inp.blur(); }
      else if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
        if (!links.length) return; e.preventDefault();
        cur = (cur + (e.key === 'ArrowDown' ? 1 : -1) + links.length) % links.length; mark();
      } else if (e.key === 'Enter' && links.length) { location.href = links[cur < 0 ? links.length - 1 : cur].href; close(); }
    });
    doc.addEventListener('click', function (e) { if (!box.contains(e.target)) close(); });
    var th = el('button', { type: 'button', 'class': 'th', 'aria-label': t.theme, title: t.theme }, '◐');
    function isDark() { return (root.dataset.theme || (matchMedia('(prefers-color-scheme:dark)').matches ? 'dark' : 'light')) === 'dark'; }
    th.setAttribute('aria-pressed', String(isDark()));
    th.addEventListener('click', function () {
      root.dataset.theme = isDark() ? 'light' : 'dark'; LS.set(THEME_KEY, root.dataset.theme);
      th.setAttribute('aria-pressed', String(isDark()));
    });
    tools.appendChild(th);
    w.insertBefore(tools, w.querySelector('nav'));
  }

  // ---------- язык без перезагрузки ----------
  function swapTo(url, push) {
    return fetch(url).then(function (r) { if (!r.ok) throw 0; return r.text(); }).then(function (h) {
      var d = new DOMParser().parseFromString(h, 'text/html');
      if (!d.querySelector('.site-head')) throw 0;
      history[push ? 'pushState' : 'replaceState']({ lx: 1 }, '', url);
      root.lang = d.documentElement.lang; doc.title = d.title;
      ['meta[name=description]', 'link[rel=canonical]', 'link[rel=icon]', 'link[rel=apple-touch-icon]'].forEach(function (s) {
        var a = doc.querySelector(s), b = d.querySelector(s); if (!a || !b) return;
        ['content', 'href'].forEach(function (k) { if (b.hasAttribute(k)) a.setAttribute(k, b.getAttribute(k)); });
      });
      var s1 = doc.querySelector('head style'), s2 = d.querySelector('head style');
      if (s1 && s2 && s1.textContent !== s2.textContent) s1.textContent = s2.textContent;
      doc.body.innerHTML = d.body.innerHTML; idx = null; init();
    }).catch(function () { location.href = url; });
  }
  doc.addEventListener('click', function (e) {
    var a = e.target.closest && e.target.closest('.site-head nav a[hreflang]');
    if (!a || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey || e.button) return;
    e.preventDefault(); LS.set(LANG_KEY, a.getAttribute('hreflang').slice(0, 2));
    if (!a.hasAttribute('aria-current')) swapTo(a.href, true);
  });
  window.addEventListener('popstate', function () { location.reload(); });
  function rememberedLang() {
    var want = LS.get(LANG_KEY); if (!want || want === (root.lang || 'en').slice(0, 2)) return;
    if (doc.referrer.indexOf(ROOT) === 0) return;           // человек ходит по сайту сам — язык не трогаем
    var a = doc.querySelector('.site-head nav a[hreflang^="' + want + '"]');
    if (a) swapTo(a.href + location.hash, false);
  }

  // ---------- страница кейсов: поиск и темы ----------
  function gallery() { all('.shots').forEach(gal); }
  function gal(box) {
    var figs = all('figure', box), nav = el('div', { 'class': 'shn' }), lock = 0, cur = 0, zoom = null;
    var btns = figs.map(function (f, i) {
      var b = el('button', { type: 'button' }, f.getAttribute('data-t'));
      b.addEventListener('click', function () { go(i); });
      nav.appendChild(b); return b;
    });
    function mark(i) {
      cur = i;
      btns.forEach(function (b, n) { b.classList.toggle('on', n === i); });
      figs.forEach(function (f, n) { f.classList.toggle('on', n === i); });
    }
    function go(i) {
      var f = figs[i]; mark(i); lock = Date.now();
      box.scrollTo({ left: f.offsetLeft - figs[0].offsetLeft - (box.clientWidth - f.offsetWidth) / 2 });
      if (zoom) zoom(i);
    }
    box.parentNode.insertBefore(nav, box); mark(0);
    box.addEventListener('scroll', function () {
      if (Date.now() - lock < 700) return;
      var l = box.scrollLeft + figs[0].offsetLeft, r = l + box.clientWidth, f = figs[cur];
      if (f.offsetLeft >= l - 40 && f.offsetLeft + f.offsetWidth <= r + 40) return;
      var mid = (l + r) / 2, best = 0;
      figs.forEach(function (g, i) { if (Math.abs(g.offsetLeft + g.offsetWidth / 2 - mid) < Math.abs(figs[best].offsetLeft + figs[best].offsetWidth / 2 - mid)) best = i; });
      mark(best);
    });
    figs.forEach(function (f, i) {
      f.querySelector('img').addEventListener('click', function () { mark(i); open(i); });
    });
    function open(i) {
      var z = el('div', { 'class': 'zoom' }), im = el('img'), cap = el('p');
      var prev = el('button', { type: 'button', 'class': 'zp', 'aria-label': 'Previous' }, '\u2039');
      var next = el('button', { type: 'button', 'class': 'zn', 'aria-label': 'Next' }, '\u203a');
      z.appendChild(prev); z.appendChild(im); z.appendChild(next); z.appendChild(cap); doc.body.appendChild(z);
      zoom = function (n) {
        var src = figs[n].querySelector('img');
        im.src = src.src; im.alt = src.alt;
        cap.textContent = figs[n].getAttribute('data-t') + ' \u00b7 ' + (n + 1) + ' / ' + figs.length;
      };
      zoom(i);
      function step(d) { go((cur + d + figs.length) % figs.length); }
      function close() { z.remove(); zoom = null; doc.removeEventListener('keydown', key); }
      function key(ev) {
        if (ev.key === 'Escape') close();
        else if (ev.key === 'ArrowLeft') step(-1);
        else if (ev.key === 'ArrowRight') step(1);
      }
      prev.addEventListener('click', function (ev) { ev.stopPropagation(); step(-1); });
      next.addEventListener('click', function (ev) { ev.stopPropagation(); step(1); });
      im.addEventListener('click', function (ev) { ev.stopPropagation(); step(1); });
      z.addEventListener('click', close); doc.addEventListener('keydown', key);
    }
  }
  function cases() {
    var box = doc.getElementById('find'); if (!box || box.firstChild) return;
    var groups = all('section.group').map(function (s) {
      return { el: s, name: s.querySelector('h2').textContent, cards: all('.cards > li', s).map(function (li) { return { el: li, text: norm(li.textContent) }; }) };
    });
    var d = box.dataset, state = { q: '', t: -1 };
    try { var h = new URLSearchParams(location.hash.slice(1)); state.q = h.get('q') || ''; var t = parseInt(h.get('t'), 10); if (t >= 0 && t < groups.length) state.t = t; } catch (e) {}
    var input = el('input', { type: 'search', placeholder: d.search, 'aria-label': d.search, autocomplete: 'off' }); input.value = state.q;
    var chips = el('div', { 'class': 'chips', role: 'group', 'aria-label': d.topics });
    var btns = [{ n: d.all, i: -1 }].concat(groups.map(function (g, i) { return { n: g.name, i: i }; })).map(function (c) {
      var b = el('button', { type: 'button' }, c.n);
      b.addEventListener('click', function () { state.t = c.i; apply(); });
      chips.appendChild(b); return { el: b, i: c.i };
    });
    var count = el('p', { 'class': 's', 'aria-live': 'polite' });
    box.appendChild(input); box.appendChild(chips); box.appendChild(count); box.hidden = false;
    function apply() {
      var words = norm(state.q).split(/\s+/).filter(Boolean), shown = 0, total = 0;
      groups.forEach(function (g, i) {
        var n = 0;
        g.cards.forEach(function (c) {
          total++;
          var ok = (state.t < 0 || state.t === i) && words.every(function (w) { return c.text.indexOf(w) >= 0; });
          c.el.hidden = !ok; if (ok) n++;
        });
        g.el.hidden = !n; shown += n;
      });
      btns.forEach(function (b) { b.el.setAttribute('aria-pressed', b.i === state.t ? 'true' : 'false'); });
      count.textContent = shown ? (shown === total ? '' : d.shown.replace('%1', shown).replace('%2', total)) : d.none;
      var p = []; if (state.q) p.push('q=' + encodeURIComponent(state.q)); if (state.t >= 0) p.push('t=' + state.t);
      history.replaceState(history.state, '', p.length ? '#' + p.join('&') : location.pathname + location.search);
    }
    input.addEventListener('input', function () { state.q = input.value; apply(); });
    apply();
  }

  // ---------- статья: шаги с галочками, копирование, звенья маршрута ----------
  var toastTimer;
  function toast(at, text) {
    var t = doc.getElementById('toast') || doc.body.appendChild(el('div', { id: 'toast', role: 'status' }));
    var r = at.getBoundingClientRect(); t.textContent = text; t.hidden = false;
    t.style.left = Math.max(8, Math.min(window.innerWidth - 160, r.left)) + 'px'; t.style.top = Math.max(8, r.top - 34) + 'px';
    clearTimeout(toastTimer); toastTimer = setTimeout(function () { t.hidden = true; }, 1200);
  }
  function article() {
    var art = doc.querySelector('article.art'); if (!art || art.dataset.live) return; art.dataset.live = '1';
    var t = tx();
    // копирование
    all('code', art).forEach(function (c) {
      if (c.closest('a')) return;
      var target = c.parentNode.tagName === 'PRE' ? c.parentNode : c;
      target.classList.add('cp'); target.title = t.copy;
      target.addEventListener('click', function () {
        if (String(window.getSelection())) return;
        if (!navigator.clipboard) return;
        navigator.clipboard.writeText(c.textContent).then(function () { toast(target, t.copied); }, function () {});
      });
    });
    // звенья маршрута
    all(':scope > .route', art).forEach(function (p) {
      var out = el('p', { 'class': 'hop' }, t.hop), any = false, line = [];
      [].slice.call(p.childNodes).forEach(function (n) {
        if (n.nodeName === 'BR') { line = []; return; }
        if (n.nodeName !== 'SPAN') return;
        var mine = line; mine.push(n);
        var x = hopText(n.textContent.replace(/^[→+]\s*/, '')); if (!x) return;
        any = true; n.classList.add('h'); n.tabIndex = 0; n.setAttribute('role', 'button');
        var go = function () {
          all('span', p).forEach(function (s) { s.classList.remove('on', 'way'); });
          mine.slice(0, mine.indexOf(n)).forEach(function (s) { s.classList.add('way'); });
          n.classList.add('on'); out.textContent = x; out.classList.add('set');
        };
        n.addEventListener('click', go);
        n.addEventListener('keydown', function (e) { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); go(); } });
      });
      if (any && t.hop) p.parentNode.insertBefore(out, p.nextSibling);
    });
    // шаги
    var items = all(':scope > ol > li', art); if (items.length < 2) return;
    var key = 'lx-steps:' + location.pathname.replace(/\/ru\//, '/'), done = {};
    (LS.get(key) || '').split(',').forEach(function (i) { if (i !== '') done[i] = 1; });
    var prog = el('div', { 'class': 'prog' }), label = el('span', { 'aria-live': 'polite' }), bar = el('i'), reset = el('button', { type: 'button' }, t.reset);
    var track = el('b'); track.appendChild(bar); prog.appendChild(label); prog.appendChild(reset); prog.appendChild(track);
    var first = items[0].parentNode; first.parentNode.insertBefore(prog, first);
    function paint() {
      var n = 0;
      items.forEach(function (li, i) { var on = !!done[i]; li.classList.toggle('done', on); li.querySelector('.ck input').checked = on; if (on) n++; });
      label.textContent = t.steps.replace('%1', n).replace('%2', items.length);
      bar.style.width = Math.round(100 * n / items.length) + '%'; reset.hidden = !n;
      LS.set(key, Object.keys(done).join(','));
    }
    items.forEach(function (li, i) {
      var body = el('div', { 'class': 'sb' }); while (li.firstChild) body.appendChild(li.firstChild);
      var ck = el('label', { 'class': 'ck', title: t.done }), box = el('input', { type: 'checkbox', 'aria-label': t.done });
      ck.appendChild(box); li.appendChild(ck); li.appendChild(body);
      box.addEventListener('change', function () { if (box.checked) done[i] = 1; else delete done[i]; paint(); });
    });
    reset.addEventListener('click', function () { done = {}; paint(); });
    paint();
  }

  // ---------- главная: схема со сценариями ----------
  function diagram() {
    var fig = doc.querySelector('figure.dg'); if (!fig || fig.dataset.live) return; fig.dataset.live = '1';
    var t = tx(), sc = t.scen || [], svg = fig.querySelector('svg'), cap = fig.querySelector('figcaption');
    var lanes = all('g.ln', svg); if (!lanes.length || !sc.length) return;
    var tabs = el('div', { 'class': 'chips', role: 'group' }), note = el('p', { 'class': 'hop' }, t.lane), cur = 0;
    function pick(i) {
      lanes.forEach(function (g, k) { g.classList.toggle('on', k === i); g.classList.toggle('off', i >= 0 && k !== i); });
      var x = i >= 0 ? hopText(sc[cur].exits[i]) : '';
      note.textContent = x ? sc[cur].apps[i] + ' → ' + sc[cur].exits[i] + '. ' + x : t.lane; note.classList.toggle('set', !!x);
    }
    function scene(n) {
      cur = n;
      lanes.forEach(function (g, i) { var tt = g.querySelectorAll('text'); tt[0].textContent = sc[n].apps[i]; tt[1].textContent = sc[n].exits[i]; });
      cap.textContent = sc[n].cap; pick(-1);
      all('button', tabs).forEach(function (b, i) { b.setAttribute('aria-pressed', i === n ? 'true' : 'false'); });
    }
    sc.forEach(function (s, i) { var b = el('button', { type: 'button' }, s.n); b.addEventListener('click', function () { scene(i); }); tabs.appendChild(b); });
    lanes.forEach(function (g, i) {
      g.tabIndex = 0; g.setAttribute('role', 'button');
      g.addEventListener('click', function () { pick(g.classList.contains('on') ? -1 : i); });
      g.addEventListener('keydown', function (e) { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); pick(i); } });
    });
    fig.insertBefore(tabs, svg); fig.appendChild(note); scene(0);
  }

  // ---------- главная: подбор за три вопроса ----------
  function picker() {
    var s = doc.getElementById('pick'); if (!s || !s.hidden) return;
    var map = JSON.parse(s.dataset.map), st = {}, pool = s.querySelector('.cards'), res = s.querySelector('.res'), wait = s.querySelector('.wait');
    var cards = {}; all('li', pool).forEach(function (li) { cards[li.dataset.s] = li; });
    function show() {
      var ready = st.have && st.need && st.where; wait.hidden = !!ready; res.hidden = !ready; if (!ready) return;
      var m = map[st.where] || {}, n = m[st.need] || m['*'] || {}, list = n[st.have] || n['*'] || [];
      all('li', pool).forEach(function (li) { li.hidden = true; });
      list.forEach(function (k) { if (cards[k]) { cards[k].hidden = false; pool.appendChild(cards[k]); } });
      s.querySelector('.get-phone').hidden = st.where === 'pc'; s.querySelector('.get-pc').hidden = st.where !== 'pc';
    }
    all('fieldset', s).forEach(function (fs) {
      all('button', fs).forEach(function (b) {
        b.addEventListener('click', function () {
          st[fs.dataset.q] = b.value;
          all('button', fs).forEach(function (o) { o.setAttribute('aria-pressed', o === b ? 'true' : 'false'); });
          show();
        });
      });
    });
    s.hidden = false; show();
  }

  // ---------- сравнение: отметил нужное — колонки пересортировались ----------
  function compare() {
    var tb = doc.querySelector('table.cmp'); if (!tb || tb.dataset.live) return; tb.dataset.live = '1';
    var rows = all('tbody tr', tb), heads = all('thead th', tb), n = heads.length - 1, score = el('tr', { 'class': 'sc' });
    var out = doc.getElementById('cmp-out');
    function order() {
      var want = rows.filter(function (r) { return r.querySelector('input').checked; }), pts = [];
      for (var c = 0; c < n; c++) pts.push({ c: c, p: want.filter(function (r) { return r.querySelector('[data-c="' + c + '"]').dataset.v === 'yes'; }).length });
      var by = pts.slice().sort(function (a, b) { return b.p - a.p || a.c - b.c; });
      rows.forEach(function (r) { r.classList.toggle('want', want.indexOf(r) >= 0); });
      [tb.querySelector('thead tr')].concat(rows).forEach(function (r) {
        var cells = [].slice.call(r.children, 1), byCol = {}; cells.forEach(function (c) { byCol[c.dataset.c] = c; });
        by.forEach(function (x) { r.appendChild(byCol[x.c]); });
      });
      if (out) out.textContent = want.length ? out.dataset.t.replace('%1', want.length) + ' ' + by.map(function (x) { return heads[x.c + 1].textContent + ' — ' + x.p; }).join(', ') + '.' : out.dataset.empty;
    }
    rows.forEach(function (r) {
      var th = r.children[0], lab = el('label'), box = el('input', { type: 'checkbox' });
      lab.appendChild(box); while (th.firstChild) lab.appendChild(th.firstChild); th.appendChild(lab);
      box.addEventListener('change', order);
    });
    order();
  }

  // ---------- главная: число звёзд и последняя версия с GitHub ----------
  function live() {
    var p = doc.getElementById('live'); if (!p) return;
    function paint(d) {
      var date = new Date(d.d).toLocaleDateString(root.lang || 'en', { day: 'numeric', month: 'long', year: 'numeric' });
      p.textContent = ''; var a = el('a', { href: p.dataset.href }, tx().live.replace('%s', d.s).replace('%v', d.v).replace('%d', date));
      p.appendChild(a); p.hidden = false;
    }
    var c; try { c = JSON.parse(LS.get('lx-gh')); } catch (e) {}
    if (c && Date.now() - c.at < 36e5) return paint(c);
    var api = 'https://api.github.com/repos/' + p.dataset.repo;
    Promise.all([fetch(api), fetch(api + '/releases/latest')].map(function (f) { return f.then(function (r) { if (!r.ok) throw 0; return r.json(); }); }))
      .then(function (r) { var d = { s: r[0].stargazers_count, v: r[1].tag_name, d: r[1].published_at, at: Date.now() }; LS.set('lx-gh', JSON.stringify(d)); paint(d); })
      .catch(function () { if (c) paint(c); });
  }

  /* Области с прокруткой вбок: имя для экранных читалок, фокус с клавиатуры, тень у края, пока есть что листать. */
  function regions() {
    var t = tx(), tabs = all('.cmpw, .tw'), box = tabs.concat(all('.shots'));
    box.forEach(function (b) {
      b.setAttribute('role', 'region'); b.setAttribute('tabindex', '0');
      b.setAttribute('aria-label', b.classList.contains('shots') ? t.shotsRegion : t.tableRegion);
    });
    function sync() {
      tabs.forEach(function (b) {
        b.classList.toggle('can-scroll', b.scrollWidth > b.clientWidth + 4);
        b.classList.toggle('at-end', b.scrollLeft + b.clientWidth >= b.scrollWidth - 4);
      });
    }
    tabs.forEach(function (b) { b.addEventListener('scroll', sync, { passive: true }); });
    addEventListener('resize', sync); sync();
  }

  function init() { head(); cases(); article(); diagram(); picker(); compare(); gallery(); live(); regions(); }
  init(); rememberedLang();
})();
