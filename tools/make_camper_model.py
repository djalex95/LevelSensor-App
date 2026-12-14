#!/usr/bin/env python3
"""Erzeugt das Low-Poly-Modell fuer die 3D-Camper-Ansicht der App.

Ausgabe: assets/camper/camper.glb (glTF 2.0, binaer, ohne Texturen).

Ein Kastenwagen mit Aufstelldach. Die Aussenhaut ist halbdurchsichtig
(alphaMode BLEND) mit dunklen Kanten, damit man den Innenraum sieht: Bett
hinten mit Stauraum (Frischwassertank, Batterie), Kueche mit
Haengeschrank auf der Beifahrerseite, auf der Fahrerseite Nasszelle und
davor die Sitzbank mit Haengeschrank und Tisch, Fahrerhaus, Grauwassertank
unter dem Boden.

Koordinaten in Metern: x = Laenge (Front bei +x), y = Hoehe, z = Breite.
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
# Materialien
# ----------------------------------------------------------------------

MATERIALS = []


def material(name, rgb, alpha=1.0, double=False, rough=0.8):
    m = {
        'name': name,
        'pbrMetallicRoughness': {
            'baseColorFactor': [rgb[0], rgb[1], rgb[2], alpha],
            'metallicFactor': 0.0,
            'roughnessFactor': rough,
        },
    }
    if alpha < 1.0:
        m['alphaMode'] = 'BLEND'
    if double:
        m['doubleSided'] = True
    MATERIALS.append(m)
    return len(MATERIALS) - 1


SHELL = material('Aussenhaut', (0.80, 0.88, 0.96), alpha=0.12, double=True,
                 rough=0.3)
ROOF = material('Aufstelldach', (0.95, 0.95, 0.92), alpha=0.22, double=True)
EDGE = material('Kanten', (0.20, 0.27, 0.35))
TIRE = material('Reifen', (0.12, 0.12, 0.13), rough=0.95)
FLOOR = material('Boden', (0.78, 0.74, 0.66))
WOOD = material('Holz', (0.64, 0.47, 0.31))
MATTRESS = material('Matratze', (0.86, 0.87, 0.92))
CABINET = material('Moebel', (0.93, 0.93, 0.91))
FABRIC = material('Polster', (0.33, 0.44, 0.60))
SEAT = material('Sitze', (0.22, 0.22, 0.25))
WETROOM = material('Nasszelle', (0.66, 0.78, 0.86))
FRESH = material('Frischwasser', (0.20, 0.52, 0.92))
GREY = material('Grauwasser', (0.48, 0.48, 0.44))
BATTERY = material('Batterie', (0.16, 0.16, 0.16))

# ----------------------------------------------------------------------
# Geometrie (flache Schattierung: jede Flaeche eigene Eckpunkte)
# ----------------------------------------------------------------------


def norm(v):
    length = math.sqrt(sum(c * c for c in v)) or 1.0
    return tuple(c / length for c in v)


def sub(a, b):
    return tuple(x - y for x, y in zip(a, b))


def cross(a, b):
    return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2],
            a[0] * b[1] - a[1] * b[0])


class Tris:
    """Dreiecksliste mit Flaechennormalen."""

    def __init__(self):
        self.pos = []
        self.nrm = []

    def tri(self, a, b, c):
        n = norm(cross(sub(b, a), sub(c, a)))
        for p in (a, b, c):
            self.pos.append(p)
            self.nrm.append(n)

    def quad(self, a, b, c, d):
        self.tri(a, b, c)
        self.tri(a, c, d)


def box(x0, x1, y0, y1, z0, z1):
    t = Tris()
    p = [(x, y, z) for x in (x0, x1) for y in (y0, y1) for z in (z0, z1)]
    # Indizes: x*4 + y*2 + z
    faces = [
        (0, 1, 3, 2),  # -x
        (4, 6, 7, 5),  # +x
        (0, 4, 5, 1),  # -y
        (2, 3, 7, 6),  # +y
        (0, 2, 6, 4),  # -z
        (1, 5, 7, 3),  # +z
    ]
    for f in faces:
        t.quad(*(p[i] for i in f))
    return t


def prism(profile, z0, z1):
    """Profil in der xy-Ebene (gegen den Uhrzeigersinn) quer extrudiert."""
    t = Tris()
    cx = sum(p[0] for p in profile) / len(profile)
    cy = sum(p[1] for p in profile) / len(profile)
    n = len(profile)
    for i in range(n):
        a, b = profile[i], profile[(i + 1) % n]
        # Stirnseiten (Faecher um den Schwerpunkt)
        t.tri((cx, cy, z1), (a[0], a[1], z1), (b[0], b[1], z1))
        t.tri((cx, cy, z0), (b[0], b[1], z0), (a[0], a[1], z0))
        # Mantel
        t.quad((a[0], a[1], z0), (b[0], b[1], z0), (b[0], b[1], z1),
               (a[0], a[1], z1))
    return t


def prism_edges(profile, z0, z1):
    lines = []
    n = len(profile)
    for i in range(n):
        a, b = profile[i], profile[(i + 1) % n]
        for z in (z0, z1):
            lines += [(a[0], a[1], z), (b[0], b[1], z)]
        lines += [(a[0], a[1], z0), (a[0], a[1], z1)]
    return lines


def wheel(cx, cy, z0, z1, r=0.36, seg=14):
    t = Tris()
    ring = [(cx + r * math.cos(2 * math.pi * i / seg),
             cy + r * math.sin(2 * math.pi * i / seg)) for i in range(seg)]
    for i in range(seg):
        a, b = ring[i], ring[(i + 1) % seg]
        t.tri((cx, cy, z1), (a[0], a[1], z1), (b[0], b[1], z1))
        t.tri((cx, cy, z0), (b[0], b[1], z0), (a[0], a[1], z0))
        t.quad((a[0], a[1], z0), (b[0], b[1], z0), (b[0], b[1], z1),
               (a[0], a[1], z1))
    return t


# ----------------------------------------------------------------------
# Szene
# ----------------------------------------------------------------------

W = 1.0  # halbe Breite der Karosserie

BODY = [(-2.70, 0.45), (2.55, 0.45), (2.75, 0.60), (2.78, 1.15),
        (2.35, 1.35), (1.80, 2.20), (1.55, 2.28), (-2.60, 2.30),
        (-2.72, 2.15)]
POPTOP = [(-1.60, 2.30), (1.30, 2.285), (1.30, 2.45), (-1.60, 2.72)]
PW = 0.92  # halbe Breite des Aufstelldachs

# Teile, die Antippen durchlassen (Aussenhaut): model-viewer ueberspringt
# beim Treffertest Objekte mit userData.noHit, und der glTF-Loader legt
# die "extras" eines Knotens dort ab. So landet eine Markierung im
# Innenraum statt auf der durchsichtigen Wand davor.
NO_HIT = {'Karosserie', 'Aufstelldach', 'Karosserie-Kanten'}

OBJECTS = []  # (Name, Material, Tris)
LINES = []  # (Name, Material, [Punkte paarweise])


def add(name, mat, tris):
    OBJECTS.append((name, mat, tris))


add('Karosserie', SHELL, prism(BODY, -W, W))
add('Aufstelldach', ROOF, prism(POPTOP, -PW, PW))
LINES.append(('Karosserie-Kanten', EDGE,
              prism_edges(BODY, -W, W) + prism_edges(POPTOP, -PW, PW)))

for name, x in (('Rad vorne', 1.85), ('Rad hinten', -1.65)):
    for side, z in (('links', -W + 0.02), ('rechts', W - 0.27)):
        add(f'{name} {side}', TIRE, wheel(x, 0.36, z, z + 0.25))

I = W - 0.05  # Innenwand
add('Boden', FLOOR, box(-2.65, 2.0, 0.45, 0.50, -I, I))

# Heck: Bett ueber dem Stauraum
add('Bett', WOOD, box(-2.65, -1.55, 0.95, 1.05, -I, I))
add('Matratze', MATTRESS, box(-2.62, -1.58, 1.05, 1.22, -I + 0.02, I - 0.02))
add('Frischwassertank', FRESH, box(-2.50, -1.90, 0.50, 0.90, 0.10, 0.88))
add('Batterie', BATTERY, box(-2.50, -2.10, 0.50, 0.76, -0.88, -0.45))

# Seiten: Blick nach vorn (+x), oben +y -> rechts = +z (Beifahrerseite,
# Schiebetuer), links = -z (Fahrerseite).

# Kueche auf der Beifahrerseite, Haengeschrank darueber
add('Kuechenblock', CABINET, box(-1.45, 0.30, 0.50, 1.35, 0.40, I))
add('Arbeitsplatte', WOOD, box(-1.47, 0.32, 1.35, 1.39, 0.38, I))
add('Haengeschrank Kueche', CABINET, box(-1.45, 0.30, 1.85, 2.22, 0.64, I))

# Fahrerseite: Nasszelle bis zum Dach, davor die Sitzbank (Blick nach
# vorn) mit Haengeschrank darueber, Tisch vor der Bank
add('Nasszelle', WETROOM, box(-0.90, 0.00, 0.50, 2.26, -I, -0.12))
add('Sitzbank', FABRIC, box(0.05, 0.65, 0.50, 0.95, -I, -0.10))
add('Lehne', FABRIC, box(0.05, 0.18, 0.95, 1.55, -I, -0.10))
add('Haengeschrank Sitzbank', CABINET, box(0.05, 0.65, 1.85, 2.22, -I, -0.64))
add('Tisch', WOOD, box(0.72, 1.18, 1.00, 1.05, -0.85, -0.20))
add('Tischbein', CABINET, box(0.90, 1.00, 0.50, 1.00, -0.55, -0.45))

# Fahrerhaus
for side, (z0, z1) in (('links', (-0.85, -0.25)), ('rechts', (0.25, 0.85))):
    add(f'Sitz {side}', SEAT, box(1.25, 1.75, 0.50, 1.00, z0, z1))
    add(f'Sitzlehne {side}', SEAT, box(1.25, 1.37, 1.00, 1.70, z0, z1))
add('Armaturenbrett', SEAT, box(2.05, 2.40, 1.05, 1.30, -I, I))

# Unterboden
add('Grauwassertank', GREY, box(-0.60, 0.20, 0.22, 0.44, -0.60, 0.30))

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
        acc = {'bufferView': len(views) - 1, 'componentType': 5126,
               'count': n, 'type': 'VEC3'}
        accessors.append(acc)
        return len(accessors) - 1

    def add_positions(pts):
        i = add_floats(pts, len(pts))
        accessors[i]['min'] = [min(p[k] for p in pts) for k in range(3)]
        accessors[i]['max'] = [max(p[k] for p in pts) for k in range(3)]
        return i

    for name, mat, t in OBJECTS:
        pa = add_positions(t.pos)
        na = add_floats(t.nrm, len(t.nrm))
        meshes.append({'name': name, 'primitives': [{
            'attributes': {'POSITION': pa, 'NORMAL': na},
            'material': mat}]})
        nodes.append(node(name, len(meshes) - 1))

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
    return bytes(out)


if __name__ == '__main__':
    data = build()
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, 'wb') as f:
        f.write(data)
    print(f'{os.path.normpath(OUT)}: {len(data)} Bytes, '
          f'{len(OBJECTS)} Teile')
