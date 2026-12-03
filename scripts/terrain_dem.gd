extends RefCounted
## Modello altimetrico da tessere "Terrarium" (AWS Terrain Tiles, zoom 14).
## Altezza = R*256 + G + B/256 - 32768 (metri sul livello del mare).

const ZOOM := 14
const TILE := 256

var ok := false
var tx0 := 0
var ty0 := 0
var w := 0  # pixel totali in orizzontale
var h := 0  # pixel totali in verticale
var dem := PackedFloat32Array()


func load_dir(dir: String) -> bool:
	var tiles: Array = []
	var xs: Array[int] = []
	var ys: Array[int] = []
	for f in DirAccess.get_files_at(dir):
		if not f.ends_with(".png"):
			continue
		var parts := f.get_basename().split("_")
		if parts.size() != 3 or int(parts[0]) != ZOOM:
			continue
		tiles.append([f, int(parts[1]), int(parts[2])])
		xs.append(int(parts[1]))
		ys.append(int(parts[2]))
	if tiles.is_empty():
		push_warning("Nessuna tessera altimetrica in %s: terreno piatto." % dir)
		return false
	tx0 = xs.min()
	ty0 = ys.min()
	w = (xs.max() - tx0 + 1) * TILE
	h = (ys.max() - ty0 + 1) * TILE
	dem.resize(w * h)
	for t in tiles:
		var img := Image.load_from_file(dir.path_join(t[0]))
		if img == null:
			continue
		img.convert(Image.FORMAT_RGB8)
		var data := img.get_data()
		var ox: int = (t[1] - tx0) * TILE
		var oy: int = (t[2] - ty0) * TILE
		for py in TILE:
			var row := (oy + py) * w + ox
			var src := py * TILE * 3
			for px in TILE:
				var i := src + px * 3
				dem[row + px] = data[i] * 256.0 + data[i + 1] + data[i + 2] / 256.0 - 32768.0
	ok = true
	return true


## Coordinata pixel (continua) di una longitudine.
func px_of_lon(lon: float) -> float:
	return (lon + 180.0) / 360.0 * TILE * pow(2.0, ZOOM) - tx0 * TILE


## Coordinata pixel (continua) di una latitudine.
func py_of_lat(lat: float) -> float:
	var r := deg_to_rad(lat)
	return (1.0 - log(tan(r) + 1.0 / cos(r)) / PI) / 2.0 * TILE * pow(2.0, ZOOM) - ty0 * TILE


func lon_of_px(px: float) -> float:
	return (px + tx0 * TILE) / (TILE * pow(2.0, ZOOM)) * 360.0 - 180.0


func lat_of_py(py: float) -> float:
	var n := PI - TAU * (py + ty0 * TILE) / (TILE * pow(2.0, ZOOM))
	return rad_to_deg(atan(sinh(n)))


## Altezza bilineare dato un punto in coordinate pixel (centro pixel = +0.5).
func sample_px(px: float, py: float) -> float:
	if not ok:
		return 0.0
	var fx := clampf(px - 0.5, 0.0, w - 1.001)
	var fy := clampf(py - 0.5, 0.0, h - 1.001)
	var x0 := int(fx)
	var y0 := int(fy)
	var tx := fx - x0
	var ty := fy - y0
	var k := y0 * w + x0
	var a := lerpf(dem[k], dem[k + 1], tx)
	var b := lerpf(dem[k + w], dem[k + w + 1], tx)
	return lerpf(a, b, ty)


func height(lat: float, lon: float) -> float:
	return sample_px(px_of_lon(lon), py_of_lat(lat))
