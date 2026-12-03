"""Disegna sull'ortofoto i contorni degli edifici (giallo, con id) e delle strade (ciano) di OSM.

Uso: python tools/ortho_overlay.py immagine.jpg lon_min lat_min lon_max lat_max uscita.png
"""
import json
import sys
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent


def main():
    img_path, lon0, lat0, lon1, lat1, out = sys.argv[1], *map(float, sys.argv[2:6]), sys.argv[6]
    img = Image.open(img_path).convert("RGB")
    w, h = img.size
    draw = ImageDraw.Draw(img)

    def px(lat, lon):
        return ((lon - lon0) / (lon1 - lon0) * w, (lat1 - lat) / (lat1 - lat0) * h)

    data = json.loads((ROOT / "data" / "osm_raw.json").read_text(encoding="utf-8"))
    for el in data["elements"]:
        if el.get("type") != "way" or "geometry" not in el:
            continue
        tags = el.get("tags", {})
        pts = [px(g["lat"], g["lon"]) for g in el["geometry"] if g]
        if not any(0 <= x <= w and 0 <= y <= h for x, y in pts):
            continue
        if "building" in tags:
            draw.line(pts, fill=(255, 230, 0), width=2)
            cx = sum(p[0] for p in pts) / len(pts)
            cy = sum(p[1] for p in pts) / len(pts)
            draw.text((cx - 20, cy - 5), str(el["id"])[-4:], fill=(255, 255, 255))
        elif tags.get("highway") in ("primary", "secondary", "tertiary", "unclassified", "residential", "service", "living_street", "pedestrian"):
            draw.line(pts, fill=(0, 230, 255), width=2)
    extra = ROOT / "data" / "osm_extra.json"
    if extra.exists():
        for el in json.loads(extra.read_text(encoding="utf-8"))["elements"]:
            pts = [px(g["lat"], g["lon"]) for g in el.get("geometry", []) if g]
            if len(pts) > 2 and any(0 <= x <= w and 0 <= y <= h for x, y in pts):
                draw.line(pts, fill=(255, 0, 255), width=2)
    pois = ROOT / "data" / "pois.json"
    if pois.exists():
        for poi in json.loads(pois.read_text(encoding="utf-8"))["pois"]:
            x, y = px(poi["lat"], poi["lon"])
            draw.ellipse((x - 5, y - 5, x + 5, y + 5), fill=(255, 40, 40))
            draw.text((x + 7, y - 6), poi["name"][:18], fill=(255, 80, 80))
    img.save(out)


if __name__ == "__main__":
    main()
