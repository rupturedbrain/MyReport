/* Client-side search over search-index.json. No dependencies.
   Ranking: title > tags > description > body, with fuzzy tolerance for typos.
   State is mirrored in the URL: search.html?q=..&section=..&tag=..&from=..&to=..&sort=.. */
(function () {
  'use strict';
  var app = document.getElementById('search-app');
  if (!app) return;

  var SECTIONS = [['', 'All'], ['projects', 'Projects'], ['progress', 'Progress'], ['meetings', 'Meetings']];
  var W = { title: 8, tags: 5, description: 3, body: 1 };
  var docs = [];
  var state = { q: '', section: '', tags: [], from: '', to: '', sort: 'relevance' };
  var els = {};
  var timer = null;

  function esc(s) {
    return String(s).replace(/[&<>"']/g, function (c) {
      return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c];
    });
  }
  function norm(s) { return String(s).toLowerCase(); }
  function el(tag, attrs, html) {
    var e = document.createElement(tag);
    for (var k in (attrs || {})) e.setAttribute(k, attrs[k]);
    if (html != null) e.innerHTML = html;
    return e;
  }

  /* ---------- URL state ---------- */
  function readUrl() {
    var p = new URLSearchParams(location.search);
    state.q = p.get('q') || '';
    state.section = p.get('section') || '';
    state.tags = p.getAll('tag');
    state.from = p.get('from') || '';
    state.to = p.get('to') || '';
    state.sort = p.get('sort') === 'newest' ? 'newest' : 'relevance';
  }
  function writeUrl(push) {
    var p = new URLSearchParams();
    if (state.q) p.set('q', state.q);
    if (state.section) p.set('section', state.section);
    state.tags.forEach(function (t) { p.append('tag', t); });
    if (state.from) p.set('from', state.from);
    if (state.to) p.set('to', state.to);
    if (state.sort !== 'relevance') p.set('sort', state.sort);
    var qs = p.toString();
    var url = location.pathname + (qs ? '?' + qs : '');
    if (url !== location.pathname + location.search) {
      history[push ? 'pushState' : 'replaceState'](null, '', url);
    }
  }

  /* ---------- matching ---------- */
  function lev(a, b, max) {            // bounded Levenshtein distance
    if (Math.abs(a.length - b.length) > max) return max + 1;
    var prev = [], cur = [], i, j;
    for (j = 0; j <= b.length; j++) prev[j] = j;
    for (i = 1; i <= a.length; i++) {
      cur[0] = i;
      var rowMin = i;
      for (j = 1; j <= b.length; j++) {
        cur[j] = Math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] === b[j - 1] ? 0 : 1));
        if (cur[j] < rowMin) rowMin = cur[j];
      }
      if (rowMin > max) return max + 1;
      var t = prev; prev = cur; cur = t;
    }
    return prev[b.length];
  }
  function words(s) { return s.match(/[^\s\p{P}]+/gu) || []; }

  // score one token against one field: exact substring > fuzzy word match
  function fieldScore(field, wordsOf, tok) {
    if (field.indexOf(tok) !== -1) return 1;
    if (tok.length < 4) return 0;
    var max = tok.length >= 8 ? 2 : 1;
    for (var i = 0; i < wordsOf.length; i++) {
      if (lev(tok, wordsOf[i], max) <= max) return 0.5;
    }
    return 0;
  }

  function prepare(d) {
    d._title = norm(d.title); d._tags = norm(d.tags.join(' '));
    d._desc = norm(d.description); d._body = norm(d.body);
    d._w = null;  // fuzzy word lists, built lazily
  }
  function fuzzyWords(d) {
    if (!d._w) d._w = {
      title: words(d._title), tags: d.tags.map(norm), description: words(d._desc),
      body: words(d._body).filter(function (w, i, a) { return a.indexOf(w) === i; })
    };
    return d._w;
  }

  function score(d, toks) {
    if (!toks.length) return 1;
    var total = 0;
    for (var i = 0; i < toks.length; i++) {
      var t = toks[i], best = 0, w = null;
      var fields = [['title', d._title], ['tags', d._tags], ['description', d._desc], ['body', d._body]];
      for (var k = 0; k < fields.length; k++) {
        var f = fields[k][0], text = fields[k][1];
        var s = text.indexOf(t) !== -1 ? 1 : 0;
        if (!s && t.length >= 4) { w = w || fuzzyWords(d); s = fieldScore('', w[f], t); }
        if (s) best = Math.max(best, s * W[f]);
      }
      if (!best) return 0;          // every token must match somewhere
      total += best;
    }
    return total;
  }

  /* ---------- rendering ---------- */
  function highlight(text, toks) {
    var out = esc(text);
    toks.forEach(function (t) {
      if (!t) return;
      var re = new RegExp('(' + esc(t).replace(/[.*+?^${}()|[\]\\]/g, '\\$&') + ')', 'gi');
      // don't touch the inside of already-inserted tags
      out = out.replace(/(<mark>.*?<\/mark>)|([^<]+)/g, function (m, mk, plain) {
        return mk ? mk : plain.replace(re, '<mark>$1</mark>');
      });
    });
    return out;
  }
  function snippet(d, toks) {
    var body = d.body;
    if (!body) return '';
    var low = d._body, pos = -1;
    for (var i = 0; i < toks.length && pos < 0; i++) pos = low.indexOf(toks[i]);
    if (pos < 0) return highlight(body.slice(0, 160), []) + (body.length > 160 ? '…' : '');
    var start = Math.max(0, pos - 60), end = Math.min(body.length, pos + 120);
    return (start ? '…' : '') + highlight(body.slice(start, end), toks) + (end < body.length ? '…' : '');
  }

  function matches(d) {
    if (state.section && d.section !== state.section) return false;
    if (state.from && (!d.date || d.date < state.from)) return false;
    if (state.to && (!d.date || d.date > state.to)) return false;
    for (var i = 0; i < state.tags.length; i++) if (d.tags.indexOf(state.tags[i]) === -1) return false;
    return true;
  }

  function render() {
    var toks = words(norm(state.q));
    var res = [];
    docs.forEach(function (d) {
      if (!matches(d)) return;
      var s = score(d, toks);
      if (s) res.push({ d: d, s: s });
    });
    res.sort(function (a, b) {
      var byDate = (b.d.date || '').localeCompare(a.d.date || '');
      if (state.sort === 'newest' || !toks.length) return byDate || a.d.title.localeCompare(b.d.title);
      return (b.s - a.s) || byDate;
    });

    var list = els.results;
    list.innerHTML = '';
    res.forEach(function (r) {
      var d = r.d;
      var li = el('li', { 'class': 'result' });
      li.innerHTML =
        '<span class="badge">' + esc(d.section) + '</span>' +
        '<a class="post-title" href="' + esc(d.url) + '">' + highlight(d.title, toks) + '</a>' +
        (d.date ? ' <time class="post-date">' + esc(d.date) + '</time>' : '') +
        (d.tags.length ? ' <span class="tags">' + d.tags.map(function (t) {
          return '<span class="tag">' + highlight(t, toks) + '</span>'; }).join(' ') + '</span>' : '') +
        (d.description ? '<p class="snippet">' + highlight(d.description, toks) + '</p>' : '') +
        '<p class="snippet">' + snippet(d, toks) + '</p>';
      list.appendChild(li);
    });
    var msg = res.length === 0 ? 'No results. Try fewer words or clear a filter.'
      : res.length + (res.length === 1 ? ' page' : ' pages');
    els.count.textContent = msg;
  }

  function syncControls() {
    els.q.value = state.q;
    els.from.value = state.from; els.to.value = state.to; els.sort.value = state.sort;
    [].forEach.call(els.sections.children, function (b) {
      b.setAttribute('aria-pressed', String(b.dataset.v === state.section));
    });
    [].forEach.call(els.tags.querySelectorAll('button'), function (b) {
      b.setAttribute('aria-pressed', String(state.tags.indexOf(b.dataset.v) !== -1));
    });
  }

  /* ---------- UI ---------- */
  function build() {
    app.innerHTML = '';
    var box = el('div', { 'class': 'search-box' });
    els.q = el('input', { type: 'search', id: 'q', placeholder: 'Search titles, tags and full text…', 'aria-label': 'Search', autocomplete: 'off' });
    box.appendChild(els.q);
    app.appendChild(box);

    var ctl = el('div', { 'class': 'search-controls' });
    els.sections = el('div', { 'class': 'chip-group', role: 'group', 'aria-label': 'Section' });
    SECTIONS.forEach(function (s) {
      var b = el('button', { type: 'button', 'class': 'chip', 'aria-pressed': 'false' }, s[1]);
      b.dataset.v = s[0];
      els.sections.appendChild(b);
    });
    ctl.appendChild(els.sections);
    els.from = el('input', { type: 'date', id: 'from', 'aria-label': 'From date' });
    els.to = el('input', { type: 'date', id: 'to', 'aria-label': 'To date' });
    var dates = el('span', { 'class': 'chip-group' });
    dates.appendChild(el('label', { 'class': 'search-label', 'for': 'from' }, 'From'));
    dates.appendChild(els.from);
    dates.appendChild(el('label', { 'class': 'search-label', 'for': 'to' }, 'to'));
    dates.appendChild(els.to);
    ctl.appendChild(dates);
    els.sort = el('select', { id: 'sort', 'aria-label': 'Sort order' },
      '<option value="relevance">Sort: relevance</option><option value="newest">Sort: newest</option>');
    ctl.appendChild(els.sort);
    app.appendChild(ctl);

    els.tags = el('div', { 'class': 'chip-group', role: 'group', 'aria-label': 'Tags' });
    var all = {};
    docs.forEach(function (d) { d.tags.forEach(function (t) { all[t] = (all[t] || 0) + 1; }); });
    Object.keys(all).sort().forEach(function (t) {
      var b = el('button', { type: 'button', 'class': 'chip', 'aria-pressed': 'false' }, esc(t));
      b.dataset.v = t;
      els.tags.appendChild(b);
    });
    app.appendChild(els.tags);

    els.count = el('div', { id: 'search-count', 'aria-live': 'polite', role: 'status' });
    els.results = el('ul', { 'class': 'post-list', id: 'results' });
    app.appendChild(els.count);
    app.appendChild(els.results);

    els.q.addEventListener('input', function () {
      clearTimeout(timer);
      timer = setTimeout(function () { state.q = els.q.value.trim(); writeUrl(false); render(); }, 150);
    });
    els.sections.addEventListener('click', function (e) {
      var b = e.target.closest('button'); if (!b) return;
      state.section = b.dataset.v; change();
    });
    els.tags.addEventListener('click', function (e) {
      var b = e.target.closest('button'); if (!b) return;
      var i = state.tags.indexOf(b.dataset.v);
      if (i === -1) state.tags.push(b.dataset.v); else state.tags.splice(i, 1);
      change();
    });
    els.from.addEventListener('change', function () { state.from = els.from.value; change(); });
    els.to.addEventListener('change', function () { state.to = els.to.value; change(); });
    els.sort.addEventListener('change', function () { state.sort = els.sort.value; change(); });
  }
  function change() { writeUrl(true); syncControls(); render(); }

  // The index lives at the site root; this page is at the root too.
  var url = app.dataset.index || 'search-index.json';
  fetch(url).then(function (r) {
    if (!r.ok) throw new Error(r.status);
    return r.json();
  }).then(function (data) {
    docs = data; docs.forEach(prepare);
    build(); readUrl(); syncControls(); render();
    els.q.focus();
    window.addEventListener('popstate', function () { readUrl(); syncControls(); render(); });
  }).catch(function (err) {
    app.innerHTML = '<p>Could not load the search index (' + esc(err.message) + ').</p>';
  });
})();
