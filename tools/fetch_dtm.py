"""Scarica il DTM 5x5 m della Regione Emilia-Romagna (WCS, EPSG:7791 = RDN2008 / UTM 32N) per la zona
di gioco e lo ricampiona sulla griglia locale del gioco (metri da LAT0/LON0, x verso est, z verso sud).

Uscita: data/dtm/dtm_local.f32 (float32 little-endian, righe da z minimo a z massimo) + dtm_local.json
Dati: Regione Emilia-Romagna, DTM 5x5 - licenza CC-BY 4.0.

Uso: python tools/fetch_dtm.py [passo_m]
"""
import io
import json
import math
import struct
import sys
import urllib.request
from pathlib import Path

from PIL import Image, ImageFile

ImageFile.LOAD_TRUNCATED_IMAGES = True

ROOT = Path(__file__).resolve().parent.parent
LAT0, LON0 = 44.2165, 11.235
M_LAT = 110540.0
M_LON = 111320.0 * math.cos(math.radians(LAT0))
HALF_X, HALF_Z = 1950.0, 1600.0   # un po' piu' della zona di gioco (1900 x 1550)
WCS = ("https://servizigis.regione.emilia-romagna.it/wcs/dtm5x5?service=WCS&version=1.1.1"
       "&request=GetCoverage&identifier=DTM5X5_RDN32_RMD&format=image/GeoTIFF&store=false")


def latlon_to_utm32(lat, lon):
    """WGS84/ETRF2000 -> UTM fuso 32 (formule di Krueger, precisione sub-metrica)."""
    a = 6378137.0
    f = 1 / 298.257222101
    k0 = 0.9996
    lon0 = math.radians(9.0)
    e2 = f * (2 - f)
    ep2 = e2 / (1 - e2)
    phi = math.radians(lat)
    lam = math.radians(lon)
    n = a / math.sqrt(1 - e2 * math.sin(phi) ** 2)
    t = math.tan(phi) ** 2
    c = ep2 * math.cos(phi) ** 2
    aa = math.cos(phi) * (lam - lon0)
    m = a * ((1 - e2 / 4 - 3 * e2 ** 2 / 64 - 5 * e2 ** 3 / 256) * phi
             - (3 * e2 / 8 + 3 * e2 ** 2 / 32 + 45 * e2 ** 3 / 1024) * math.sin(2 * phi)
             + (15 * e2 ** 2 / 256 + 45 * e2 ** 3 / 1024) * math.sin(4 * phi)
             - (35 * e2 ** 3 / 3072) * math.sin(6 * phi))
    x = k0 * n * (aa + (1 - t + c) * aa ** 3 / 6 + (5 - 18 * t + t * t + 72 * c - 58 * ep2) * aa ** 5 / 120) + 500000.0
    y = k0 * (m + n * math.tan(phi) * (aa * aa / 2 + (5 - t + 9 * c + 4 * c * c) * aa ** 4 / 24
                                       + (61 - 58 * t + t * t + 600 * c - 330 * ep2) * aa ** 6 / 720))
    return x, y


def local_to_latlon(x, z):
    return LAT0 - z / M_LAT, LON0 + x / M_LON


def fetch(e0, n0, e1, n1):
    url = WCS + f"&boundingbox={e0:.1f},{n0:.1f},{e1:.1f},{n1:.1f},urn:ogc:def:crs:EPSG::7791"
    req = urllib.request.Request(url, headers={"User-Agent": "godot-game-mapbuilder/0.1"})
    data = urllib.request.urlopen(req, timeout=180).read()
    i = data.find(b"II*\x00")
    if i < 0:
        i = data.find(b"MM\x00*")
    if i < 0:
        raise SystemExit("risposta senza TIFF: " + data[:300].decode("latin1"))
    img = Image.open(io.BytesIO(data[i:]))
    tags = dict(img.tag_v2)
    scale = tags[33550]
    tie = tags[33922]
    w, h = img.size
    vals = list(img.getdata())
    return {"w": w, "h": h, "vals": vals, "sx": scale[0], "sy": scale[1], "e0": tie[3], "n0": tie[4]}


