"""Estrae il GeoTIFF da una risposta WCS multipart e ne stampa dimensioni e statistiche.
Con --raw salva le quote come float32 little-endian (righe da nord a sud) + un .json con l'intestazione.

Uso: python tools/wcs_tiff.py risposta.bin [uscita_senza_estensione]
"""
import json
import struct
import sys
from pathlib import Path

from PIL import Image


def extract_tiff(data: bytes) -> bytes:
    for magic in (b"II*\x00", b"MM\x00*"):
        i = data.find(magic)
        if i >= 0:
            end = data.find(b"\r\n--wcs", i)
            if end < 0:
                end = data.find(b"\n--wcs", i)
            return data[i:end if end > 0 else len(data)]
    raise SystemExit("nessun TIFF nella risposta")


def main():
    src = Path(sys.argv[1])
    tif = extract_tiff(src.read_bytes())
    tif_path = src.with_suffix(".tif")
    tif_path.write_bytes(tif)
    img = Image.open(tif_path)
    tags = {k: v for k, v in img.tag_v2.items()} if hasattr(img, "tag_v2") else {}
    w, h = img.size
    vals = list(img.getdata())
    good = [v for v in vals if v is not None and -100 < v < 5000]
    print(f"mode={img.mode} size={w}x{h} validi={len(good)}/{len(vals)} min={min(good) if good else None} max={max(good) if good else None}")
    scale = tags.get(33550)   # ModelPixelScale
    tie = tags.get(33922)     # ModelTiepoint
    print("pixel scale:", scale, "tiepoint:", tie)
    if len(sys.argv) > 2:
        out = Path(sys.argv[2])
        nodata = -9999.0
        with open(out.with_suffix(".f32"), "wb") as f:
            for v in vals:
                f.write(struct.pack("<f", float(v) if (v is not None and -100 < v < 5000) else nodata))
        meta = {"width": w, "height": h, "pixel_scale": list(scale) if scale else None,
                "tiepoint": list(tie) if tie else None, "nodata": nodata,
                "source": "Regione Emilia-Romagna, DTM 5x5 (WCS servizigis.regione.emilia-romagna.it/wcs/dtm5x5), CC-BY 4.0"}
        out.with_suffix(".json").write_text(json.dumps(meta, indent=1))
        print("salvato", out.with_suffix(".f32"))


if __name__ == "__main__":
    main()
