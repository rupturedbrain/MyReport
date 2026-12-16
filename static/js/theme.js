/* Theme switcher: light -> dark -> sepia. The pre-paint script in <head>
   already applied the saved/OS theme; this wires up the toggle button. */
(function () {
  var THEMES = ['light', 'dark', 'sepia'];
  var root = document.documentElement;

  function save(t) { try { localStorage.setItem('theme', t); } catch (e) {} }
  function label(btn, t) {
    btn.textContent = 'Theme: ' + t;
    btn.setAttribute('aria-label', 'Switch colour theme (current: ' + t + ')');
  }

  document.addEventListener('DOMContentLoaded', function () {
    var btn = document.getElementById('theme-toggle');
    if (!btn) return;
    label(btn, root.dataset.theme);
    btn.addEventListener('click', function () {
      var i = THEMES.indexOf(root.dataset.theme);
      var next = THEMES[(i + 1) % THEMES.length];
      root.dataset.theme = next;
      save(next);
      label(btn, next);
    });
  });
})();
