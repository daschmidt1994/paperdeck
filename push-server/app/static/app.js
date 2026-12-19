// Small progressive enhancements; the UI works without them except the condition editor.
(function () {
  "use strict";
  var root = document.documentElement;
  var stored = null;
  try { stored = localStorage.getItem("pd-theme"); } catch (e) { /* ignore */ }
  if (stored) root.setAttribute("data-theme", stored);

  document.addEventListener("click", function (ev) {
    var t = ev.target.closest("[data-theme-toggle]");
    if (t) {
      var dark = root.getAttribute("data-theme") === "dark" ||
        (!root.getAttribute("data-theme") && window.matchMedia("(prefers-color-scheme: dark)").matches);
      var next = dark ? "light" : "dark";
      root.setAttribute("data-theme", next);
      try { localStorage.setItem("pd-theme", next); } catch (e) { /* ignore */ }
    }
    if (ev.target.closest("[data-nav-toggle]")) {
      document.getElementById("nav").classList.toggle("open");
    }
  });

  document.addEventListener("submit", function (ev) {
    var msg = ev.target.getAttribute("data-confirm");
    if (msg && !window.confirm(msg)) ev.preventDefault();
  });

  // Reminder form: show only the fields of the selected kind / repeat mode and disable the hidden ones.
  function toggle(selector, attr, value) {
    document.querySelectorAll(selector).forEach(function (el) {
      var show = el.getAttribute(attr).split(" ").indexOf(value) !== -1;
      el.hidden = !show;
      el.querySelectorAll("input, select, textarea").forEach(function (c) { c.disabled = !show; });
    });
  }
  var kind = document.getElementById("kind");
  if (kind) {
    var hiddenKind = document.querySelector('input[type=hidden][name=kind]');
    var applyKind = function () { toggle("[data-kind]", "data-kind", hiddenKind ? hiddenKind.value : kind.value); applyFreq(); };
    var freq = document.getElementById("freq");
    var applyFreq = function () { if (freq) toggle("[data-freq]", "data-freq", freq.value); };
    kind.addEventListener("change", applyKind);
    if (freq) freq.addEventListener("change", applyFreq);
    applyKind();
  }
})();
