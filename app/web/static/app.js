// Atualização automática opcional: consulta /api/whoami a cada 2 s, atualiza
// os campos da página e conta quantas vezes cada pod respondeu.
(function () {
  "use strict";
  var btn = document.getElementById("toggle");
  if (!btn) return;
  var timer = null;
  var counts = { app: {}, backend: {} };

  function get(obj, path) {
    return path.split(".").reduce(function (o, k) { return o == null ? o : o[k]; }, obj);
  }

  function render(kind, fresh) {
    var ul = document.getElementById("tally-" + kind);
    var entries = Object.keys(counts[kind]).sort();
    ul.textContent = "";
    entries.forEach(function (pod) {
      var li = document.createElement("li");
      if (pod === fresh) li.className = "fresh";
      var a = document.createElement("span");
      a.textContent = pod;
      var b = document.createElement("span");
      b.textContent = counts[kind][pod] + "×";
      li.appendChild(a);
      li.appendChild(b);
      ul.appendChild(li);
    });
  }

  function tick() {
    fetch("/api/whoami", { cache: "no-store" })
      .then(function (r) { return r.json(); })
      .then(function (d) {
        document.querySelectorAll("[data-f]").forEach(function (el) {
          var v = get(d, el.getAttribute("data-f"));
          if (typeof v === "number" && el.getAttribute("data-f") === "backend.latency_ms") v = v.toFixed(2);
          el.textContent = v === "" || v == null ? "—" : String(v);
        });
        var app = d.app && d.app.pod || "?";
        var backend = d.backend && d.backend.pod || "erro";
        counts.app[app] = (counts.app[app] || 0) + 1;
        counts.backend[backend] = (counts.backend[backend] || 0) + 1;
        render("app", app);
        render("backend", backend);
      })
      .catch(function () { /* falha transitória: tenta de novo no próximo ciclo */ });
  }

  btn.addEventListener("click", function () {
    if (timer) {
      clearInterval(timer);
      timer = null;
      btn.setAttribute("aria-pressed", "false");
      btn.textContent = "Atualização automática: desligada";
    } else {
      tick();
      timer = setInterval(tick, 2000);
      btn.setAttribute("aria-pressed", "true");
      btn.textContent = "Atualização automática: ligada";
    }
  });
})();
