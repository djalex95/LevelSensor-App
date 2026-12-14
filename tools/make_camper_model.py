#!/usr/bin/env python3
"""Erzeugt das Modell fuer die 3D-Camper-Ansicht der App.

Ausgabe: assets/camper/camper.glb (glTF 2.0, binaer, ohne Texturen).
Nur Python-Standardbibliothek.

Ein Kastenwagen mit Aufstelldach. Die Aussenhaut ist halbdurchsichtig
(alphaMode BLEND) mit abgerundeten Kanten und Radlaeufen, dazu getoente
Scheiben, Stossfaenger, Leuchten, Spiegel, Reifen mit Felgen. Innen: Bett
hinten mit Stauraum (Frischwassertank, Batterie), Kueche mit Spuele,
Kochfeld und Haengeschrank auf der Beifahrerseite, auf der Fahrerseite
Nasszelle und davor die Sitzbank mit Haengeschrank und Tisch, Fahrerhaus,
Grauwassertank unter dem Boden. Moebel und Polster haben gefaste Kanten.

Koordinaten in Metern: x = Laenge (Front bei +x), y = Hoehe, z = Breite;
+z ist rechts in Fahrtrichtung (Beifahrerseite), -z links (Fahrerseite).
Die App speichert die Positionen der Markierungen in diesen Koordinaten.
Wer das Modell aendert, sollte Aussenmasse und Lage beibehalten, sonst
sitzen bereits gesetzte Markierungen daneben.

Aufruf (aus dem Projektordner):  python3 tools/make_camper_model.py
"""

import json
import math
import os
import struct

OUT = os.path.join(os.path.dirname(__file__), '..', 'assets', 'camper',
                   'camper.glb')

# ----------------------------------------------------------------------
# Materialien (PBR metallic/roughness)
# ----------------------------------------------------------------------

MATERIALS = []


def material(name, rgb, alpha=1.0, double=False, rough=0.8, metal=0.0,
             emissive=None):
    m = {
        'name': name,
        'pbrMetallicRoughness': {
            'baseColorFactor': [rgb[0], rgb[1], rgb[2], alpha],
            'metallicFactor': metal,
            'roughnessFactor': rough,
        },
    }
    if alpha < 1.0:
        m['alphaMode'] = 'BLEND'
    if double:
        m['doubleSided'] = True
    if emissive:
        m['emissiveFactor'] = list(emissive)
    MATERIALS.append(m)
    return len(MATERIALS) - 1


PAINT = material('Lack', (0.93, 0.95, 0.97), alpha=0.13, double=True,
                 rough=0.25)
ROOF = material('Aufstelldach', (0.97, 0.97, 0.95), alpha=0.24, double=True,
                rough=0.4)
GLASS = material('Scheiben', (0.06, 0.10, 0.14), alpha=0.42, double=True,
                 rough=0.05)
EDGE = material('Kanten', (0.42, 0.52, 0.62))
TIRE = material('Reifen', (0.07, 0.07, 0.08), rough=0.9)
RIM = material('Felgen', (0.78, 0.79, 0.81), rough=0.3, metal=1.0)
PLASTIC = material('Kunststoff', (0.10, 0.10, 0.11), rough=0.6)
HEADLIGHT = material('Scheinwerfer', (0.92, 0.93, 0.90), rough=0.1,
                     emissive=(0.25, 0.25, 0.22))
TAILLIGHT = material('Ruecklicht', (0.75, 0.06, 0.05), rough=0.2,
                     emissive=(0.25, 0.0, 0.0))
