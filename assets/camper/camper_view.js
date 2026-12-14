// Logik der 3D-Camper-Ansicht im WebView von model_viewer_plus.
//
// Dart -> Seite:  camperSet([...Markierungen]), camperEdit(true|false),
//                 camperShellHit(true|false)
// Seite -> Dart:  Kanal "Camper", JSON:
//   {t:'ready'}                       Modell geladen
//   {t:'tap',  id}                    Markierung angetippt
//   {t:'long', id}                    Markierung lange gedrueckt
//   {t:'place', p:'x y z', n:'x y z'} Bearbeiten: Stelle im Modell getippt
//   {t:'miss'}                        Bearbeiten: daneben getippt
//
// Eine Markierung: {id, p, n, label, value, state, sel}
//   state: on | off | fault | tank-ok | tank-low | tank-high | offline | none
(function () {
  'use strict';
  var mv = document.getElementById('camper');
  var spots = {};
  var editing = false;
  var down = null;

  mv.shadowIntensity = 0.6;

  function post(msg) {
    if (window.Camper && window.Camper.postMessage) {
      window.Camper.postMessage(JSON.stringify(msg));
    }
  }

  function bindPress(btn, id) {
    var timer = null;
    var long = false;
    var start = null;
    btn.addEventListener('pointerdown', function (e) {
      e.stopPropagation();
      long = false;
      start = { x: e.clientX, y: e.clientY };
      timer = setTimeout(function () {
        long = true;
        timer = null;
        post({ t: 'long', id: id });
      }, 550);
    });
    btn.addEventListener('pointermove', function (e) {
      if (start && Math.hypot(e.clientX - start.x, e.clientY - start.y) > 12) {
        clearTimeout(timer);
        timer = null;
        start = null;
      }
    });
    btn.addEventListener('pointerup', function (e) {
      e.stopPropagation();
      if (timer) {
        clearTimeout(timer);
        timer = null;
      }
      if (start && !long) post({ t: 'tap', id: id });
      start = null;
    });
    btn.addEventListener('pointercancel', function () {
      clearTimeout(timer);
      timer = null;
      start = null;
    });
    btn.addEventListener('click', function (e) {
      e.stopPropagation();
    });
    btn.addEventListener('contextmenu', function (e) {
      e.preventDefault();
    });
  }

  window.camperSet = function (list) {
    var keep = {};
    list.forEach(function (s) {
      keep[s.id] = true;
      var name = 'hotspot-' + s.id;
      var b = spots[s.id];
      if (!b) {
        b = document.createElement('button');
        b.slot = name;
        b.setAttribute('data-position', s.p);
        b.setAttribute('data-normal', s.n || '0 1 0');
        b.innerHTML = '<span class="dot"></span><span class="txt">' +
          '<span class="lbl"></span><span class="val"></span></span>';
        bindPress(b, s.id);
        mv.appendChild(b);
        spots[s.id] = b;
      } else if (b.getAttribute('data-position') !== s.p) {
        b.setAttribute('data-position', s.p);
        b.setAttribute('data-normal', s.n || '0 1 0');
        if (mv.updateHotspot) {
          mv.updateHotspot({ name: name, position: s.p, normal: s.n || '0 1 0' });
        }
      }
      b.className = 'spot ' + (s.state || 'none') + (s.sel ? ' sel' : '');
      b.querySelector('.lbl').textContent = s.label || '';
      b.querySelector('.val').textContent = s.value || '';
    });
    Object.keys(spots).forEach(function (id) {
      if (!keep[id]) {
        spots[id].remove();
        delete spots[id];
      }
    });
  };

  window.camperEdit = function (on) {
    editing = !!on;
    document.body.classList.toggle('editing', editing);
  };

  // Aussenhaut fuer das Antippen freigeben (Leuchte aussen) oder durchlassen
  // (Standard, Markierung landet im Innenraum). Greift auf die three.js-Szene
  // von model-viewer zu; fehlt sie, bleibt es beim Standard.
  window.camperShellHit = function (on) {
    try {
      var sym = Object.getOwnPropertySymbols(mv).find(function (s) {
        return s.description === 'scene';
      });
      var scene = sym && mv[sym];
      if (!scene || !scene.traverse) return false;
      scene.traverse(function (o) {
        if (o.userData && o.userData.shell) o.userData.noHit = !on;
      });
      return true;
    } catch (e) {
      return false;
    }
  };

  mv.addEventListener('pointerdown', function (e) {
    down = { x: e.clientX, y: e.clientY, t: Date.now() };
  });

  mv.addEventListener('click', function (e) {
    if (!editing || !down) return;
    var moved = Math.hypot(e.clientX - down.x, e.clientY - down.y);
    if (moved > 10 || Date.now() - down.t > 800) return;
    // erwartet Fensterkoordinaten, rechnet selbst auf das Element um
    var hit = mv.positionAndNormalFromPoint(e.clientX, e.clientY);
    if (!hit) {
      post({ t: 'miss' });
      return;
    }
    post({ t: 'place', p: hit.position.toString(), n: hit.normal.toString() });
  });

  mv.addEventListener('load', function () {
    post({ t: 'ready' });
  });
})();
