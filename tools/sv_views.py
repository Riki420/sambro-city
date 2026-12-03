"""Dalle panoramiche reali (panoid, lat, lon) calcola quali edifici OSM si vedono e in che direzione,
raggruppandoli in inquadrature da ~80 gradi. Stampa per ogni inquadratura: yaw e edifici
ordinati da sinistra a destra con offset angolare.

Uso: python tools/sv_views.py tools/panos.txt
"""
import json
import math
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LAT0, LON0 = 44.2165, 11.235
M_LAT = 110540.0
M_LON = 111320.0 * math.cos(math.radians(LAT0))


def local(lat, lon):
    return ((lon - LON0) * M_LON, -(lat - LAT0) * M_LAT)


def main():
    data = json.loads((ROOT / "data" / "osm_raw.json").read_text(encoding="utf-8"))
    blds = []
    for el in data["elements"]:
        tags = el.get("tags", {})
        if el.get("type") == "way" and "building" in tags and "geometry" in el:
            pts = [local(g["lat"], g["lon"]) for g in el["geometry"] if g]
            blds.append((el["id"], pts, tags.get("building"), tags.get("name", "")))
    seen = set(json.loads((ROOT / "data" / "building_overrides.json").read_text(encoding="utf-8")).keys())
    seen = {int(k) for k in seen if k.lstrip('-').isdigit()}
    views = []
    for line in Path(sys.argv[1]).read_text().split():
        pid, ll = line.split("|")
        lat, lon = map(float, ll.split(","))
        x, z = local(lat, lon)
        near = []
        for bid, pts, btype, name in blds:
            # distanza dal bordo piu' vicino e direzione del baricentro
            bx = sum(p[0] for p in pts) / len(pts)
            bz = sum(p[1] for p in pts) / len(pts)
            d = min(math.hypot(p[0] - x, p[1] - z) for p in pts)
            if d < 28.0 and bid not in seen and btype not in ('garage', 'garages', 'shed', 'hut', 'roof', 'carport', 'tech_cab', 'transformer_tower', 'service'):
                bearing = (math.degrees(math.atan2(bx - x, -(bz - z))) + 360.0) % 360.0
                near.append((bearing, bid, round(d), btype, name))
        near.sort()
        groups = []
        for b in near:
            if groups and (b[0] - groups[-1][0][0]) < 70.0:
                groups[-1].append(b)
            else:
                groups.append([b])
        for g in groups:
            seen.update(b[1] for b in g)
            yaw = (g[0][0] + g[-1][0]) / 2.0
            views.append({"panoid": pid, "yaw": round(yaw), "buildings": [
                {"id": b[1], "offset": round(b[0] - yaw), "dist": b[2], "type": b[3], "name": b[4]} for b in g]})
    print(json.dumps(views, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