FLOOR = material('Boden', (0.66, 0.55, 0.42), rough=0.55)
WOOD = material('Holz', (0.62, 0.43, 0.27), rough=0.55)
MATTRESS = material('Matratze', (0.88, 0.89, 0.93), rough=0.95)
CABINET = material('Moebel', (0.94, 0.94, 0.92), rough=0.45)
FABRIC = material('Polster', (0.30, 0.42, 0.60), rough=0.95)
SEAT = material('Sitze', (0.20, 0.20, 0.23), rough=0.9)
WETROOM = material('Nasszelle', (0.66, 0.78, 0.86), rough=0.35)
STEEL = material('Edelstahl', (0.80, 0.80, 0.82), rough=0.25, metal=1.0)
COOKTOP = material('Kochfeld', (0.05, 0.05, 0.06), rough=0.15)
FRESH = material('Frischwasser', (0.20, 0.52, 0.92), rough=0.4)
GREY = material('Grauwasser', (0.48, 0.48, 0.44), rough=0.6)
BATTERY = material('Batterie', (0.16, 0.16, 0.16), rough=0.6)

# ----------------------------------------------------------------------
# Vektorhilfen
# ----------------------------------------------------------------------


def norm(v):
    length = math.sqrt(sum(c * c for c in v)) or 1.0
    return tuple(c / length for c in v)


def sub(a, b):
    return tuple(x - y for x, y in zip(a, b))


def add(a, b):
    return tuple(x + y for x, y in zip(a, b))


def mul(a, s):
    return tuple(x * s for x in a)


def dot(a, b):
    return sum(x * y for x, y in zip(a, b))


def cross(a, b):
    return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2],
            a[0] * b[1] - a[1] * b[0])


# ----------------------------------------------------------------------
# Dreieckslisten
# ----------------------------------------------------------------------


class Tris:
    """Dreiecke mit Flaechennormalen; smooth() glaettet weiche Kanten."""

    def __init__(self):
        self.pos = []
        self.nrm = []

    def tri(self, a, b, c):
        n = norm(cross(sub(b, a), sub(c, a)))
        for p in (a, b, c):
            self.pos.append(p)
            self.nrm.append(n)

    def tri_dir(self, a, b, c, want):
        """Dreieck, dessen Normale in Richtung want zeigt."""
        if dot(cross(sub(b, a), sub(c, a)), want) < 0:
            b, c = c, b
        self.tri(a, b, c)

    def tri_out(self, a, b, c, inside):
        """Dreieck, das von Punkt inside weg zeigt."""
        mid = mul(add(add(a, b), c), 1 / 3)
        self.tri_dir(a, b, c, sub(mid, inside))

    def quad(self, a, b, c, d):
        self.tri(a, b, c)
        self.tri(a, c, d)

    def quad_out(self, a, b, c, d, inside):
        self.tri_out(a, b, c, inside)
        self.tri_out(a, c, d, inside)

    def extend(self, other):
        self.pos += other.pos
        self.nrm += other.nrm
        return self

    def smooth(self, crease_deg=40):
        """Mittelt Normalen gleicher Punkte, deren Flaechen weniger als
        crease_deg auseinander liegen."""
        lim = math.cos(math.radians(crease_deg))
        groups = {}
        for i, p in enumerate(self.pos):
            key = tuple(round(c, 5) for c in p)
            groups.setdefault(key, []).append(i)
        out = list(self.nrm)
        for idx in groups.values():
            for i in idx:
                acc = (0.0, 0.0, 0.0)
                for j in idx:
                    if dot(self.nrm[i], self.nrm[j]) >= lim:
                        acc = add(acc, self.nrm[j])
                out[i] = norm(acc)
        self.nrm = out
        return self


