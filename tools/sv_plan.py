"""Pianifica il giro su Street View: punti di ripresa lungo le vie del centro e, per ognuno,
gli edifici visibili con direzione (gradi, 0 = nord) e distanza.

Uso: python tools/sv_plan.py [raggio_m]
"""
import json
import math
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LAT0, LON0 = 44.2165, 11.235
CHURCH = (44.21578, 11.23373)
M_LAT = 110540.0
M_LON = 111320.0 * math.cos(math.radians(LAT0))


def local(lat, lon):
    return ((lon - LON0) * M_LON, -(lat - LAT0) * M_LAT)


def main():
    radius = float(sys.argv[1]) if len(sys.argv) > 1 else 170.0
    data = json.loads((ROOT / "data" / "osm_raw.json").read_text(encoding="utf-8"))
    done = set(json.loads((ROOT / "data" / "building_overrides.json").read_text(encoding="utf-8")).keys())
    cx, cz = local(*CHURCH)
    buildings = []
    roads = []
    for el in data["elements"]:
        if el.get("type") != "way" or "geometry" not in el:
            continue
        tags = el.get("tags", {})
        pts = [local(g["lat"], g["lon"]) for g in el["geometry"] if g]
        if "building" in tags:
            bx = sum(p[0] for p in pts) / len(pts)
            bz = sum(p[1] for p in pts) / len(pts)
            if math.hypot(bx - cx, bz - cz) < radius and str(el["id"]) not in done and tags.get("building") not in ("garage", "garages", "shed", "hut", "roof", "carport", "tech_cab", "transformer_tower", "service"):
                buildings.append((el["id"], bx, bz, tags.get("building"), tags.get("name", "")))
        elif tags.get("highway") in ("primary", "secondary", "tertiary", "unclassified", "residential", "pedestrian", "living_street"):
            roads.append((tags.get("name", "?"), pts))

    # punti di ripresa: lungo le strade, ogni ~35 m, entro il raggio
    views = []
    for name, pts in roads:
        acc = 35.0
        for (x1, z1), (x2, z2) in zip(pts, pts[1:]):
            seg = math.hypot(x2 - x1, z2 - z1)
            t = 0.0
            while t < seg:
                if acc >= 35.0:
                    x = x1 + (x2 - x1) * t / seg
                    z = z1 + (z2 - z1) * t / seg
                    if math.hypot(x - cx, z - cz) < radius:
                        views.append((name, x, z))
                    acc = 0.0
                step = min(5.0, seg - t)
                t += step
                acc += step
    out = []
    covered = set()
    for name, x, z in views:
        near = []
        for bid, bx, bz, btype, bname in buildings:
            d = math.hypot(bx - x, bz - z)
            if d < 30.0:
                bearing = (math.degrees(math.atan2(bx - x, -(bz - z))) + 360.0) % 360.0
                near.append((bid, round(bearing), round(d), btype, bname))
        new = [n for n in near if n[0] not in covered]
        if not new:
            continue
        covered.update(n[0] for n in near)
        lat = LAT0 - z / M_LAT
        lon = LON0 + x / M_LON
        out.append({"street": name, "lat": round(lat, 6), "lon": round(lon, 6),
                    "buildings": [{"id": n[0], "bearing": n[1], "dist": n[2], "type": n[3], "name": n[4]} for n in near]})
    print(json.dumps({"radius": radius, "buildings_in_radius": len(buildings),
                      "covered": len(covered), "viewpoints": out}, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
