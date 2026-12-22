// The path of one report. No libraries; all content is in data/*.js.
// State lives in the address: #st=<station>&l=<layer>&t=<time stop>&b=<branch>&lang=<en|ru>&theme=<light|dark>
(function () {
  "use strict";
  var SM = window.SM, U = SM.ui, S = SM.stations, B = {};
  SM.branches.forEach(function (b) { B[b.id] = b; });
  var LAYERS = ["sent", "safe", "server"];
  var state = { st: 0, l: "sent", t: 0, b: null, lang: "en", theme: null };
  var prevRows = {};

  function $(id) { return document.getElementById(id); }
  function el(tag, cls, text) {
    var e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text != null) e.textContent = text;
    return e;
  }
  function add(p) { for (var i = 1; i < arguments.length; i++) if (arguments[i]) p.appendChild(arguments[i]); return p; }
  function num(key) {
    var n = SM.num[key];
    if (!n) return "{{" + key + "}}";
    return typeof n.v === "string" ? n.v : n.v[state.lang];
  }
  function tx(o) {
    if (o == null) return "";
    var s = typeof o === "string" ? o : o[state.lang];
    return s.replace(/\{\{(\w+)\}\}/g, function (_, k) { return num(k); });
  }
  function button(cls, text, fn) {
    var b = el("button", cls, text);
    b.type = "button";
    b.addEventListener("click", fn);
    return b;
  }

  // ---------- address ----------
  function readHash() {
    var h = {};
    location.hash.slice(1).split("&").forEach(function (p) {
      var kv = p.split("=");
      if (kv[0]) h[kv[0]] = decodeURIComponent(kv[1] || "");
    });
    var lang = h.lang || (/[?&]lang=(\w+)/.exec(location.search) || [])[1];
    if (!lang) { try { lang = localStorage.getItem("statsmap-lang"); } catch (e) {} }
    if (!lang) lang = /^ru\b/i.test(navigator.language || "") ? "ru" : "en";
    state.lang = lang === "ru" ? "ru" : "en";
    var i = S.findIndex(function (s) { return s.id === h.st; });
    state.st = i < 0 ? 0 : i;
    state.l = LAYERS.indexOf(h.l) < 0 ? "sent" : h.l;
    var times = S[state.st].time;
    state.t = times ? Math.max(0, Math.min(times.length - 1, +h.t || 0)) : 0;
    state.b = B[h.b] ? h.b : null;
    state.theme = h.theme === "dark" || h.theme === "light" ? h.theme : state.theme;
  }
  function writeHash() {
    var p = ["st=" + S[state.st].id];
    if (state.l !== "sent") p.push("l=" + state.l);
    if (S[state.st].time && state.t) p.push("t=" + state.t);
    if (state.b) p.push("b=" + state.b);
    p.push("lang=" + state.lang);
    if (state.theme) p.push("theme=" + state.theme);
    history.replaceState(null, "", location.pathname + location.search + "#" + p.join("&"));
  }

  // ---------- static parts ----------
  function renderStatic() {
    document.documentElement.lang = state.lang;
    if (state.theme) document.documentElement.dataset.theme = state.theme;
    else delete document.documentElement.dataset.theme;
    document.title = tx(U.title);
    document.querySelector('meta[name="description"]').content = tx(U.desc);
    $("t-eyebrow").textContent = tx(U.eyebrow);
    $("t-h1").textContent = tx(U.h1);
    $("t-lede").textContent = tx(U.lede);
    $("lang").textContent = tx(U.langBtn);
    $("lang").title = tx(U.langTitle);
    // шапка и подвал сайта: тексты и адреса под выбранный язык
    document.querySelectorAll("[data-en]").forEach(function (el) {
      el.textContent = el.dataset[state.lang] || el.dataset.en;
      var hr = el.getAttribute("data-href-" + state.lang); if (hr) el.href = hr;
    });
    $("home").href = state.lang === "ru" ? "../ru/" : "../";
    $("theme").title = tx(U.theme);
    $("theme").setAttribute("aria-label", tx(U.theme));
    $("prev").title = tx(U.prev); $("prev").setAttribute("aria-label", tx(U.prev));
    $("next").title = tx(U.next); $("next").setAttribute("aria-label", tx(U.next));
    $("foot").textContent = tx(U.foot);
    // the text version holds both languages; show the current one
    document.querySelectorAll("#text [data-lang]").forEach(function (d) { d.hidden = d.dataset.lang !== state.lang; });
    var rail = $("rail");
    rail.textContent = "";
    var ol = el("ol");
    S.forEach(function (s, i) {
      var b = button("station", null, function () { go(i); });
      add(b, el("span", "sn", String(i + 1)), el("span", "sl", tx(s.short)));
      b.dataset.i = i;
      add(ol, add(el("li"), b));
    });
    add(rail, ol, el("div", "hint", tx(U.keys)));
    var lg = $("legend");
    lg.textContent = "";
    [["raw", U.legendRaw], ["no", U.legendNo], ["chg", U.legendChg], ["hash", U.legendHash], ["fade", U.legendFade], ["gone", U.legendGone]].forEach(function (x) {
      add(lg, add(el("span", "lg"), el("i", "dot " + x[0]), el("span", null, tx(x[1]))));
    });
  }

  // ---------- the card ----------
  function rowKey(r) { return typeof r.k === "string" ? r.k : r.k.en; }
  function renderCard(s) {
    var rows = s.time ? s.time[state.t].card : s.card;
    var card = $("card");
    card.textContent = "";
    add(card, add(el("div", "card-h"), el("span", "card-tag", tx(U.card)), el("span", "card-t", tx(s.cardTitle))));
    var list = el("div", "rows");
    var seen = {};
    rows.forEach(function (r) {
      var key = rowKey(r), val = tx(r.v);
      seen[key] = val;
      var row = el("div", "row st-" + r.st);
      if (prevRows[key] === undefined) row.classList.add("enter");
      else if (prevRows[key] !== val) row.classList.add("changed");
      var k = el("div", "k", tx(r.k));
      var v = el("div", "v");
      if (r.was != null && (r.st === "chg" || r.st === "hash")) {
        add(v, el("s", "was", tx(r.was)), el("span", "arrow", " → "));
      }
      add(v, el("span", "val", val));
      add(row, k, v);
      if (r.n) add(row, el("div", "n", tx(r.n)));
      add(list, row);
    });
    add(card, list);
    prevRows = seen;
  }

  // ---------- time slider ----------
  function renderTime(s) {
    var box = $("time");
    box.textContent = "";
    if (!s.time) { box.hidden = true; return; }
    box.hidden = false;
    add(box, el("div", "time-h", tx(U.time)));
    var r = el("input");
    r.type = "range"; r.min = 0; r.max = s.time.length - 1; r.step = 1; r.value = state.t;
    r.setAttribute("aria-label", tx(U.time));
    r.addEventListener("input", function () { state.t = +r.value; renderCard(s); renderTimeNote(s); writeHash(); });
    var marks = el("div", "marks");
    s.time.forEach(function (x, i) {
      add(marks, button(i === state.t ? "on" : null, tx(x.t), function () { state.t = i; render(); }));
    });
    add(box, r, marks, el("p", "time-note"));
    renderTimeNote(s);
  }
  function renderTimeNote(s) {
    var n = document.querySelector("#time .time-note");
    if (n) n.textContent = tx(s.time[state.t].note);
    document.querySelectorAll("#time .marks button").forEach(function (b, i) { b.classList.toggle("on", i === state.t); });
  }

  // ---------- layers ----------
  function list(items, cls) {
    var ul = el("ul", cls);
    items.forEach(function (i) { add(ul, el("li", null, tx(i))); });
    return ul;
  }
  function srcList(keys) {
    var ul = el("ul", "src");
    (keys || []).forEach(function (k) {
      var s = SM.src[k], li = el("li");
      if (s.f) {
        var a = el("a", null, s.f.replace(/^.*\//, ""));
        a.href = SM.repo + s.f + (s.a || "");
        a.target = "_blank"; a.rel = "noopener";
        a.title = s.f;
        add(li, a);
      } else add(li, el("span", "srv", tx(s.srv)));
      add(ul, li);
    });
    return ul;
  }
  function renderTabs() {
    var tabs = $("tabs");
    tabs.textContent = "";
    [["sent", U.lSent, U.lSentHint], ["safe", U.lSafe, U.lSafeHint], ["server", U.lServer, U.lServerHint]].forEach(function (x) {
      var b = button("tab tab-" + x[0], null, function () { state.l = x[0]; state.b = null; render(); });
      add(b, el("span", "tt", tx(x[1])), el("span", "th", tx(x[2])));
      b.setAttribute("role", "tab");
      b.setAttribute("aria-selected", state.l === x[0] && !state.b);
      add(tabs, b);
    });
  }
  function renderLayer(s) {
    var box = $("layer");
    box.textContent = "";
    box.className = "layer layer-" + state.l;
    if (state.b) return renderBranch(box, B[state.b]);
    if (state.l === "sent") {
      add(box, el("h3", null, tx(U.sentH)), list(s.sent.items, "yes"), el("h3", null, tx(U.absentH)), list(s.sent.absent, "no"));
    } else if (state.l === "safe") {
      var tb = el("div", "safe");
      add(tb, add(el("div", "safe-h"), el("span", null, tx(U.safeM)), el("span", null, tx(U.safeA))));
      s.safe.forEach(function (x) { add(tb, add(el("div", "safe-r"), el("div", "m", tx(x.m)), el("div", "a", tx(x.a)))); });
      add(box, tb);
    } else {
      add(box, el("h3", null, tx(U.serverH)));
      if (!s.server.length) add(box, el("p", "muted", tx(U.serverNone)));
      else {
        var dl = el("dl", "cost");
        s.server.forEach(function (x) { add(dl, el("dt", null, tx(x.k)), el("dd", null, tx(x.v))); });
        add(box, dl);
      }
    }
    add(box, srcList(s.src));
  }
  function renderBranch(box, b) {
    add(box, button("back", tx(U.backToPath), function () { state.b = null; render(); }),
      el("div", "b-tag", tx(U.branch)), el("h3", "b-title", tx(b.title)));
    var ol = el("ol", "bsteps");
    b.steps.forEach(function (x) { add(ol, add(el("li"), el("b", null, tx(x.t)), el("p", null, tx(x.d)))); });
    add(box, ol, srcList(b.src));
  }
  function renderBranches(s) {
    var box = $("branches");
    box.textContent = "";
    if (!s.branches.length) return;
    add(box, el("div", "br-h", tx(U.branches)));
    s.branches.forEach(function (id) {
      add(box, button("br" + (state.b === id ? " on" : ""), "⤷ " + tx(B[id].title), function () { state.b = state.b === id ? null : id; render(); }));
    });
  }

  // ---------- who sees what ----------
  function renderWho(s) {
    var box = $("who");
    box.textContent = "";
    add(box, el("h2", null, tx(U.who)));
    var g = el("div", "who-g");
    ["isp", "vpn", "cf", "srv", "dev"].forEach(function (k) {
      var w = s.who[k], col = el("div", "who-c who-" + k);
      var seesNothing = /^(Nothing|Ничего|Пока ничего)/.test(tx(w[0]));
      if (seesNothing) col.classList.add("idle");
      add(col, el("div", "who-n", tx(U.obs[k])),
        add(el("div", "who-s"), el("span", "lbl", tx(U.sees)), el("span", null, tx(w[0]))),
        tx(w[1]) === "—" ? null : add(el("div", "who-x"), el("span", "lbl", tx(U.notSees)), el("span", null, tx(w[1]))));
      add(g, col);
    });
    add(box, g);
    if (s.weak) add(box, add(el("div", "weakbox"), el("h3", "weak-h", tx(U.weakH)), list(s.weak, "weak")));
  }

  // ---------- render ----------
  function render() {
    var s = S[state.st];
    document.querySelectorAll(".station").forEach(function (b, i) {
      b.classList.toggle("on", i === state.st);
      b.classList.toggle("past", i < state.st);
      b.setAttribute("aria-current", i === state.st ? "step" : "false");
    });
    var on = document.querySelector(".station.on"), ol = on && on.closest("ol");
    if (ol && ol.scrollWidth > ol.clientWidth) ol.scrollLeft = on.parentNode.offsetLeft - ol.clientWidth / 2 + on.offsetWidth / 2;
    $("st-n").textContent = (state.st + 1) + " / " + S.length;
    $("st-h").textContent = tx(s.title);
    $("st-lead").textContent = tx(s.lead);
    $("prev").disabled = state.st === 0;
    $("next").disabled = state.st === S.length - 1;
    renderCard(s);
    renderTime(s);
    renderTabs();
    renderLayer(s);
    renderBranches(s);
    renderWho(s);
    writeHash();
  }
  function go(i) {
    if (i < 0 || i >= S.length) return;
    state.st = i; state.t = 0; state.b = null;
    render();
  }

  // ---------- wiring ----------
  $("prev").addEventListener("click", function () { go(state.st - 1); });
  $("next").addEventListener("click", function () { go(state.st + 1); });
  $("lang").addEventListener("click", function () {
    state.lang = state.lang === "en" ? "ru" : "en";
    try { localStorage.setItem("statsmap-lang", state.lang); } catch (e) {}
    prevRows = {};
    renderStatic(); render(); railH();
  });
  $("theme").addEventListener("click", function () {
    var dark = state.theme ? state.theme === "dark" : window.matchMedia("(prefers-color-scheme: dark)").matches;
    state.theme = dark ? "light" : "dark";
    document.documentElement.dataset.theme = state.theme;
    writeHash();
  });
  document.addEventListener("keydown", function (e) {
    if (e.metaKey || e.ctrlKey || e.altKey || /INPUT|TEXTAREA/.test(e.target.tagName)) return;
    if (e.key === "ArrowRight") { go(state.st + 1); e.preventDefault(); }
    else if (e.key === "ArrowLeft") { go(state.st - 1); e.preventDefault(); }
    else if (e.key === "Escape" && state.b) { state.b = null; render(); }
  });
  window.addEventListener("hashchange", function () {
    var lang = state.lang;
    readHash();
    if (lang !== state.lang) { prevRows = {}; renderStatic(); }
    render();
  });

  readHash();
  $("scene").hidden = false;
  $("who").hidden = false;
  renderStatic();
  render();
  function railH() { document.documentElement.style.setProperty("--railh", $("rail").offsetHeight + "px"); }
  railH();
  window.addEventListener("resize", railH);
})();