def chamfer_box(x0, x1, y0, y1, z0, z1, b=0.015):
    """Quader mit gefasten Kanten (Fase b)."""
    lo = (x0, y0, z0)
    hi = (x1, y1, z1)
    b = min(b, (x1 - x0) / 2.01, (y1 - y0) / 2.01, (z1 - z0) / 2.01)
    inner = [(lo[k] + b, hi[k] - b) for k in range(3)]
    outer = [(lo[k], hi[k]) for k in range(3)]
    center = tuple((lo[k] + hi[k]) / 2 for k in range(3))
    t = Tris()

    def pt(ext, signs, free=None, fval=0.0):
        c = []
        for k in range(3):
            if k == ext:
                c.append(outer[k][signs[k]])
            elif k == free:
                c.append(fval)
            else:
                c.append(inner[k][signs[k]])
        return tuple(c)

    # Hauptflaechen
    for a in range(3):
        u, v = [k for k in range(3) if k != a]
        for s in (0, 1):
            corners = []
            for su, sv in ((0, 0), (1, 0), (1, 1), (0, 1)):
                sg = [0, 0, 0]
                sg[a], sg[u], sg[v] = s, su, sv
                corners.append(pt(a, sg))
            t.quad_out(*corners, center)
    # Kantenfasen
    for a1 in range(3):
        for a2 in range(a1 + 1, 3):
            a3 = 3 - a1 - a2
            for s1 in (0, 1):
                for s2 in (0, 1):
                    sg = [0, 0, 0]
                    sg[a1], sg[a2] = s1, s2
                    lo3, hi3 = inner[a3]
                    t.quad_out(pt(a1, sg, a3, lo3), pt(a1, sg, a3, hi3),
                               pt(a2, sg, a3, hi3), pt(a2, sg, a3, lo3),
                               center)
    # Eckdreiecke
    for sx in (0, 1):
        for sy in (0, 1):
            for sz in (0, 1):
                sg = (sx, sy, sz)
                t.tri_out(pt(0, sg), pt(1, sg), pt(2, sg), center)
    return t


def lathe(cx, cy, profile, face=0.0, seg=28):
    """Drehkoerper um eine Achse parallel zu z durch (cx, cy).
    profile: Liste (r, z). Segmente mit gleichem z sind Stirnflaechen und
    zeigen nach face (+1/-1 in z), die anderen zeigen von der Achse weg."""
    t = Tris()
    ring = [(math.cos(2 * math.pi * i / seg), math.sin(2 * math.pi * i / seg))
            for i in range(seg)]
    for j in range(len(profile) - 1):
        (r0, z0), (r1, z1) = profile[j], profile[j + 1]
        flat = abs(z1 - z0) < 1e-9
        for i in range(seg):
            c0, c1 = ring[i], ring[(i + 1) % seg]
            a = (cx + r0 * c0[0], cy + r0 * c0[1], z0)
            b = (cx + r0 * c1[0], cy + r0 * c1[1], z0)
            c = (cx + r1 * c1[0], cy + r1 * c1[1], z1)
            d = (cx + r1 * c0[0], cy + r1 * c0[1], z1)
            if flat:
                want = (0.0, 0.0, face)
            else:
                m = mul(add(add(a, b), add(c, d)), 0.25)
                want = (m[0] - cx, m[1] - cy, 0.0)
            if r0 > 0:
                t.tri_dir(a, b, c, want)
            t.tri_dir(a, c, d, want)
    return t


# ----------------------------------------------------------------------
# Profile (xy-Ebene) und Karosserie als abgerundete Extrusion
# ----------------------------------------------------------------------


def fillet(points, radii, seg=4):
    """Rundet Ecken eines Polygons ab; radii[i] = 0 laesst Ecke i spitz."""
    out = []
    n = len(points)
    for i in range(n):
        v = points[i]
        r = radii[i]
        if r <= 0:
            out.append(v)
            continue
        p, q = points[i - 1], points[(i + 1) % n]
        u1 = norm(sub(p, v))
        u2 = norm(sub(q, v))
        ang = math.acos(max(-0.999, min(0.999, dot(u1, u2))))
        tlen = r / math.tan(ang / 2)
        lim = 0.45 * min(math.dist(p, v), math.dist(q, v))
        if tlen > lim:
            tlen = lim
            r = tlen * math.tan(ang / 2)
        t1 = add(v, mul(u1, tlen))
        t2 = add(v, mul(u2, tlen))
        c = add(v, mul(norm(add(u1, u2)), r / math.sin(ang / 2)))
        a1 = math.atan2(t1[1] - c[1], t1[0] - c[0])
        a2 = math.atan2(t2[1] - c[1], t2[0] - c[0])
        da = a2 - a1
        while da > math.pi:
            da -= 2 * math.pi
        while da < -math.pi:
            da += 2 * math.pi
        for k in range(seg + 1):
            a = a1 + da * k / seg
            out.append((c[0] + r * math.cos(a), c[1] + r * math.sin(a)))
    return out