def main():
    step = float(sys.argv[1]) if len(sys.argv) > 1 else 4.0
    corners = [local_to_latlon(x, z) for x in (-HALF_X, HALF_X) for z in (-HALF_Z, HALF_Z)]
    utm = [latlon_to_utm32(la, lo) for la, lo in corners]
    e0 = min(u[0] for u in utm) - 30
    e1 = max(u[0] for u in utm) + 30
    n0 = min(u[1] for u in utm) - 30
    n1 = max(u[1] for u in utm) + 30
    print(f"area UTM: E {e0:.0f}-{e1:.0f}  N {n0:.0f}-{n1:.0f}  ({(e1-e0)/1000:.1f} x {(n1-n0)/1000:.1f} km)")
    # a tessere da ~1.5 km per non chiedere immagini enormi al server
    tiles = []
    te = 1500.0
    e = e0
    while e < e1:
        n = n0
        while n < n1:
            t = fetch(e, n, min(e + te, e1), min(n + te, n1))
            tiles.append(t)
            print(f"  tessera E{e:.0f} N{n:.0f}: {t['w']}x{t['h']} px, origine ({t['e0']:.1f}, {t['n0']:.1f})")
            n += te
        e += te

    def sample(E, N):
        for t in tiles:
            fx = (E - t["e0"]) / t["sx"] - 0.5
            fy = (t["n0"] - N) / t["sy"] - 0.5
            if 0 <= fx < t["w"] - 1 and 0 <= fy < t["h"] - 1:
                x0, y0 = int(fx), int(fy)
                tx, ty = fx - x0, fy - y0
                v = t["vals"]
                w = t["w"]
                q = [v[y0 * w + x0], v[y0 * w + x0 + 1], v[(y0 + 1) * w + x0], v[(y0 + 1) * w + x0 + 1]]
                if any(c is None or c < -100 or c > 5000 for c in q):
                    return None
                return (q[0] * (1 - tx) + q[1] * tx) * (1 - ty) + (q[2] * (1 - tx) + q[3] * tx) * ty
        return None

    nx = int(2 * HALF_X / step) + 1
    nz = int(2 * HALF_Z / step) + 1
    out_dir = ROOT / "data" / "dtm"
    out_dir.mkdir(parents=True, exist_ok=True)
    missing = 0
    with open(out_dir / "dtm_local.f32", "wb") as f:
        for j in range(nz):
            z = -HALF_Z + j * step
            for i in range(nx):
                x = -HALF_X + i * step
                la, lo = local_to_latlon(x, z)
                E, N = latlon_to_utm32(la, lo)
                hgt = sample(E, N)
                if hgt is None:
                    missing += 1
                    hgt = -9999.0
                f.write(struct.pack("<f", hgt))
    meta = {"x0": -HALF_X, "z0": -HALF_Z, "step": step, "nx": nx, "nz": nz, "nodata": -9999.0,
            "lat0": LAT0, "lon0": LON0,
            "source": "Regione Emilia-Romagna, DTM 5x5 (WCS dtm5x5, EPSG:7791) - CC-BY 4.0"}
    (out_dir / "dtm_local.json").write_text(json.dumps(meta, indent=1))
    print(f"griglia {nx}x{nz} passo {step} m, punti senza dato: {missing}")
    # controllo con le quote di Street View
    ctrl = json.loads((ROOT / "data" / "elevation_control.json").read_text(encoding="utf-8"))
    diffs = []
    for p in ctrl["points"]:
        E, N = latlon_to_utm32(p["lat"], p["lon"])
        hgt = sample(E, N)
        if hgt is not None:
            diffs.append(hgt - p["alt"])
            print(f"  {p['where']:<30} reale {p['alt']:4d}  DTM {hgt:6.1f}  diff {hgt - p['alt']:+5.1f}")
    if diffs:
        mean = sum(diffs) / len(diffs)
        sd = math.sqrt(sum((d - mean) ** 2 for d in diffs) / len(diffs))
        print(f"scarto medio {mean:+.1f} m, deviazione {sd:.1f} m")


if __name__ == "__main__":
    main()
