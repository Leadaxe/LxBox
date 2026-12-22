// Поиск и фильтр на странице кейсов. Данные — сама разметка страницы: разделы .group (тема = их h2)
// и карточки в них. Без скрипта страница остаётся обычным списком.
(function () {
  var box = document.getElementById('find'); if (!box) return;
  var groups = [].slice.call(document.querySelectorAll('section.group')).map(function (s) {
    return { el: s, name: s.querySelector('h2').textContent, cards: [].slice.call(s.querySelectorAll('.cards > li')).map(function (li) {
      return { el: li, text: li.textContent.toLowerCase().replace(/ё/g, 'е') };
    }) };
  });
  var d = box.dataset, state = { q: '', t: -1 };
  try { var h = new URLSearchParams(location.hash.slice(1)); state.q = h.get('q') || ''; var t = parseInt(h.get('t'), 10); if (t >= 0 && t < groups.length) state.t = t; } catch (e) {}

  var input = document.createElement('input');
  input.type = 'search'; input.placeholder = d.search; input.setAttribute('aria-label', d.search); input.value = state.q; input.autocomplete = 'off';
  var chips = document.createElement('div'); chips.className = 'chips'; chips.setAttribute('role', 'group'); chips.setAttribute('aria-label', d.topics);
  var btns = [{ n: d.all, i: -1 }].concat(groups.map(function (g, i) { return { n: g.name, i: i }; })).map(function (c) {
    var b = document.createElement('button'); b.type = 'button'; b.textContent = c.n;
    b.addEventListener('click', function () { state.t = c.i; apply(); });
    chips.appendChild(b); return { el: b, i: c.i };
  });
  var count = document.createElement('p'); count.className = 's'; count.setAttribute('aria-live', 'polite');
  box.appendChild(input); box.appendChild(chips); box.appendChild(count); box.hidden = false;

  function apply() {
    var words = state.q.toLowerCase().replace(/ё/g, 'е').split(/\s+/).filter(Boolean), shown = 0, total = 0;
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
    history.replaceState(null, '', p.length ? '#' + p.join('&') : location.pathname + location.search);
  }
  input.addEventListener('input', function () { state.q = input.value; apply(); });
  apply();
})();