def offset(poly, d):
    """Polygon (gegen den Uhrzeigersinn) um d nach innen versetzen."""
    n = len(poly)
    out = []
    for i in range(n):
        p, v, q = poly[i - 1], poly[i], poly[(i + 1) % n]
        e1 = norm(sub(v, p))
        e2 = norm(sub(q, v))
        n1 = (-e1[1], e1[0])
        n2 = (-e2[1], e2[0])
        m = norm(add(n1, n2))
        k = max(dot(m, n1), 0.3)
        out.append(add(v, mul(m, d / k)))
    return out


def triangulate(poly):
    """Ohrenschneiden fuer ein einfaches Polygon (gegen den Uhrzeigersinn)."""
    idx = list(range(len(poly)))
    tris = []

    def area2(a, b, c):
        return (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])

    def inside(p, a, b, c):
        return (area2(a, b, p) >= 0 and area2(b, c, p) >= 0
                and area2(c, a, p) >= 0)

    while len(idx) > 3:
        for k in range(len(idx)):
            i0, i1, i2 = idx[k - 1], idx[k], idx[(k + 1) % len(idx)]
            a, b, c = poly[i0], poly[i1], poly[i2]
            if area2(a, b, c) <= 1e-12:
                continue
            if any(inside(poly[j], a, b, c) for j in idx
                   if j not in (i0, i1, i2)):
                continue
            tris.append((i0, i1, i2))
            idx.pop(k)
            break
        else:
            raise ValueError('Polygon laesst sich nicht zerlegen')
    tris.append(tuple(idx))
    return tris


def rounded_extrusion(profile, half_w, r_side, steps=3):
    """Profil quer extrudiert, Laengskanten mit Radius r_side gerundet.
    Liefert (Tris, Liste der Querschnitte (z, Polygon))."""
    pos = []
    for k in range(steps + 1):
        phi = math.pi / 2 * k / steps
        pos.append((half_w - r_side + r_side * math.sin(phi),
                    offset(profile, r_side * (1 - math.cos(phi)))))
    slices = [(-z, p) for z, p in reversed(pos)] + pos
    t = Tris()
    n = len(profile)
    for (za, pa), (zb, pb) in zip(slices, slices[1:]):
        for i in range(n):
            j = (i + 1) % n
            t.quad((pa[i][0], pa[i][1], za), (pa[j][0], pa[j][1], za),
                   (pb[j][0], pb[j][1], zb), (pb[i][0], pb[i][1], zb))
    t.smooth(50)
    caps = Tris()
    # Zerlegung des unversetzten Profils auch fuer die versetzten Deckel
    # nutzen (an den Radlaeufen ist das versetzte Profil nicht immer
    # sauber genug fuer das Ohrenschneiden).
    cap_tris = triangulate(profile)
    for z, p in (slices[0], slices[-1]):
        for a, b, c in cap_tris:
            pa, pb, pc = ((p[i][0], p[i][1], z) for i in (a, b, c))
            caps.tri_dir(pa, pb, pc, (0.0, 0.0, z))
    return t.extend(caps), slices


def outline(poly, z):
    lines = []
    for i in range(len(poly)):
        a, b = poly[i - 1], poly[i]
        lines += [(a[0], a[1], z), (b[0], b[1], z)]
    return lines


