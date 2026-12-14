// Logik der 3D-Camper-Ansicht im WebView von model_viewer_plus.
//
// Dart -> Seite:  camperSet([...Markierungen]), camperEdit(true|false),
//                 camperShellHit(true|false)
// Seite -> Dart:  Kanal "Camper", JSON:
//   {t:'ready'}                       Modell geladen
//   {t:'tap',  id}                    Markierung angetippt
//   {t:'hold', id}                    Markierung wird gehalten (Vibration)
//   {t:'long', id}                    gehalten und ohne Wischen losgelassen
//   {t:'dim',  id, level, end}        gehalten und seitlich gewischt,
//                                     level 0..10000 (0 = aus)
//   {t:'place', p:'x y z', n:'x y z'} Bearbeiten: Stelle im Modell getippt
//   {t:'miss'}                        Bearbeiten: daneben getippt
//
// Eine Markierung: {id, p, n, label, value, state, sel, dim, level}
//   state: on | off | fault | tank-ok | offline | none
//   dim:   true, wenn sich das Modul per Wischen dimmen laesst
//   level: aktuelle Helligkeit 0..10000
//
// Aufbau einer Markierung: der Knopf selbst ist nur der Punkt an der
// Modellstelle. Das Feld mit Name und Wert legt layout() neben das
// Fahrzeug (ohne Ueberlappung), eine Linie verbindet es mit seinem Punkt.
(function () {
  'use strict';
  var mv = document.getElementById('camper');
  var spots = {}; // id -> Eintrag
  var editing = false;
  var down = null;

  var HOLD_MS = 450; // ab hier gilt der Druck als gehalten
  var DIM_PX = 160; // Wischweg fuer 0 -> 100 %
  var GAP = 3; // Mindestabstand der Felder in px

  // Licht: Studio-Umgebung (in model-viewer eingebaut, keine Datei),
  // neutrale Tonwertkurve (AgX wirkte zu blass), weiche Schatten. Hier statt als Attribut, weil
  // model_viewer_plus 1.10.0 einige Attribute fehlerhaft ins HTML schreibt.
  mv.environmentImage = 'neutral';
  mv.toneMapping = 'neutral';
  mv.exposure = 1.0;
  mv.shadowIntensity = 0.8;
  mv.shadowSoftness = 0.9;

  function post(msg) {
    if (window.Camper && window.Camper.postMessage) {
      window.Camper.postMessage(JSON.stringify(msg));
    }
  }

  // ---------------- Druck, Halten, Wischen ----------------

  function bindPress(entry, id) {
    var b = entry.b;
    var timer = null;
    var st = null; // {x, y, held, dimming, base, level, lastPost}

    function cancel() {
      clearTimeout(timer);
      timer = null;
      b.classList.remove('held');
      b.classList.remove('dimming');
      st = null;
    }

    b.addEventListener('pointerdown', function (e) {
      e.stopPropagation();
      try { b.setPointerCapture(e.pointerId); } catch (_) {}
      st = { x: e.clientX, y: e.clientY, held: false, dimming: false };
      timer = setTimeout(function () {
        timer = null;
        if (!st) return;
        st.held = true;
        b.classList.add('held');
        post({ t: 'hold', id: id });
      }, HOLD_MS);
    });

    b.addEventListener('pointermove', function (e) {
      if (!st) return;
      e.stopPropagation();
      var dx = e.clientX - st.x;
      var dy = e.clientY - st.y;
      if (!st.held) {
        // Vor dem Halten bewegt: kein Antippen.
        if (Math.hypot(dx, dy) > 12) cancel();
        return;
      }
      var d = entry.data;
      if (!st.dimming) {
        if (editing || !d.dim || Math.abs(dx) < 8) return;
        st.dimming = true;
        st.x = e.clientX; // ab hier zaehlt der Weg
        st.base = d.state === 'on' ? (d.level || 0) : 0;
        st.level = st.base;
        st.lastPost = 0;
        b.classList.add('dimming');
        dx = 0;
      }
      var lvl = Math.round(st.base + dx / DIM_PX * 10000);
      lvl = Math.max(0, Math.min(10000, lvl));
      lvl = Math.round(lvl / 100) * 100; // ganze Prozent
      if (lvl === st.level) return;
      st.level = lvl;
      showLevel(entry, lvl);
      var now = Date.now();
      if (now - st.lastPost >= 120) {
        st.lastPost = now;
        post({ t: 'dim', id: id, level: lvl, end: false });
      }
    });

    b.addEventListener('pointerup', function (e) {
      e.stopPropagation();
      if (!st) return;
      var s = st;
      clearTimeout(timer);
      timer = null;
      st = null;
      b.classList.remove('held');
      b.classList.remove('dimming');
      if (s.dimming) {
        if (s.level !== undefined) {
          post({ t: 'dim', id: id, level: s.level, end: true });
        }
      } else if (s.held) {
        post({ t: 'long', id: id });
      } else {
        post({ t: 'tap', id: id });
      }
    });

    b.addEventListener('pointercancel', cancel);
    b.addEventListener('click', function (e) { e.stopPropagation(); });
    b.addEventListener('contextmenu', function (e) { e.preventDefault(); });
  }

  function showLevel(entry, lvl) {
    var pct = Math.round(lvl / 100);
    entry.bar.style.width = pct + '%';
    entry.val.textContent = pct > 0 ? pct + ' %' : 'aus';
  }

  // ---------------- Markierungen setzen ----------------

  window.camperSet = function (list) {
    var keep = {};
    list.forEach(function (s) {
      keep[s.id] = true;
      var name = 'hotspot-' + s.id;
      var entry = spots[s.id];
      if (!entry) {
        var b = document.createElement('button');
        b.slot = name;
        b.setAttribute('data-position', s.p);
        b.setAttribute('data-normal', s.n || '0 1 0');
        b.innerHTML = '<span class="lead"></span>' +
          '<span class="box"><span class="bar"></span>' +
          '<span class="lbl"></span><span class="val"></span></span>';
        entry = {
          b: b,
          box: b.querySelector('.box'),
          lead: b.querySelector('.lead'),
          bar: b.querySelector('.bar'),
          lbl: b.querySelector('.lbl'),
          val: b.querySelector('.val'),
          data: s
        };
        bindPress(entry, s.id);
        mv.appendChild(b);
        spots[s.id] = entry;
      } else if (entry.b.getAttribute('data-position') !== s.p) {
        entry.b.setAttribute('data-position', s.p);
        entry.b.setAttribute('data-normal', s.n || '0 1 0');
        if (mv.updateHotspot) {
          mv.updateHotspot({ name: name, position: s.p, normal: s.n || '0 1 0' });
        }
      }
      entry.data = s;
      var cl = entry.b.classList;
      var keepCls = ['held', 'dimming'].filter(function (c) {
        return cl.contains(c);
      });
      entry.b.className = ['spot', s.state || 'none', s.sel ? 'sel' : '',
        s.dim ? 'can-dim' : ''].concat(keepCls).join(' ').trim();
      entry.lbl.textContent = s.label || '';
      // Waehrend des Wischens zeigt das Feld den gewischten Wert.
      if (keepCls.indexOf('dimming') < 0) {
        entry.val.textContent = s.value || '';
        entry.bar.style.width =
          (s.dim && s.state === 'on' ? Math.round((s.level || 0) / 100) : 0) + '%';
      }
    });
    Object.keys(spots).forEach(function (id) {
      if (!keep[id]) {
        spots[id].b.remove();
        delete spots[id];
      }
    });
    scheduleLayout();
  };

  // ---------------- Felder neben dem Fahrzeug anordnen ----------------
  //
  // Die Felder liegen nicht auf dem Camper, sondern daneben: in Reihen
  // ueber und unter dem Fahrzeug (Hochformat) oder in Spalten links und
  // rechts (Querformat, je nachdem wo mehr Platz ist). Eine Linie fuehrt
  // vom Punkt im Modell zum Feld. Den Umriss des Fahrzeugs auf dem
  // Bildschirm liefern acht unsichtbare Hotspots an den Ecken des Modells.

  var BOX = { x0: -2.90, x1: 2.90, y0: 0.0, y1: 2.72, z0: -1.02, z1: 1.02 };
  var M = 10; // Abstand Feld <-> Fahrzeug
  var EDGE = 4; // Abstand zum Bildschirmrand
  var corners = [];
  [BOX.x0, BOX.x1].forEach(function (x) {
    [BOX.y0, BOX.y1].forEach(function (y) {
      [BOX.z0, BOX.z1].forEach(function (z) {
        var c = document.createElement('div');
        c.className = 'bb';
        c.slot = 'hotspot-bb' + corners.length;
        c.setAttribute('data-position', x + 'm ' + y + 'm ' + z + 'm');
        mv.appendChild(c);
        corners.push(c);
      });
    });
  });

  var layoutQueued = false;

  function scheduleLayout() {
    if (layoutQueued) return;
    layoutQueued = true;
    // zwei Frames: model-viewer setzt die Hotspot-Positionen beim Rendern
    requestAnimationFrame(function () {
      requestAnimationFrame(function () {
        layoutQueued = false;
        layout();
      });
    });
  }

  function vehicleRect() {
    var r = null;
    corners.forEach(function (c) {
      var b = c.getBoundingClientRect();
      if (b.left === 0 && b.top === 0 && b.width === 0) return;
      if (!r) {
        r = { l: b.left, t: b.top, r: b.left, b: b.top };
      } else {
        r.l = Math.min(r.l, b.left);
        r.t = Math.min(r.t, b.top);
        r.r = Math.max(r.r, b.left);
        r.b = Math.max(r.b, b.top);
      }
    });
    return r;
  }

  function clamp(v, lo, hi) {
    return Math.max(lo, Math.min(hi, v));
  }

  // Felder einer Reihe nebeneinander, moeglichst unter ihrem Punkt.
  function packRow(row, vw) {
    row.sort(function (a, b) { return a.cx - b.cx; });
    var x = EDGE;
    row.forEach(function (it) {
      it.x = Math.max(clamp(it.cx - it.w / 2, EDGE, vw - EDGE - it.w), x);
      x = it.x + it.w + GAP;
    });
    var right = vw - EDGE;
    for (var i = row.length - 1; i >= 0; i--) {
      var it = row[i];
      if (it.x + it.w > right) it.x = right - it.w;
      right = it.x - GAP;
    }
  }

  // Felder in Reihen aufteilen, die in die Breite passen.
  function rows(list, vw) {
    list.sort(function (a, b) { return a.cx - b.cx; });
    var out = [];
    var cur = [];
    var width = 0;
    list.forEach(function (it) {
      if (cur.length && width + it.w > vw - 2 * EDGE) {
        out.push(cur);
        cur = [];
        width = 0;
      }
      cur.push(it);
      width += it.w + GAP;
    });
    if (cur.length) out.push(cur);
    return out;
  }

  // Felder einer Spalte untereinander, moeglichst auf Hoehe ihres Punkts.
  function packColumn(col, vh) {
    col.sort(function (a, b) { return a.cy - b.cy; });
    var y = EDGE;
    col.forEach(function (it) {
      it.y = Math.max(clamp(it.cy - it.h / 2, EDGE, vh - EDGE - it.h), y);
      y = it.y + it.h + GAP;
    });
    var bottom = vh - EDGE;
    for (var i = col.length - 1; i >= 0; i--) {
      var it = col[i];
      if (it.y + it.h > bottom) it.y = bottom - it.h;
      bottom = it.y - GAP;
    }
  }

  function layout() {
    var vw = mv.clientWidth;
    var vh = mv.clientHeight;
    var rect = vehicleRect();
    var items = [];
    Object.keys(spots).forEach(function (id) {
      var e = spots[id];
      var r = e.b.getBoundingClientRect(); // nur der Punkt
      if (r.width === 0 && r.height === 0) return;
      items.push({ e: e, cx: r.left + r.width / 2, cy: r.top + r.height / 2,
        w: e.box.offsetWidth, h: e.box.offsetHeight, x: 0, y: 0 });
    });
    if (!items.length) return;
    if (!rect) rect = { l: vw / 2, r: vw / 2, t: vh / 2, b: vh / 2 };
    var midX = (rect.l + rect.r) / 2;
    var midY = (rect.t + rect.b) / 2;
    var spaceV = Math.max(0, rect.t) + Math.max(0, vh - rect.b);
    var spaceH = Math.max(0, rect.l) + Math.max(0, vw - rect.r);
    var maxW = Math.max.apply(null, items.map(function (i) { return i.w; }));
    var maxH = Math.max.apply(null, items.map(function (i) { return i.h; }));

    if (spaceH > spaceV && spaceH / 2 > maxW + M) {
      // Spalten links und rechts
      var left = items.filter(function (i) { return i.cx < midX; });
      var right = items.filter(function (i) { return i.cx >= midX; });
      packColumn(left, vh);
      packColumn(right, vh);
      left.forEach(function (i) {
        i.x = Math.max(EDGE, rect.l - M - i.w);
      });
      right.forEach(function (i) {
        i.x = Math.min(vw - EDGE - i.w, rect.r + M);
      });
    } else {
      // Reihen oben und unten, die erste Reihe am Fahrzeug
      var top = items.filter(function (i) { return i.cy < midY; });
      var bottom = items.filter(function (i) { return i.cy >= midY; });
      // Reicht der Platz nicht, rutschen die Reihen an den Bildschirmrand
      // und liegen dann doch ueber dem Fahrzeug.
      var step = maxH + GAP;
      var topRows = rows(top, vw);
      topRows.forEach(function (row, k) {
        packRow(row, vw);
        var n = topRows.length;
        row.forEach(function (i) {
          i.y = Math.max(EDGE + (n - 1 - k) * step + (maxH - i.h),
            rect.t - M - maxH - k * step + (maxH - i.h));
        });
      });
      var botRows = rows(bottom, vw);
      botRows.forEach(function (row, k) {
        packRow(row, vw);
        var n = botRows.length;
        row.forEach(function (i) {
          i.y = Math.min(vh - EDGE - maxH - (n - 1 - k) * step,
            rect.b + M + k * step);
        });
      });
    }

    items.forEach(function (it) {
      var e = it.e;
      var dx = Math.round(it.x - it.cx);
      var dy = Math.round(it.y - it.cy);
      e.box.style.transform = 'translate(' + dx + 'px, ' + dy + 'px)';
      // Linie vom Punkt zum naechsten Punkt am Feldrand
      var tx = clamp(0, dx, dx + it.w);
      var ty = clamp(0, dy, dy + it.h);
      var len = Math.hypot(tx, ty);
      if (len > 2) {
        e.lead.style.width = len + 'px';
        e.lead.style.transform =
          'rotate(' + (Math.atan2(ty, tx) * 180 / Math.PI) + 'deg)';
        e.lead.style.display = 'block';
      } else {
        e.lead.style.display = 'none';
      }
    });
  }

  mv.addEventListener('camera-change', scheduleLayout);
  window.addEventListener('resize', scheduleLayout);

  // ---------------- Bearbeiten ----------------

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
    scheduleLayout();
  });
})();