def side_panel(poly2d, z):
    """Flache Scheibe in der Ebene z (Fenster seitlich), Normale nach aussen."""
    t = Tris()
    for a, b, c in triangulate(poly2d):
        pa, pb, pc = ((poly2d[i][0], poly2d[i][1], z) for i in (a, b, c))
        t.tri_dir(pa, pb, pc, (0.0, 0.0, z))
    return t


# ----------------------------------------------------------------------
# Szene
# ----------------------------------------------------------------------

W = 1.0  # halbe Breite der Karosserie
R_SIDE = 0.10  # Rundung der Laengskanten
WHEEL_Y = 0.36
WHEEL_R = 0.36

OBJECTS = []  # (Name, Material, Tris)
LINES = []  # (Name, Material, [Punkte paarweise])

# Teile, die Antippen durchlassen (Aussenhaut, Scheiben): model-viewer
# ueberspringt beim Treffertest Objekte mit userData.noHit, und der
# glTF-Loader legt die "extras" eines Knotens dort ab. So landet eine
# Markierung im Innenraum statt auf der durchsichtigen Wand davor.
NO_HIT = {'Karosserie', 'Aufstelldach', 'Karosserie-Kanten', 'Scheiben'}


def obj(name, mat, tris):
    OBJECTS.append((name, mat, tris))


def arch(cx, r, y_cut, steps=12):
    """Radlauf als Bogen von hinten nach vorn (Unterkante bei y_cut)."""
    a0 = math.asin(max(-1.0, min(1.0, (y_cut - WHEEL_Y) / r)))
    pts = []
    for k in range(steps + 1):
        a = math.pi - a0 - (math.pi - 2 * a0) * k / steps
        pts.append((cx + r * math.cos(a), WHEEL_Y + r * math.sin(a)))
    return pts


BOTTOM = 0.40
# Seitenprofil gegen den Uhrzeigersinn, Radius je Ecke
body_pts = [((-2.70, BOTTOM), 0.06)]
body_pts += [(p, 0.0) for p in arch(-1.65, 0.46, BOTTOM)]
body_pts += [(p, 0.0) for p in arch(1.85, 0.46, BOTTOM)]
body_pts += [
    ((2.62, BOTTOM), 0.06),
    ((2.80, 0.56), 0.10),
    ((2.82, 1.08), 0.10),
    ((2.36, 1.33), 0.12),
    ((1.80, 2.20), 0.12),
    ((1.55, 2.30), 0.10),
    ((-2.60, 2.32), 0.10),
    ((-2.74, 2.15), 0.08),
]
BODY = fillet([p for p, _ in body_pts], [r for _, r in body_pts])
body, body_slices = rounded_extrusion(BODY, W, R_SIDE)
obj('Karosserie', PAINT, body)

POPTOP = fillet([(-1.60, 2.30), (1.30, 2.285), (1.30, 2.45), (-1.60, 2.72)],
                [0.0, 0.0, 0.05, 0.05], seg=3)
PW = 0.92
roof, roof_slices = rounded_extrusion(POPTOP, PW, 0.03, steps=2)
obj('Aufstelldach', ROOF, roof)

# Kanten: Kontur auf halber Seitenrundung und am Aufstelldach
edge_lines = []
for z, p in (body_slices[1], body_slices[-2], roof_slices[0],
             roof_slices[-1]):
    edge_lines += outline(p, z)
LINES.append(('Karosserie-Kanten', EDGE, edge_lines))

# Scheiben (leicht vor der Aussenhaut)
glass = Tris()
ZG = W + 0.004
cab_window = [(1.30, 1.42), (2.12, 1.42), (1.72, 2.06), (1.30, 2.06)]
rear_side = [(-2.40, 1.45), (-1.70, 1.45), (-1.70, 2.00), (-2.40, 2.00)]
side_windows = {
    +1: [cab_window,
         [(0.35, 1.42), (1.15, 1.42), (1.15, 2.02), (0.35, 2.02)],  # Tuer
         [(-1.20, 1.45), (-0.30, 1.45), (-0.30, 1.80), (-1.20, 1.80)],
         rear_side],
    -1: [cab_window, rear_side],
}
for sign, wins in side_windows.items():
    for w in wins:
        glass.extend(side_panel(fillet(w, [0.05] * 4, seg=2), sign * ZG))


def on_line(p0, p1, y, out):
    """Punkt auf der Strecke p0-p1 bei Hoehe y, um out nach aussen."""
    t = (y - p0[1]) / (p1[1] - p0[1])
    x = p0[0] + (p1[0] - p0[0]) * t
    e = norm(sub(p1, p0))
    return (x + e[1] * out, y - e[0] * out)


# Frontscheibe auf der Schraege Motorhaube -> Dach
ws0, ws1 = (2.36, 1.33), (1.80, 2.20)
lo = on_line(ws0, ws1, 1.42, 0.006)
hi = on_line(ws0, ws1, 2.10, 0.006)
zw = W - R_SIDE - 0.03
glass.tri_dir((lo[0], lo[1], -zw), (lo[0], lo[1], zw), (hi[0], hi[1], zw),
              (1.0, 0.6, 0.0))
glass.tri_dir((lo[0], lo[1], -zw), (hi[0], hi[1], zw), (hi[0], hi[1], -zw),
              (1.0, 0.6, 0.0))
# Heckscheiben (zwei Hecktueren)
xr = -2.74 - 0.006
for z0, z1 in ((0.08, 0.80), (-0.80, -0.08)):
    glass.tri_dir((xr, 1.45, z0), (xr, 1.45, z1), (xr, 2.00, z1),
                  (-1.0, 0.0, 0.0))
    glass.tri_dir((xr, 1.45, z0), (xr, 2.00, z1), (xr, 2.00, z0),
                  (-1.0, 0.0, 0.0))
obj('Scheiben', GLASS, glass)

# Anbauteile aussen
obj('Stossfaenger vorne', PLASTIC,
    chamfer_box(2.70, 2.90, 0.42, 0.70, -0.98, 0.98, 0.05))
obj('Stossfaenger hinten', PLASTIC,
    chamfer_box(-2.86, -2.66, 0.42, 0.66, -0.98, 0.98, 0.05))
obj('Kuehlergrill', PLASTIC,
    chamfer_box(2.76, 2.85, 0.74, 0.98, -0.50, 0.50, 0.02))
for s, sname in ((-1, 'links'), (1, 'rechts')):
    obj(f'Scheinwerfer {sname}', HEADLIGHT,
        chamfer_box(2.70, 2.84, 0.86, 1.02, *sorted((s * 0.56, s * 0.88)),
                    0.03))
    obj(f'Ruecklicht {sname}', TAILLIGHT,
        chamfer_box(-2.79, -2.70, 0.72, 1.18, *sorted((s * 0.84, s * 0.97)),
                    0.02))
    obj(f'Spiegel {sname}', PLASTIC,
        chamfer_box(1.98, 2.10, 1.48, 1.70, *sorted((s * 1.00, s * 1.20)),
                    0.03))


def wheel(cx, side):
    """Reifen und Felge; side -1 links, +1 rechts (aussen = side)."""
    z_in = side * (W - 0.27)
    z_out = side * (W - 0.02)
    tire = lathe(cx, WHEEL_Y, [(0.32, z_in), (0.35, z_in + side * 0.03),
                               (WHEEL_R, (z_in + z_out) / 2),
                               (0.35, z_out - side * 0.03), (0.32, z_out)])
    tire.smooth(50)
    tire.extend(lathe(cx, WHEEL_Y, [(0.20, z_in), (0.32, z_in)], -side))
    tire.extend(lathe(cx, WHEEL_Y, [(0.20, z_out), (0.32, z_out)], side))
    zf = z_out + side * 0.004
    rim = lathe(cx, WHEEL_Y, [(0.0, zf), (0.20, zf)], side)
    zh = zf + side * 0.012
    rim.extend(lathe(cx, WHEEL_Y, [(0.0, zh), (0.07, zh)], side, seg=12))
    rim.extend(lathe(cx, WHEEL_Y, [(0.07, zf), (0.07, zh)], seg=12))
    return tire, rim


for name, x in (('Rad vorne', 1.85), ('Rad hinten', -1.65)):
    for side, sname in ((-1, 'links'), (1, 'rechts')):
        tire, rim = wheel(x, side)
        obj(f'{name} {sname}', TIRE, tire)
        obj(f'Felge {name} {sname}', RIM, rim)

I = W - R_SIDE  # Innenwand
obj('Boden', FLOOR, chamfer_box(-2.65, 2.0, 0.45, 0.50, -I, I, 0.005))

# Heck: Bett ueber dem Stauraum
obj('Bett', WOOD, chamfer_box(-2.65, -1.55, 0.95, 1.05, -I, I, 0.01))
obj('Matratze', MATTRESS,
    chamfer_box(-2.62, -1.58, 1.05, 1.22, -I + 0.02, I - 0.02, 0.05))
obj('Kissen', MATTRESS, chamfer_box(-2.58, -2.30, 1.22, 1.32, -0.75, 0.75,
                                    0.04))
obj('Frischwassertank', FRESH,
    chamfer_box(-2.50, -1.90, 0.50, 0.90, 0.10, 0.85, 0.03))
obj('Batterie', BATTERY,
    chamfer_box(-2.50, -2.10, 0.50, 0.76, -0.85, -0.45, 0.01))

# Kueche auf der Beifahrerseite, Haengeschrank darueber
obj('Kuechenblock', CABINET, chamfer_box(-1.45, 0.30, 0.50, 1.35, 0.40, I))
obj('Arbeitsplatte', WOOD,
    chamfer_box(-1.47, 0.32, 1.35, 1.39, 0.38, I, 0.008))
obj('Spuele', STEEL, chamfer_box(-0.95, -0.60, 1.385, 1.40, 0.52, 0.82,
                                 0.005))
obj('Kochfeld', COOKTOP, chamfer_box(-0.45, -0.05, 1.385, 1.398, 0.50, 0.84,
                                     0.004))
obj('Haengeschrank Kueche', CABINET,
    chamfer_box(-1.45, 0.30, 1.85, 2.20, 0.64, I))

# Fahrerseite: Nasszelle bis zum Dach, davor die Sitzbank (Blick nach
# vorn) mit Haengeschrank darueber, Tisch vor der Bank
obj('Nasszelle', WETROOM,
    chamfer_box(-0.90, 0.00, 0.50, 2.24, -I, -0.12, 0.03))
obj('Sitzbank', FABRIC, chamfer_box(0.05, 0.65, 0.50, 0.95, -I, -0.10, 0.05))
obj('Lehne', FABRIC, chamfer_box(0.05, 0.20, 0.95, 1.55, -I, -0.10, 0.05))
obj('Haengeschrank Sitzbank', CABINET,
    chamfer_box(0.05, 0.65, 1.85, 2.20, -I, -0.64))
obj('Tisch', WOOD, chamfer_box(0.72, 1.18, 1.00, 1.04, -0.85, -0.20, 0.01))
obj('Tischbein', STEEL,
    chamfer_box(0.92, 0.98, 0.50, 1.00, -0.53, -0.47, 0.01))

# Fahrerhaus
for side, (z0, z1) in (('links', (-0.85, -0.25)), ('rechts', (0.25, 0.85))):
    obj(f'Sitz {side}', SEAT,
        chamfer_box(1.25, 1.75, 0.50, 0.98, z0, z1, 0.06))
    obj(f'Sitzlehne {side}', SEAT,
        chamfer_box(1.22, 1.38, 0.95, 1.65, z0 + 0.03, z1 - 0.03, 0.05))
    obj(f'Kopfstuetze {side}', SEAT,
        chamfer_box(1.25, 1.35, 1.68, 1.86, z0 + 0.15, z1 - 0.15, 0.03))
obj('Armaturenbrett', SEAT,
    chamfer_box(2.05, 2.40, 1.05, 1.30, -I, I, 0.06))
obj('Lenkrad', PLASTIC,
    chamfer_box(1.92, 1.97, 1.15, 1.45, -0.70, -0.40, 0.02))

# Unterboden
obj('Grauwassertank', GREY,
    chamfer_box(-0.60, 0.20, 0.22, 0.44, -0.60, 0.30, 0.03))

# ----------------------------------------------------------------------
# GLB schreiben
# ----------------------------------------------------------------------


def node(name, mesh):
    n = {'name': name, 'mesh': mesh}
    if name in NO_HIT:
        n['extras'] = {'noHit': True, 'shell': True}
    return n


def build():
    blob = bytearray()
    views, accessors, meshes, nodes = [], [], [], []

    def add_floats(values, n):
        while len(blob) % 4:
            blob.append(0)
        off = len(blob)
        for v in values:
            blob.extend(struct.pack('<3f', *v))
        views.append({'buffer': 0, 'byteOffset': off,
                      'byteLength': len(blob) - off, 'target': 34962})
        accessors.append({'bufferView': len(views) - 1,
                          'componentType': 5126, 'count': n, 'type': 'VEC3'})
        return len(accessors) - 1

    def add_positions(pts):
        i = add_floats(pts, len(pts))
        accessors[i]['min'] = [min(p[k] for p in pts) for k in range(3)]
        accessors[i]['max'] = [max(p[k] for p in pts) for k in range(3)]
        return i

    tris = 0
    for name, mat, t in OBJECTS:
        pa = add_positions(t.pos)
        na = add_floats(t.nrm, len(t.nrm))
        meshes.append({'name': name, 'primitives': [{
            'attributes': {'POSITION': pa, 'NORMAL': na},
            'material': mat}]})
        nodes.append(node(name, len(meshes) - 1))
        tris += len(t.pos) // 3

    for name, mat, pts in LINES:
        pa = add_positions(pts)
        meshes.append({'name': name, 'primitives': [{
            'attributes': {'POSITION': pa}, 'material': mat, 'mode': 1}]})
        nodes.append(node(name, len(meshes) - 1))

    while len(blob) % 4:
        blob.append(0)

    gltf = {
        'asset': {'version': '2.0',
                  'generator': 'Campertronic tools/make_camper_model.py'},
        'scene': 0,
        'scenes': [{'name': 'Camper', 'nodes': list(range(len(nodes)))}],
        'nodes': nodes,
        'meshes': meshes,
        'materials': MATERIALS,
        'accessors': accessors,
        'bufferViews': views,
        'buffers': [{'byteLength': len(blob)}],
    }
    js = json.dumps(gltf, separators=(',', ':')).encode()
    while len(js) % 4:
        js += b' '
    total = 12 + 8 + len(js) + 8 + len(blob)
    out = bytearray()
    out += struct.pack('<4sII', b'glTF', 2, total)
    out += struct.pack('<I4s', len(js), b'JSON') + js
    out += struct.pack('<I4s', len(blob), b'BIN\x00') + blob
    return bytes(out), tris


if __name__ == '__main__':
    data, tris = build()
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, 'wb') as f:
        f.write(data)
    print(f'{os.path.normpath(OUT)}: {len(data)} Bytes, '
          f'{len(OBJECTS)} Teile, {tris} Dreiecke')
