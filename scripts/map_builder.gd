extends Node3D
## Costruisce il mondo 3D low-poly di San Benedetto Val di Sambro:
## - terreno dalle quote reali (AWS Terrain Tiles / Terrarium)
## - strade, edifici, boschi e acqua da OpenStreetMap (© OpenStreetMap contributors, ODbL)
## Lo stile degli edifici riprende quello del paese: intonaci ocra/arancio/salmone,
## persiane marroni, zoccolo in pietra, balconi in ferro, negozi al piano terra.

const TerrainDEM := preload("res://scripts/terrain_dem.gd")
const RoadBuilder := preload("res://scripts/road_builder.gd")
const TreeModel := preload("res://scripts/tree_model.gd")
const EXTRA_DATA := "res://data/osm_extra.json"

const LAT0 := 44.2165
const LON0 := 11.235
const M_PER_DEG_LAT := 110540.0

## Zona di gioco dettagliata (metri rispetto al centro) e passo della griglia del terreno.
const PLAY_HALF := Vector2(1900, 1550)
const GRID := 4.0
const OUTER_GRID := 32.0

const ROAD_WIDTHS := {
	"motorway": 12.0, "trunk": 10.0, "primary": 9.0, "secondary": 8.0, "tertiary": 7.0,
	"motorway_link": 7.0, "trunk_link": 7.0, "primary_link": 7.0, "secondary_link": 6.5,
	"tertiary_link": 6.0, "unclassified": 5.5, "residential": 5.5, "living_street": 4.5,
	"service": 3.8, "road": 5.0, "track": 3.0, "pedestrian": 4.0, "footway": 1.8,
	"path": 1.5, "steps": 1.8, "cycleway": 2.0, "bridleway": 1.5,
}
const DRIVABLE := [
	"motorway", "trunk", "primary", "secondary", "tertiary", "motorway_link", "trunk_link",
	"primary_link", "secondary_link", "tertiary_link", "unclassified", "residential",
	"living_street", "service", "road",
]
const MAJOR := ["motorway", "trunk", "primary", "secondary", "motorway_link", "trunk_link", "primary_link"]

## Palette presa dalle facciate del paese.
const WALL_COLORS := [
	Color(0.87, 0.70, 0.36), Color(0.88, 0.74, 0.42), Color(0.80, 0.46, 0.30),
	Color(0.86, 0.58, 0.44), Color(0.90, 0.82, 0.64), Color(0.90, 0.67, 0.48),
	Color(0.84, 0.52, 0.36), Color(0.72, 0.68, 0.60),
]
const SANDSTONE := Color(0.76, 0.66, 0.50)
const PLINTH := Color(0.55, 0.53, 0.50)
const ROOF_COLOR := Color(0.62, 0.32, 0.22)
const ROOF_COLOR_DARK := Color(0.48, 0.27, 0.20)
const FLAT_ROOF := Color(0.45, 0.43, 0.41)
const GLASS := Color(0.26, 0.32, 0.38)  # vetro: abbastanza chiaro da non sembrare un buco
const SHOP_GLASS := Color(0.34, 0.42, 0.47)
const SHOP_FRAME := Color(0.22, 0.22, 0.23)
const SHUTTER_BROWN := Color(0.38, 0.23, 0.14)
const SHUTTER_GREEN := Color(0.22, 0.38, 0.24)
const RAILING := Color(0.15, 0.15, 0.16)
const AWNINGS := [Color(0.70, 0.12, 0.10), Color(0.15, 0.35, 0.22), Color(0.80, 0.55, 0.20)]

const GRASS := Color(0.45, 0.58, 0.29)
const MEADOW := Color(0.55, 0.64, 0.32)
const FOREST_FLOOR := Color(0.24, 0.36, 0.17)
const TOWN_GROUND := Color(0.45, 0.55, 0.31)  # giardini del paese: verde, non grigio slavato
const ROCK := Color(0.50, 0.46, 0.38)
const WATER := Color(0.25, 0.42, 0.55)

const SMALL_BUILDINGS := ["garage", "garages", "shed", "hut", "roof", "carport", "tech_cab",
		"service", "pavilion", "grandstand"]

var m_per_deg_lon := 111320.0 * cos(deg_to_rad(LAT0))

## Strade percorribili in auto: Array di {points: PackedVector3Array (fitta, con quota), width, type}
var drive_roads: Array = []
var spawn_point := Vector3.ZERO
var building_count := 0

# Griglia del terreno
var gx0 := 0.0
var gz0 := 0.0
var gnx := 2
var gnz := 2
var H := PackedFloat32Array()
var H_raw := PackedFloat32Array()  # quote originali, prima di spianare le strade
var base_alt := 0.0  # quota (m s.l.m.) corrispondente a y = 0

var _dem: RefCounted
var _dtm := PackedFloat32Array()
var _dtm_meta := {}
var _dtm_offset := 0.0  # differenza media DTM regionale - modello Terrarium
var _rng := RandomNumberGenerator.new()
var _noise := FastNoiseLite.new()
var _occupied := {}
var _road_cells := {}
var _town_cells := {}
var _junction_cells := {}
var bell_tower := Vector3.INF  # campanile: da qui suonano le campane
var medical_point := Vector2(INF, INF)  # poliambulatorio (tipo "medico"): qui si ricompare dopo il ricovero
var police_station := Vector2(INF, INF)  # stazione dei Carabinieri (da data/pois.json, tipo "carabinieri")
var sidewalk_paths: Array = []  # percorsi dei pedoni: PackedVector3Array lungo il centro dei marciapiedi
var terrain_kind := PackedByteArray()  # per nodo: 0 prato, 1 bosco, 2 paese, 3 campi, 4 acqua
var terrain_colors := PackedColorArray()
var terrain_noise_tex: Texture2D  # stesso rumore del terreno, per intonare l'erba 3D  # per nodo: colore del terreno (a = 1 natura, 0 pavimentato)
var _road_edge_d := PackedFloat32Array()  # per nodo: distanza dal bordo carreggiata piu' vicino
var _pois_by_building := {}  # id edificio -> Array di {name, kind, p}
var _bldg_cells := {}  # celle da 1 m occupate da edifici
var _overrides := {}  # schede edifici da Street View (id OSM -> Dictionary)
var _plaza_centers := PackedVector2Array()
var _square_spec := {}  # primo vertice della piazza -> scheda da data/squares.json
var _square_polys: Array = []  # [Rect2 allargato, poligono] delle piazze
var _extra_trees: Array[Transform3D] = []  # tigli della piazza
var _sign_spans := {}  # facciata -> tratti gia' occupati da insegne
var _sport_centers: Array[Vector2] = []  # baricentri dei campi (per girare le tribune)
var _no_tree_polys: Array = []  # campi sportivi e parcheggi (niente alberi sopra)
var _name_cells := {}  # cella -> Array di [punto, nome via]
const CELL := 8.0


func geo_to_local(lat: float, lon: float) -> Vector2:
	return Vector2((lon - LON0) * m_per_deg_lon, -(lat - LAT0) * M_PER_DEG_LAT)


func local_to_lat(z: float) -> float:
	return LAT0 - z / M_PER_DEG_LAT


func local_to_lon(x: float) -> float:
	return LON0 + x / m_per_deg_lon


## Quota del terreno (dopo lo spianamento delle strade) in coordinate locali.
## Interpola sugli stessi triangoli della mesh.
func height_at(x: float, z: float) -> float:
	return _interp(H, x, z)


## Quota esatta della mesh del terreno (stessa divisione in triangoli della mesh, non bilineare):
## serve per appoggiare il terreno di dettaglio senza fessure.
func mesh_height_at(x: float, z: float) -> float:
	var fx := (x - gx0) / GRID
	var fz := (z - gz0) / GRID
	var i := clampi(floori(fx), 0, gnx - 2)
	var j := clampi(floori(fz), 0, gnz - 2)
	var tx := clampf(fx - i, 0.0, 1.0)
	var tz := clampf(fz - j, 0.0, 1.0)
	var k := j * gnx + i
	var h00 := H[k]
	var h10 := H[k + 1]
	var h01 := H[k + gnx]
	var h11 := H[k + gnx + 1]
	if tx >= tz:
		return h00 + tx * (h10 - h00) + tz * (h11 - h10)
	return h00 + tz * (h01 - h00) + tx * (h11 - h01)


## Terreno di dettaglio (scarpate dietro i muri di sostegno): stesso shader del terreno.
func commit_terrain_st(st: SurfaceTool, node_name: String) -> void:
	st.index()
	st.generate_normals()  # normali morbide, come il terreno
	var mesh := st.commit()
	if mesh.get_surface_count() == 0:
		return
	mesh.surface_set_material(0, _terrain_material())
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = mesh
	add_child(mi)


## Celle (4 m) coperte dal terreno di dettaglio: niente alberi li' (resterebbero sepolti).
var _overlay_cells := {}
var wall_spots: Array = []  # [cima del muro, verso la strada, altezza] per prove e telecamere


func mark_overlay(p: Vector2) -> void:
	_overlay_cells[Vector2i(floori(p.x / GRID), floori(p.y / GRID))] = true


func is_overlay(p: Vector2) -> bool:
	return _overlay_cells.has(Vector2i(floori(p.x / GRID), floori(p.y / GRID)))


## Quota originale del terreno (prima dello spianamento sotto le strade).
func raw_height_at(x: float, z: float) -> float:
	return _interp(H_raw if H_raw.size() == H.size() else H, x, z)


func is_town(p: Vector2) -> bool:
	return _town_cells.has(Vector2i(floori(p.x / CELL), floori(p.y / CELL)))


## Nome della via piu' vicina (entro 18 m), oppure "".
func street_name_at(p: Vector3) -> String:
	var q := Vector2(p.x, p.z)
	var c := Vector2i(floori(q.x / CELL), floori(q.y / CELL))
	var best := 18.0 * 18.0
	var out := ""
	for dx in range(-2, 3):
		for dy in range(-2, 3):
			var key := c + Vector2i(dx, dy)
			if not _name_cells.has(key):
				continue
			for e in _name_cells[key]:
				var d: float = q.distance_squared_to(e[0])
				if d < best:
					best = d
					out = e[1]
	return out


func _load_pois(buildings: Array) -> void:
	if not FileAccess.file_exists("res://data/pois.json"):
		return
	var data = JSON.parse_string(FileAccess.get_file_as_string("res://data/pois.json"))
	if not data is Dictionary:
		return
	for poi in data.get("pois", []):
		var p := geo_to_local(poi["lat"], poi["lon"])
		if poi.get("kind", "") == "carabinieri":
			police_station = p
		elif poi.get("kind", "") == "medico":
			medical_point = p
		var best_id := 0
		var best_d := 15.0
		for b in buildings:
			var poly := _clean_poly(b[0])
			if poly.size() < 3:
				continue
			var d := 0.0 if Geometry2D.is_point_in_polygon(p, poly) else _dist_to_poly(p, poly)
			if d < best_d:
				best_d = d
				best_id = b[2]
		if best_id != 0:
			if not _pois_by_building.has(best_id):
				_pois_by_building[best_id] = []
			var entry: Dictionary = poi.duplicate()
			entry["p"] = p
			_pois_by_building[best_id].append(entry)


func building_at(p: Vector2) -> bool:
	return _bldg_cells.has(Vector2i(floori(p.x), floori(p.y)))


func near_junction(p: Vector2) -> bool:
	return _junction_cells.has(Vector2i(floori(p.x / CELL), floori(p.y / CELL)))


func new_st() -> SurfaceTool:
	return _new_st()


func commit_st(st: SurfaceTool, shadows: bool, node_name: String) -> void:
	_commit(st, shadows, node_name)


func _interp(arr: PackedFloat32Array, x: float, z: float) -> float:
	var fx := (x - gx0) / GRID
	var fz := (z - gz0) / GRID
	var i := clampi(floori(fx), 0, gnx - 2)
	var j := clampi(floori(fz), 0, gnz - 2)
	var tx := clampf(fx - i, 0.0, 1.0)
	var tz := clampf(fz - j, 0.0, 1.0)
	var k := j * gnx + i
	var h00 := arr[k]
	var h10 := arr[k + 1]
	var h01 := arr[k + gnx]
	var h11 := arr[k + gnx + 1]
	if tx >= tz:
		return h00 + (h10 - h00) * tx + (h11 - h10) * tz
	return h00 + (h01 - h00) * tz + (h11 - h01) * tx


func _mark(p: Vector2, radius: int, dict: Dictionary) -> void:
	var c := Vector2i(floori(p.x / CELL), floori(p.y / CELL))
	for dx in range(-radius, radius + 1):
		for dy in range(-radius, radius + 1):
			dict[c + Vector2i(dx, dy)] = true


func _is_occupied(p: Vector2) -> bool:
	return _occupied.has(Vector2i(floori(p.x / CELL), floori(p.y / CELL)))


# ====================================================================== build

## Avanzamento della generazione: frazione 0..1 e descrizione della fase (per la schermata di caricamento).
signal progress(frac: float, label: String)

var _t_step := 0
var _step_label := ""


## Segnala la fase successiva e lascia disegnare un fotogramma (sul web c'e' un solo thread:
## senza questa pausa la pagina resterebbe bloccata fino alla fine).
func _step(frac: float, label: String) -> void:
	var now := Time.get_ticks_msec()
	if _step_label != "":
		print("  %-34s %6d ms" % [_step_label, now - _t_step])
	_t_step = now
	_step_label = label
	progress.emit(frac, label)
	await get_tree().process_frame


func build(path: String) -> void:
	var t0 := Time.get_ticks_msec()
	await _step(0.0, "Leggo i dati della mappa")
	_rng.seed = 1234
	_noise.seed = 7
	_noise.frequency = 0.004

	var elements: Array = []
	if FileAccess.file_exists(path):
		var data = JSON.parse_string(FileAccess.get_file_as_string(path))
		if data is Dictionary and data.has("elements"):
			elements = data["elements"]
	if elements.is_empty():
		push_warning("Dati mappa non trovati in %s." % path)

	if FileAccess.file_exists("res://data/building_overrides.json"):
		var ovd = JSON.parse_string(FileAccess.get_file_as_string("res://data/building_overrides.json"))
		if ovd is Dictionary:
			_overrides = ovd

	await _step(0.04, "Carico le quote del terreno")
	_dem = TerrainDEM.new()
	_dem.load_dir("res://data/terrain")
	_setup_grid()

	# --- smistamento elementi OSM
	var roads: Array = []
	var buildings: Array = []
	var areas: Array = []  # [pts, kind]
	var waterways: Array = []
	for el in elements:
		if el.get("type") != "way" or not el.has("geometry"):
			continue
		var tags: Dictionary = el.get("tags", {})
		var pts := PackedVector2Array()
		for g in el["geometry"]:
			if g != null:
				pts.append(geo_to_local(g["lat"], g["lon"]))
		if pts.size() < 2:
			continue
		if tags.has("building"):
			# opere interrate (es. il parcheggio sotto la piazza): non si vedono in superficie
			if String(tags.get("level", "0")).to_float() < 0.0 or String(tags.get("layer", "0")).to_float() < 0.0 \
					or tags.get("location", "") == "underground":
				continue
			buildings.append([pts, tags, int(el.get("id", 0))])
		elif tags.has("highway"):
			var hw: String = tags["highway"]
			if ROAD_WIDTHS.has(hw) and tags.get("tunnel", "no") == "no":
				roads.append({"pts": pts, "type": hw, "w": ROAD_WIDTHS[hw], "name": String(tags.get("name", ""))})
		elif tags.has("waterway"):
			if tags.get("tunnel", "no") == "no" and tags.get("waterway") in ["river", "stream", "canal", "ditch"]:
				var ww: float = {"river": 8.0, "stream": 3.0, "canal": 3.0, "ditch": 1.5}.get(tags["waterway"], 2.0)
				waterways.append([pts, ww])
		elif tags.get("natural") in ["wood", "scrub"] or tags.get("landuse") == "forest":
			areas.append([pts, "forest"])
		elif tags.get("natural") == "water":
			areas.append([pts, "water"])
		elif tags.has("landuse"):
			var lu: String = tags["landuse"]
			if lu in ["residential", "commercial", "retail", "industrial", "railway", "construction"]:
				areas.append([pts, "town"])
			elif lu in ["farmland", "meadow", "grass", "orchard", "vineyard", "farmyard"]:
				areas.append([pts, "meadow"])

	# --- edifici mancanti in OSM, ricalcati dall'ortofoto
	if FileAccess.file_exists("res://data/buildings_extra.json"):
		var bx = JSON.parse_string(FileAccess.get_file_as_string("res://data/buildings_extra.json"))
		if bx is Dictionary:
			for eb in bx.get("buildings", []):
				var bpts := PackedVector2Array()
				for c in eb["coords"]:
					bpts.append(geo_to_local(c[0], c[1]))
				bpts.append(bpts[0])
				buildings.append([bpts, eb["tags"], int(eb["id"])])

	# --- punti d'interesse (bar, negozi, banche...): assegnati all'edificio che li contiene
	await _step(0.10, "Sistemo negozi e punti d'interesse")
	_load_pois(buildings)

	# --- piazze, parcheggi, campi sportivi, parchi (file a parte)
	var plazas: Array = []
	var square_specs := {}
	if FileAccess.file_exists("res://data/squares.json"):
		var sq = JSON.parse_string(FileAccess.get_file_as_string("res://data/squares.json"))
		if sq is Dictionary:
			square_specs = sq
	for extra_path in [EXTRA_DATA, "res://data/areas_extra.json"]:  # OSM + aree aggiunte a mano
		if not FileAccess.file_exists(extra_path):
			continue
		var extra = JSON.parse_string(FileAccess.get_file_as_string(extra_path))
		if extra is Dictionary:
			for el in extra.get("elements", []):
				if el.get("type") != "way" or not el.has("geometry"):
					continue
				var tg: Dictionary = el.get("tags", {})
				var pp := PackedVector2Array()
				for g in el["geometry"]:
					if g != null:
						pp.append(geo_to_local(g["lat"], g["lon"]))
				var kind := ""
				if tg.get("place") == "square" or tg.get("highway") == "pedestrian":
					kind = "square"
				elif tg.get("amenity") == "parking":
					kind = "parking"
				elif tg.get("leisure") == "pitch":
					match String(tg.get("sport", "")):
						"basketball": kind = "basket"
						"multi": kind = "court"
						"skateboard": kind = "skate"
						_: kind = "pitch"
				elif tg.get("leisure") in ["park", "playground"]:
					kind = "park"
				if kind != "" and pp.size() >= 4:
					plazas.append([pp, kind])
					if kind == "square" and square_specs.has(str(int(el.get("id", 0)))):
						_square_spec[_clean_poly(pp)[0]] = (square_specs[str(int(el.get("id", 0)))] as Dictionary).duplicate()

	await _step(0.14, "Misuro gli edifici")
	# --- impronta degli edifici su griglia da 1 m (le strade non devono entrarci)
	for b in buildings:
		var bp := _clean_poly(b[0])
		if bp.size() < 3:
			continue
		var rect := Rect2(bp[0], Vector2.ZERO)
		for q in bp:
			rect = rect.expand(q)
		for cz in range(floori(rect.position.y), ceili(rect.end.y)):
			for cx in range(floori(rect.position.x), ceili(rect.end.x)):
				if Geometry2D.is_point_in_polygon(Vector2(cx + 0.5, cz + 0.5), bp):
					_bldg_cells[Vector2i(cx, cz)] = true

	# --- centri approssimati degli edifici: servono per capire cosa e' "paese"
	var centroids := PackedVector2Array()
	for b in buildings:
		var c := Vector2.ZERO
		for p in b[0]:
			c += p
		c /= b[0].size()
		centroids.append(c)
		_mark(c, 3, _town_cells)

	# --- strade: polilinee fitte con quota liscia, poi spianamento del terreno
	await _step(0.20, "Traccio le strade")
	_prepare_roads(roads)
	H_raw = H.duplicate()
	await _step(0.28, "Spiano il terreno sotto le strade")
	_flatten_under_roads(roads)
	_level_plazas(plazas)
	_carve_waterways(waterways)

	# --- punto di partenza: nodo stradale con piu' case entro 70 m
	var best := -1
	for r in drive_roads:
		if r["type"] == "service":
			continue
		var pts3: PackedVector3Array = r["points"]
		for k in range(0, pts3.size(), 3):
			var p := pts3[k]
			var cnt := 0
			for c in centroids:
				if Vector2(p.x, p.z).distance_squared_to(c) < 4900.0:
					cnt += 1
			if cnt > best:
				best = cnt
				spawn_point = p

	# --- terreno
	await _step(0.36, "Modello colline e prati")
	var forest := _build_terrain(areas)
	_build_outer_terrain()

	# --- strade (marciapiedi, segnaletica, lampioni, guardrail) e acqua
	await _step(0.46, "Asfalto, marciapiedi e lampioni")
	RoadBuilder.new(self).build(roads)
	await _step(0.62, "Piazze, parcheggi e torrenti")
	_build_plazas(plazas)
	_build_water(waterways)

	# --- edifici
	await _step(0.68, "Costruisco le case")
	_build_buildings(buildings)
	await _step(0.84, "Panchine, cassonetti e fontanelle")
	# --- arredo stradale (cassonetti, fontanelle, panchine, distributore, fermate, bacheche)
	load("res://scripts/street_furniture.gd").new(self).build()

	# --- alberi
	await _step(0.90, "Pianto gli alberi")
	_build_trees(forest)
	_limit_small_props(self)
	await _step(0.97, "Faccio crescere l'erba")
	add_grass()
	await _step(1.0, "")
	print("Mondo generato in %d ms (base %.0f m s.l.m.)" % [Time.get_ticks_msec() - t0, base_alt])


# ====================================================================== cache
## Il mondo generato viene salvato in user:// (sul web: nel browser, IndexedDB) come scena Godot,
## insieme ai dati che servono a traffico, pedoni e carabinieri. Le volte successive si carica
## in pochi secondi invece di rigenerarlo.

## Aumentare quando cambia il modo di generare il mondo: la cache vecchia viene scartata.
const WORLD_VERSION := 3
const CACHE_SCENE := "user://mappa_cache.scn"
const CACHE_KEY := "user://mappa_cache.key"
const _CACHE_SCRIPTS := ["map_builder", "road_builder", "street_furniture", "tree_model", "terrain_dem", "grass_field"]


func add_grass() -> void:
	# erba in 3D attorno alla telecamera (scripts/grass_field.gd): non va in cache, si ricrea
	var grass = load("res://scripts/grass_field.gd").new()
	add_child(grass)
	grass.setup(self)


## Impronta dei dati e del codice che generano il mondo: se cambia qualcosa, la cache non vale piu'.
static func cache_key(map_path: String) -> String:
	var parts: Array = [str(WORLD_VERSION), str(Engine.get_version_info().get("string", ""))]
	var files: Array = [map_path]
	for dir in ["res://data", "res://data/terrain", "res://data/dtm"]:
		for f in DirAccess.get_files_at(dir):
			if f.get_extension() in ["json", "png", "f32"]:
				files.append(dir.path_join(f))
	for sc in _CACHE_SCRIPTS:
		files.append("res://scripts/%s.gd" % sc)  # nel gioco esportato non c'e' il sorgente: conta WORLD_VERSION
	for f in files:
		parts.append(f + "=" + (FileAccess.get_md5(f) if FileAccess.file_exists(f) else "-"))
	return "|".join(parts).md5_text()


static func has_cache(key: String) -> bool:
	return FileAccess.file_exists(CACHE_SCENE) and FileAccess.file_exists(CACHE_KEY) 			and FileAccess.get_file_as_string(CACHE_KEY).strip_edges() == key


static func clear_cache() -> void:
	for f in [CACHE_KEY, CACHE_SCENE]:
		if FileAccess.file_exists(f):
			DirAccess.remove_absolute(f)


## Variabili dello script da salvare (niente oggetti che non siano risorse: generatori, lettore DEM...).
func _cache_state() -> Dictionary:
	var state := {}
	for prop in get_script().get_script_property_list():
		if not (prop["usage"] & PROPERTY_USAGE_SCRIPT_VARIABLE):
			continue
		var v = get(prop["name"])
		if v is Object and not v is Resource:
			continue
		state[prop["name"]] = v
	return state


func save_cache(key: String) -> bool:
	var t0 := Time.get_ticks_msec()
	var grass := get_node_or_null("Erba")
	if grass:
		remove_child(grass)
	_set_owner_rec(self)
	set_meta("world_state", _cache_state())
	var ps := PackedScene.new()
	var err := ps.pack(self)
	if err == OK:
		err = ResourceSaver.save(ps, CACHE_SCENE, ResourceSaver.FLAG_COMPRESS)
	remove_meta("world_state")
	if grass:
		add_child(grass)
	if err != OK:
		push_warning("Cache della mappa non salvata (errore %d)" % err)
		clear_cache()
		return false
	var kf := FileAccess.open(CACHE_KEY, FileAccess.WRITE)
	kf.store_string(key)
	kf.close()
	print("Mappa salvata in cache in %d ms" % (Time.get_ticks_msec() - t0))
	return true


func _set_owner_rec(n: Node) -> void:
	for c in n.get_children():
		c.owner = self
		_set_owner_rec(c)


## Carica la mappa dalla cache (null se manca o non e' valida). Va poi aggiunta all'albero
## e completata con add_grass().
static func load_cache(key: String) -> Node3D:
	if not has_cache(key):
		return null
	var t0 := Time.get_ticks_msec()
	var ps = ResourceLoader.load(CACHE_SCENE, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE)
	if not ps is PackedScene:
		clear_cache()
		return null
	var root = (ps as PackedScene).instantiate()
	if root == null or not root.has_meta("world_state"):
		if root:
			root.free()
		clear_cache()
		return null
	var state: Dictionary = root.get_meta("world_state")
	for k in state:
		root.set(k, state[k])
	root.remove_meta("world_state")
	print("Mappa caricata dalla cache in %d ms" % (Time.get_ticks_msec() - t0))
	return root


# ====================================================================== terreno

func _setup_grid() -> void:
	var xmin := -PLAY_HALF.x
	var xmax := PLAY_HALF.x
	var zmin := -PLAY_HALF.y
	var zmax := PLAY_HALF.y
	if _dem.ok:
		# limita la griglia alla zona coperta dalle tessere
		var west: float = geo_to_local(LAT0, _dem.lon_of_px(2)).x
		var east: float = geo_to_local(LAT0, _dem.lon_of_px(_dem.w - 2)).x
		var north: float = geo_to_local(_dem.lat_of_py(2), LON0).y
		var south: float = geo_to_local(_dem.lat_of_py(_dem.h - 2), LON0).y
		xmin = maxf(xmin, west)
		xmax = minf(xmax, east)
		zmin = maxf(zmin, north)
		zmax = minf(zmax, south)
	gx0 = xmin
	gz0 = zmin
	gnx = int((xmax - xmin) / GRID) + 1
	gnz = int((zmax - zmin) / GRID) + 1
	H.resize(gnx * gnz)
	if not _dem.ok:
		H.fill(0.0)
		return
	base_alt = _dem.height(LAT0, LON0)
	var pxs := PackedFloat32Array()
	pxs.resize(gnx)
	for i in gnx:
		pxs[i] = _dem.px_of_lon(local_to_lon(gx0 + i * GRID))
	for j in gnz:
		var py: float = _dem.py_of_lat(local_to_lat(gz0 + j * GRID))
		var row := j * gnx
		for i in gnx:
			H[row + i] = _dem.sample_px(pxs[i], py) - base_alt
	# DTM 5x5 m della Regione (molto piu' preciso): sostituisce le quote dove disponibile
	var smooth_passes := 2
	if _load_dtm():
		var dtm_base := _dtm_at(0.0, 0.0)
		if dtm_base < -1000.0:
			dtm_base = base_alt
		var acc := 0.0
		var cnt := 0
		var valid := PackedByteArray()
		valid.resize(gnx * gnz)
		for j in gnz:
			for i in gnx:
				var k := j * gnx + i
				var hv := _dtm_at(gx0 + i * GRID, gz0 + j * GRID)
				if hv > -1000.0:
					acc += hv - (H[k] + base_alt)
					cnt += 1
					H[k] = hv - dtm_base
					valid[k] = 1
		_dtm_offset = acc / maxi(cnt, 1)
		# dove manca il DTM: vecchio modello corretto dello scarto medio
		for k in gnx * gnz:
			if valid[k] == 0:
				H[k] = H[k] + base_alt + _dtm_offset - dtm_base
		base_alt = dtm_base
		smooth_passes = 1
		print("DTM regionale 5x5 m: %d punti, scarto medio rispetto al modello precedente %+.1f m" % [cnt, _dtm_offset])
	# levigatura: toglie le faccette del modello altimetrico
	for _pass in smooth_passes:
		var tmp := H.duplicate()
		for j in gnz:
			var row2 := j * gnx
			for i in range(1, gnx - 1):
				tmp[row2 + i] = (H[row2 + i - 1] + H[row2 + i] * 2.0 + H[row2 + i + 1]) * 0.25
		for j in range(1, gnz - 1):
			var row3 := j * gnx
			for i in gnx:
				H[row3 + i] = (tmp[row3 + i - gnx] + tmp[row3 + i] * 2.0 + tmp[row3 + i + gnx]) * 0.25


func _load_dtm() -> bool:
	var meta_path := "res://data/dtm/dtm_local.json"
	var bin_path := "res://data/dtm/dtm_local.f32"
	if not FileAccess.file_exists(meta_path) or not FileAccess.file_exists(bin_path):
		return false
	_dtm_meta = JSON.parse_string(FileAccess.get_file_as_string(meta_path))
	_dtm = FileAccess.get_file_as_bytes(bin_path).to_float32_array()
	return _dtm.size() == int(_dtm_meta["nx"]) * int(_dtm_meta["nz"])


## Quota DTM (m s.l.m.) in coordinate locali, bilineare; -9999 se manca il dato.
func _dtm_at(x: float, z: float) -> float:
	var step: float = _dtm_meta["step"]
	var nx: int = int(_dtm_meta["nx"])
	var nz: int = int(_dtm_meta["nz"])
	var fx := (x - float(_dtm_meta["x0"])) / step
	var fz := (z - float(_dtm_meta["z0"])) / step
	if fx < 0.0 or fz < 0.0 or fx >= nx - 1 or fz >= nz - 1:
		return -9999.0
	var i := int(fx)
	var j := int(fz)
	var tx := fx - i
	var tz := fz - j
	var k := j * nx + i
	var a := _dtm[k]
	var b := _dtm[k + 1]
	var c := _dtm[k + nx]
	var d := _dtm[k + nx + 1]
	if a < -1000.0 or b < -1000.0 or c < -1000.0 or d < -1000.0:
		return -9999.0
	return lerpf(lerpf(a, b, tx), lerpf(c, d, tx), tz)


const TERRAIN_TILE := 64  # celle per lato dei riquadri del terreno (64 x 4 m = 256 m)


func _build_terrain(areas: Array) -> PackedByteArray:
	var n := gnx * gnz
	var kind := PackedByteArray()  # 0 prato, 1 bosco, 2 paese, 3 campi, 4 acqua
	kind.resize(n)
	kind.fill(0)
	# bosco "procedurale" sui pendii ripidi e a chiazze, come sull'Appennino
	for j in gnz:
		for i in gnx:
			var k := j * gnx + i
			var slope := _slope(i, j)
			var nz := _noise.get_noise_2d(gx0 + i * GRID, gz0 + j * GRID)
			if slope > 0.24 or nz > -0.02:
				kind[k] = 1
	# aree OSM (sovrascrivono)
	for order in ["meadow", "forest", "town", "water"]:
		for a in areas:
			if a[1] != order:
				continue
			var poly := _clean_poly(a[0])
			if poly.size() < 3:
				continue
			var code: int = {"meadow": 3, "forest": 1, "town": 2, "water": 4}[order]
			_raster_poly(poly, kind, code)

	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var uvs := PackedVector2Array()  # uv.x = quanta roccia e' ammessa (0 sulle scarpate artificiali)
	verts.resize(n)
	normals.resize(n)
	colors.resize(n)
	uvs.resize(n)
	for j in gnz:
		for i in gnx:
			var k := j * gnx + i
			var x := gx0 + i * GRID
			var z := gz0 + j * GRID
			verts[k] = Vector3(x, H[k], z)
			var hl := H[k - 1] if i > 0 else H[k]
			var hr := H[k + 1] if i < gnx - 1 else H[k]
			var hu := H[k - gnx] if j > 0 else H[k]
			var hd := H[k + gnx] if j < gnz - 1 else H[k]
			normals[k] = Vector3(hl - hr, 2.0 * GRID, hu - hd).normalized()
			var v := _noise.get_noise_2d(x * 3.0, z * 3.0) * 0.06
			var col := GRASS
			match kind[k]:
				1: col = FOREST_FLOOR
				2: col = TOWN_GROUND
				3: col = MEADOW
				4: col = WATER
			var nature := 1.0
			# scarpate fatte dalle strade (terreno spostato rispetto al DTM): erba, non roccia chiara
			var rock_ok := 1.0 - clampf((absf(H[k] - H_raw[k]) - 0.3) / 0.8, 0.0, 1.0)
			if road_edge_at(x, z) < 6.0:
				rock_ok = 0.0
			uvs[k] = Vector2(rock_ok, 1.0 if kind[k] == 1 else (0.5 if kind[k] == 3 else 0.0))
			if kind[k] == 4:
				nature = 0.0
			if kind[k] != 4 and _is_paved(x, z):
				col = PAVED
				nature = 0.0
			elif kind[k] != 4 and _slope(i, j) > 0.6 and rock_ok > 0.5:
				col = col.lerp(ROCK, 0.6)
			colors[k] = Color(col.r + v, col.g + v, col.b + v * 0.5, nature)

	terrain_kind = kind
	terrain_colors = colors
	# mesh a riquadri di TERRAIN_TILE celle: Godot disegna solo quelli inquadrati e, per le ombre,
	# solo quelli vicini (un'unica mesh da 1,5 milioni di triangoli veniva disegnata sempre tutta)
	var mat := _terrain_material()
	for j0 in range(0, gnz - 1, TERRAIN_TILE):
		for i0 in range(0, gnx - 1, TERRAIN_TILE):
			var i1 := mini(i0 + TERRAIN_TILE, gnx - 1)
			var j1 := mini(j0 + TERRAIN_TILE, gnz - 1)
			var w := i1 - i0 + 1
			var tv := PackedVector3Array()
			var tn := PackedVector3Array()
			var tc := PackedColorArray()
			var tu := PackedVector2Array()
			for j in range(j0, j1 + 1):
				var a0 := j * gnx + i0
				tv.append_array(verts.slice(a0, a0 + w))
				tn.append_array(normals.slice(a0, a0 + w))
				tc.append_array(colors.slice(a0, a0 + w))
				tu.append_array(uvs.slice(a0, a0 + w))
			var idx := PackedInt32Array()
			idx.resize((w - 1) * (j1 - j0) * 6)
			var q := 0
			for j in j1 - j0:
				for i in w - 1:
					var k := j * w + i
					idx[q] = k
					idx[q + 1] = k + 1
					idx[q + 2] = k + w + 1
					idx[q + 3] = k
					idx[q + 4] = k + w + 1
					idx[q + 5] = k + w
					q += 6
			var arrays := []
			arrays.resize(Mesh.ARRAY_MAX)
			arrays[Mesh.ARRAY_VERTEX] = tv
			arrays[Mesh.ARRAY_NORMAL] = tn
			arrays[Mesh.ARRAY_COLOR] = tc
			arrays[Mesh.ARRAY_TEX_UV] = tu
			arrays[Mesh.ARRAY_INDEX] = idx
			var mesh := ArrayMesh.new()
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			mesh.surface_set_material(0, mat)
			var mi := MeshInstance3D.new()
			mi.name = "Terreno_%d_%d" % [i0 / TERRAIN_TILE, j0 / TERRAIN_TILE]
			mi.mesh = mesh
			add_child(mi)

	# collisione: heightmap con celle da GRID metri
	var body := StaticBody3D.new()
	body.name = "TerrenoCollisione"
	var cs := CollisionShape3D.new()
	var hm := HeightMapShape3D.new()
	hm.map_width = gnx
	hm.map_depth = gnz
	hm.map_data = H
	cs.shape = hm
	cs.scale = Vector3(GRID, 1.0, GRID)
	cs.position = Vector3(gx0 + (gnx - 1) * GRID * 0.5, 0.0, gz0 + (gnz - 1) * GRID * 0.5)
	body.add_child(cs)
	add_child(body)

	var forest := PackedByteArray()
	forest.resize(n)
	for k in n:
		forest[k] = 1 if kind[k] == 1 else 0
	return forest


const PAVED := Color(0.58, 0.55, 0.51)

## In paese il suolo vicino alle case (entro ~4 m) e' pavimentato: cortili, ingressi, slarghi.
func _is_paved(x: float, z: float) -> bool:
	var p := Vector2(x, z)
	# attorno alle piazze (entro 7 m) e' tutto pavimentato
	for sq in _square_polys:
		if sq[0].has_point(p) and (Geometry2D.is_point_in_polygon(p, sq[1]) or _dist_to_poly(p, sq[1]) < 7.0):
			return true
	if not is_town(p):
		return false
	# entro ~2.5 m: con la griglia da 4 m un raggio maggiore crea aloni chiari larghi nell'erba
	for o in [Vector2.ZERO, Vector2(2.5, 0), Vector2(-2.5, 0), Vector2(0, 2.5), Vector2(0, -2.5),
			Vector2(1.8, 1.8), Vector2(-1.8, 1.8), Vector2(1.8, -1.8), Vector2(-1.8, -1.8)]:
		if building_at(p + o):
			return true
	return false


func _terrain_material() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/terrain.gdshader")
	var nz := FastNoiseLite.new()
	nz.seed = 11
	nz.frequency = 0.02
	nz.fractal_octaves = 4
	var tex := NoiseTexture2D.new()
	tex.width = 512
	tex.height = 512
	tex.seamless = true
	tex.noise = nz
	tex.generate_mipmaps = true
	var nrm := NoiseTexture2D.new()
	nrm.width = 512
	nrm.height = 512
	nrm.seamless = true
	nrm.as_normal_map = true
	nrm.bump_strength = 6.0
	var nz2 := FastNoiseLite.new()
	nz2.seed = 23
	nz2.frequency = 0.05
	nz2.fractal_octaves = 3
	nrm.noise = nz2
	nrm.generate_mipmaps = true
	mat.set_shader_parameter("noise_tex", tex)
	mat.set_shader_parameter("detail_normal", nrm)
	terrain_noise_tex = tex
	return mat


func _slope(i: int, j: int) -> float:
	var k := j * gnx + i
	var hl := H[k - 1] if i > 0 else H[k]
	var hr := H[k + 1] if i < gnx - 1 else H[k]
	var hu := H[k - gnx] if j > 0 else H[k]
	var hd := H[k + gnx] if j < gnz - 1 else H[k]
	return Vector2(hr - hl, hd - hu).length() / (2.0 * GRID)


func _raster_poly(poly: PackedVector2Array, kind: PackedByteArray, code: int) -> void:
	var rect := Rect2(poly[0], Vector2.ZERO)
	for p in poly:
		rect = rect.expand(p)
	var i0 := clampi(floori((rect.position.x - gx0) / GRID), 0, gnx - 1)
	var i1 := clampi(ceili((rect.end.x - gx0) / GRID), 0, gnx - 1)
	var j0 := clampi(floori((rect.position.y - gz0) / GRID), 0, gnz - 1)
	var j1 := clampi(ceili((rect.end.y - gz0) / GRID), 0, gnz - 1)
	for j in range(j0, j1 + 1):
		for i in range(i0, i1 + 1):
			if Geometry2D.is_point_in_polygon(Vector2(gx0 + i * GRID, gz0 + j * GRID), poly):
				kind[j * gnx + i] = code


## Montagne lontane: griglia larga su tutta l'area delle tessere, con un buco dove c'e' la zona di gioco.
func _build_outer_terrain() -> void:
	if not _dem.ok:
		return
	var west: float = geo_to_local(LAT0, _dem.lon_of_px(1)).x
	var east: float = geo_to_local(LAT0, _dem.lon_of_px(_dem.w - 1)).x
	var north: float = geo_to_local(_dem.lat_of_py(1), LON0).y
	var south: float = geo_to_local(_dem.lat_of_py(_dem.h - 1), LON0).y
	var nx := int((east - west) / OUTER_GRID) + 1
	var nz := int((south - north) / OUTER_GRID) + 1
	var inner := Rect2(gx0 + OUTER_GRID, gz0 + OUTER_GRID,
			(gnx - 1) * GRID - 2 * OUTER_GRID, (gnz - 1) * GRID - 2 * OUTER_GRID)
	var hgt := PackedFloat32Array()
	hgt.resize(nx * nz)
	for j in nz:
		for i in nx:
			var x := west + i * OUTER_GRID
			var z := north + j * OUTER_GRID
			hgt[j * nx + i] = _dem.height(local_to_lat(z), local_to_lon(x)) + _dtm_offset - base_alt - 1.0
	var st := _new_st()
	for j in nz - 1:
		for i in nx - 1:
			var x := west + i * OUTER_GRID
			var z := north + j * OUTER_GRID
			if inner.has_point(Vector2(x, z)) and inner.has_point(Vector2(x + OUTER_GRID, z + OUTER_GRID)):
				continue
			var k := j * nx + i
			var v00 := Vector3(x, hgt[k], z)
			var v10 := Vector3(x + OUTER_GRID, hgt[k + 1], z)
			var v01 := Vector3(x, hgt[k + nx], z + OUTER_GRID)
			var v11 := Vector3(x + OUTER_GRID, hgt[k + nx + 1], z + OUTER_GRID)
			var nz2 := _noise.get_noise_2d(x, z)
			var col := FOREST_FLOOR if nz2 > -0.15 else GRASS
			st.set_color(col)
			st.set_normal((v10 - v00).cross(v11 - v00).normalized() * -1.0)
			_tri(st, v00, v10, v11)
			st.set_normal((v11 - v00).cross(v01 - v00).normalized() * -1.0)
			_tri(st, v00, v11, v01)
	_commit(st, false, "MontagneLontane")


# ====================================================================== strade

func _prepare_roads(roads: Array) -> void:
	# 1) polilinee fitte (un punto ogni ~4 m) e quota liscia lungo ogni strada
	for r in roads:
		var pts: PackedVector2Array = r["pts"]
		var dense := PackedVector2Array()
		var orig := PackedInt32Array()  # indice nel tracciato fitto di ogni vertice OSM
		for i in pts.size() - 1:
			var a := pts[i]
			var b := pts[i + 1]
			orig.append(dense.size())
			var steps := maxi(1, ceili(a.distance_to(b) / 4.0))
			for s in steps:
				dense.append(a.lerp(b, float(s) / steps))
		orig.append(dense.size())
		dense.append(pts[pts.size() - 1])
		var hs := PackedFloat32Array()
		hs.resize(dense.size())
		for k in dense.size():
			hs[k] = height_at(dense[k].x, dense[k].y)
		# media mobile per togliere i gradini del modello altimetrico
		for _pass in 3:
			var sm := hs.duplicate()
			for k in dense.size():
				var acc := 0.0
				var cnt := 0
				for d in range(-3, 4):
					var kk := k + d
					if kk >= 0 and kk < dense.size():
						acc += hs[kk]
						cnt += 1
				sm[k] = acc / cnt
			hs = sm
		var along := PackedFloat32Array()
		along.resize(dense.size())
		for k in range(1, dense.size()):
			along[k] = along[k - 1] + dense[k].distance_to(dense[k - 1])
		r["dense"] = dense
		r["hs"] = hs
		r["orig"] = orig
		r["along"] = along

	# 2) incroci: i vertici OSM condivisi da piu' strade prendono tutti la stessa quota,
	#    e ogni strada si raccorda dolcemente (entro 35 m) a quella quota.
	var nodes := {}  # chiave (decimetri) -> Array di [road_idx, dense_idx]
	for ri in roads.size():
		var r: Dictionary = roads[ri]
		if r["w"] < 2.9:
			continue
		var pts: PackedVector2Array = r["pts"]
		for i in pts.size():
			var key := Vector2i(roundi(pts[i].x * 10.0), roundi(pts[i].y * 10.0))
			if not nodes.has(key):
				nodes[key] = []
			nodes[key].append([ri, r["orig"][i]])
	for _iter in 2:
		var corr := {}  # road_idx -> Array di [dense_idx, delta]
		for key in nodes:
			var list: Array = nodes[key]
			if list.size() < 2:
				continue
			var avg := 0.0
			for e in list:
				avg += roads[e[0]]["hs"][e[1]]
			avg /= list.size()
			for e in list:
				if not corr.has(e[0]):
					corr[e[0]] = []
				corr[e[0]].append([e[1], avg - roads[e[0]]["hs"][e[1]]])
				_mark(Vector2(key) / 10.0, 1, _junction_cells)
		for ri in corr:
			var r: Dictionary = roads[ri]
			var hs: PackedFloat32Array = r["hs"]
			var along: PackedFloat32Array = r["along"]
			var out := hs.duplicate()
			for k in hs.size():
				var sw := 0.0
				var swd := 0.0
				for c in corr[ri]:
					var d := absf(along[k] - along[c[0]])
					if d < 35.0:
						var wt := 1.0 - smoothstep(0.0, 35.0, d)
						sw += wt
						swd += wt * c[1]
				if sw > 0.0:
					out[k] = hs[k] + swd / maxf(sw, 1.0)
			for c in corr[ri]:
				out[c[0]] = hs[c[0]] + c[1]
			r["hs"] = out

	# 2b) gerarchia: dove una strada entra nella carreggiata di una piu' importante, ne prende
	#     esattamente la quota (niente gradini agli imbocchi in pendenza) e si raccorda in 30 m.
	_merge_into_major_roads(roads)

	# 3) dati per auto, alberi, edifici
	for r in roads:
		var dense: PackedVector2Array = r["dense"]
		var hs: PackedFloat32Array = r["hs"]
		for p in dense:
			_mark(p, 1, _occupied)
		var nm: String = r.get("name", "")
		if nm != "" and r["type"] in DRIVABLE + ["pedestrian", "track"]:
			for k in dense.size():
				var c := Vector2i(floori(dense[k].x / CELL), floori(dense[k].y / CELL))
				if not _name_cells.has(c):
					_name_cells[c] = []
				_name_cells[c].append([dense[k], nm])
		if r["type"] in DRIVABLE:
			var p3 := PackedVector3Array()
			for k in dense.size():
				p3.append(Vector3(dense[k].x, hs[k] + 0.08, dense[k].y))
				_mark(dense[k], 1, _road_cells)
			drive_roads.append({"points": p3, "width": r["w"], "type": r["type"], "name": nm})


func _road_rank(t: String) -> int:
	if t in MAJOR:
		return 3
	if t in ["tertiary", "tertiary_link"]:
		return 2
	if t in ["unclassified", "residential", "living_street", "road"]:
		return 1
	return 0


## Vero se la strada a domina la strada b (piu' importante, poi piu' larga, poi indice minore).
func _dominates(roads: Array, a: int, b: int) -> bool:
	var ra: int = roads[a]["rank"]
	var rb: int = roads[b]["rank"]
	if ra != rb:
		return ra > rb
	if roads[a]["w"] != roads[b]["w"]:
		return roads[a]["w"] > roads[b]["w"]
	return a < b


## Quota della strada q in un punto qualsiasi vicino al suo campione j (cerca il campione piu' vicino
## entro +-4 posizioni, poi proietta sul segmento).
func height_on_road_near(q: Dictionary, j: int, p: Vector2) -> float:
	var dense: PackedVector2Array = q["dense"]
	var best := INF
	var bj := j
	for jj in range(maxi(0, j - 4), mini(dense.size(), j + 5)):
		var d := p.distance_squared_to(dense[jj])
		if d < best:
			best = d
			bj = jj
	return _height_on_road(q, bj, p)


## Quota della strada q nel punto p: proiezione sul segmento piu' vicino attorno al campione j.
func _height_on_road(q: Dictionary, j: int, p: Vector2) -> float:
	var dense: PackedVector2Array = q["dense"]
	var hs: PackedFloat32Array = q["hs"]
	var best := INF
	var h: float = hs[j]
	for a in [j - 1, j]:
		var b: int = a + 1
		if a < 0 or b >= dense.size():
			continue
		var seg := dense[b] - dense[a]
		var l2 := seg.length_squared()
		var t := 0.0 if l2 < 0.0001 else clampf((p - dense[a]).dot(seg) / l2, 0.0, 1.0)
		var d := p.distance_to(dense[a] + seg * t)
		if d < best:
			best = d
			h = lerpf(hs[a], hs[b], t)
	return h


func _merge_into_major_roads(roads: Array) -> void:
	var order: Array = []
	var index := {}
	for ri in roads.size():
		var r: Dictionary = roads[ri]
		r["rank"] = _road_rank(r["type"])
		if r["w"] < 2.9:
			continue
		order.append(ri)
		var dense: PackedVector2Array = r["dense"]
		for k in dense.size():
			var c := Vector2i(floori(dense[k].x / CELL), floori(dense[k].y / CELL))
			if not index.has(c):
				index[c] = []
			index[c].append([ri, k])
	# le strade piu' importanti per prime: quando tocca alle minori, le loro quote sono definitive
	order.sort_custom(func(a, b): return _dominates(roads, a, b))
	for ri in order:
		var r: Dictionary = roads[ri]
		var dense: PackedVector2Array = r["dense"]
		var hs: PackedFloat32Array = r["hs"]
		var along: PackedFloat32Array = r["along"]
		var n := dense.size()
		var fixed := PackedByteArray()
		fixed.resize(n)
		var delta := PackedFloat32Array()
		delta.resize(n)
		var dom := PackedInt32Array()
		dom.resize(n)
		dom.fill(-1)
		var dom_j := PackedInt32Array()
		dom_j.resize(n)
		r["dom"] = dom
		r["dom_j"] = dom_j
		var any := false
		for k in n:
			var p := dense[k]
			var c := Vector2i(floori(p.x / CELL), floori(p.y / CELL))
			var best := INF
			var target := 0.0
			for dx in range(-2, 3):
				for dy in range(-2, 3):
					var key := c + Vector2i(dx, dy)
					if not index.has(key):
						continue
					for e in index[key]:
						if e[0] == ri or not _dominates(roads, e[0], ri):
							continue
						var q: Dictionary = roads[e[0]]
						var d := p.distance_to(q["dense"][e[1]])
						if d < q["w"] * 0.5 + 1.0 and d < best:
							best = d
							target = _height_on_road(q, e[1], p)
							dom[k] = e[0]
							dom_j[k] = e[1]
			if best < INF:
				fixed[k] = 1
				delta[k] = target - hs[k]
				any = true
		if not any:
			continue
		# raccordo: ogni punto libero prende la correzione del punto fisso piu' vicino, attenuata
		var out := hs.duplicate()
		for k in n:
			if fixed[k] == 1:
				out[k] = hs[k] + delta[k]
				continue
			var sw := 0.0
			var swd := 0.0
			for kk in n:
				if fixed[kk] == 0:
					continue
				var d := absf(along[k] - along[kk])
				if d < 30.0:
					var wt := 1.0 - smoothstep(0.0, 30.0, d)
					if wt > sw:
						sw = wt
						swd = delta[kk] * wt
			out[k] = hs[k] + swd
		# levigatura finale senza toccare i tratti agganciati alla strada principale
		for _pass in 10:
			var sm := out.duplicate()
			for k in range(1, n - 1):
				if fixed[k] == 0:
					sm[k] = (out[k - 1] + out[k] * 2.0 + out[k + 1]) * 0.25
			out = sm
		r["hs"] = out


## Spiana il terreno attorno alle strade carrabili (e sterrate larghe), come una sede stradale scavata nel pendio.
func _flatten_under_roads(roads: Array) -> void:
	var n := gnx * gnz
	var weight := PackedFloat32Array()
	weight.resize(n)
	weight.fill(0.0)
	var target := PackedFloat32Array()
	target.resize(n)
	var best_d := PackedFloat32Array()
	best_d.resize(n)
	best_d.fill(INF)
	_road_edge_d.resize(n)
	_road_edge_d.fill(INF)
	# fuori dalla carreggiata la quota obiettivo e' una media pesata di tutte le strade vicine
	# (non "vince la piu' vicina"): tra due strade a quote diverse niente scalino sul confine
	var wsum := PackedFloat32Array()
	wsum.resize(n)
	wsum.fill(0.0)
	var hsum := PackedFloat32Array()
	hsum.resize(n)
	hsum.fill(0.0)
	var core := PackedByteArray()  # 1 = sotto/accanto a una carreggiata: quota esatta di quella strada
	core.resize(n)
	core.fill(0)
	for r in roads:
		var w: float = r["w"]
		if w < 2.9:
			continue
		var dense: PackedVector2Array = r["dense"]
		var hs: PackedFloat32Array = r["hs"]
		var nd := dense.size()
		var r_full := w * 0.5 + 2.5  # fascia piana: carreggiata + marciapiede, non un terrazzo largo
		var r_core := w * 0.5 + 1.8
		for k in nd:
			var c := dense[k]
			# raccordo proporzionato allo scavo/riporto: piu' e' profondo, piu' e' lungo (pendio dolce)
			var t := (dense[mini(k + 1, nd - 1)] - dense[maxi(k - 1, 0)]).normalized()
			var pp := Vector2(-t.y, t.x)
			var cutd := 0.0
			for s: float in [-1.0, 1.0]:
				var q := c + pp * s * (w * 0.5 + 8.0)
				cutd = maxf(cutd, absf(_interp(H_raw, q.x, q.y) - hs[k]))
			var r_blend := w * 0.5 + clampf(22.0 + cutd * 5.0, 24.0, 60.0)
			var cells := ceili(r_blend / GRID)
			var ci := roundi((c.x - gx0) / GRID)
			var cj := roundi((c.y - gz0) / GRID)
			for j in range(maxi(cj - cells, 0), mini(cj + cells + 1, gnz)):
				for i in range(maxi(ci - cells, 0), mini(ci + cells + 1, gnx)):
					var d := c.distance_to(Vector2(gx0 + i * GRID, gz0 + j * GRID))
					if d > r_blend:
						continue
					var tt := clampf((d - r_full) / (r_blend - r_full), 0.0, 1.0)
					var wt := 1.0 - tt * tt * tt * (tt * (tt * 6.0 - 15.0) + 10.0)  # smootherstep
					var idx := j * gnx + i
					if r["type"] in DRIVABLE:
						_road_edge_d[idx] = minf(_road_edge_d[idx], d - w * 0.5)
					weight[idx] = maxf(weight[idx], wt)
					if d < r_core:
						# sulla strada vince la strada piu' vicina (il terreno non deve spuntare dall'asfalto);
						# sotto la carreggiata resta 30 cm sotto, ai lati a filo strada
						if d < best_d[idx]:
							best_d[idx] = d
							core[idx] = 1
							target[idx] = hs[k] - (0.3 if d < w * 0.5 + 0.8 else 0.0)
					else:
						var om := wt / pow(d - w * 0.5 + 1.0, 3.0)
						wsum[idx] += om
						hsum[idx] += om * hs[k]
	for k in n:
		if core[k] == 0 and wsum[k] > 0.0:
			target[k] = hsum[k] / wsum[k]
		if weight[k] > 0.0:
			H[k] = lerpf(H[k], target[k], weight[k])
	# levigatura della fascia di raccordo (non delle sedi stradali): pendii morbidi, piu' passate
	for _pass in 8:
		var copy := H.duplicate()
		for j in range(1, gnz - 1):
			for i in range(1, gnx - 1):
				var k := j * gnx + i
				var wk := weight[k]
				if wk <= 0.01 or core[k] == 1 or _road_edge_d[k] < 4.0:
					continue  # a ridosso della strada resta a filo (niente erba nei marciapiedi)
				var acc := 0.0
				for dj in range(-1, 2):
					for di in range(-1, 2):
						acc += copy[k + dj * gnx + di]
				# vicino alla strada si leviga di piu', lontano si resta fedeli al DTM
				H[k] = lerpf(copy[k], acc / 9.0, clampf(wk * 1.5, 0.2, 1.0))


## Nastro lungo una polilinea con quota per vertice, con giunti ottagonali nelle curve.
func _add_strip(pts: PackedVector2Array, ys: PackedFloat32Array, w: float, col: Color, st: SurfaceTool) -> void:
	var hw := w * 0.5
	st.set_color(col)
	st.set_normal(Vector3.UP)
	for i in pts.size() - 1:
		var a := pts[i]
		var b := pts[i + 1]
		if a.distance_squared_to(b) < 0.0001:
			continue
		var dir := (b - a).normalized()
		var perp := Vector2(-dir.y, dir.x) * hw
		var ya := ys[i]
		var yb := ys[i + 1]
		_tri(st, Vector3(a.x + perp.x, ya, a.y + perp.y), Vector3(a.x - perp.x, ya, a.y - perp.y),
				Vector3(b.x - perp.x, yb, b.y - perp.y))
		_tri(st, Vector3(a.x + perp.x, ya, a.y + perp.y), Vector3(b.x - perp.x, yb, b.y - perp.y),
				Vector3(b.x + perp.x, yb, b.y + perp.y))
	for i in range(1, pts.size() - 1):
		_disc(st, pts[i], hw, ys[i])


func _disc(st: SurfaceTool, c: Vector2, r: float, y: float) -> void:
	var n := 8
	var center := Vector3(c.x, y, c.y)
	for k in n:
		var a1 := TAU * k / n
		var a2 := TAU * (k + 1) / n
		_tri(st, center,
			Vector3(c.x + cos(a1) * r, y, c.y + sin(a1) * r),
			Vector3(c.x + cos(a2) * r, y, c.y + sin(a2) * r))


## Alvei: lungo ogni corso d'acqua la quota dell'acqua scende sempre (verso della corrente) e il
## terreno viene scavato sotto di essa, con sponde in pendenza. Le strade restano (ponti).
func _carve_waterways(waterways: Array) -> void:
	for wv in waterways:
		var pts: PackedVector2Array = wv[0]
		var w: float = wv[1]
		var dense := PackedVector2Array()
		for i in pts.size() - 1:
			var steps := maxi(1, ceili(pts[i].distance_to(pts[i + 1]) / 3.0))
			for s in steps:
				dense.append(pts[i].lerp(pts[i + 1], float(s) / steps))
		dense.append(pts[pts.size() - 1])
		var n := dense.size()
		if n < 2:
			wv.append(dense)
			wv.append(PackedFloat32Array())
			continue
		# verso della corrente: dalla sorgente (piu' alta) alla foce
		if height_at(dense[0].x, dense[0].y) < height_at(dense[n - 1].x, dense[n - 1].y):
			dense.reverse()
		var lvl := PackedFloat32Array()
		lvl.resize(n)
		for k in n:
			# fondovalle: il punto piu' basso entro 6 m ai lati del tracciato OSM
			var dir := (dense[mini(k + 1, n - 1)] - dense[maxi(k - 1, 0)]).normalized()
			var perp := Vector2(-dir.y, dir.x)
			var lowest := INF
			for o in [-6.0, -3.0, 0.0, 3.0, 6.0]:
				var q: Vector2 = dense[k] + perp * o
				lowest = minf(lowest, height_at(q.x, q.y))
			lvl[k] = lowest
		for _pass in 2:
			var sm := lvl.duplicate()
			for k in range(2, n - 2):
				sm[k] = (lvl[k - 2] + lvl[k - 1] + lvl[k] + lvl[k + 1] + lvl[k + 2]) / 5.0
			lvl = sm
		var floor_lvl := lvl.duplicate()  # fondovalle locale (prima del vincolo di discesa)
		for k in range(1, n):
			lvl[k] = minf(lvl[k], lvl[k - 1])  # l'acqua non risale mai
		var depth := 1.0 if w >= 6.0 else 0.55
		var surf := PackedFloat32Array()
		surf.resize(n)
		for k in n:
			surf[k] = lvl[k] - 0.35
		wv.append(dense)
		wv.append(surf)
		# scavo: fondo sotto l'acqua, sponde che risalgono fino al terreno
		var half := w * 0.5
		var r_bed := maxf(half, 2.4)  # almeno un nodo di griglia dentro l'alveo
		const BANK_SLOPE := 0.6  # sponde a ~30 gradi
		for k in n:
			var c := dense[k]
			# dove il tracciato OSM sale sul fianco della valle il vincolo di discesa scaverebbe trincee
			# profonde: lo scavo resta al massimo 3 m sotto il fondovalle locale (in quei tratti l'acqua
			# scorre "in tombino" e non si disegna)
			var bed := maxf(surf[k] - depth, floor_lvl[k] - 3.0)
			# la sponda continua finche' non incontra il terreno: niente pareti verticali a fine scavo
			var dk := (dense[mini(k + 1, n - 1)] - dense[maxi(k - 1, 0)]).normalized()
			var pk := Vector2(-dk.y, dk.x)
			var hi := bed
			for o: float in [-12.0, -7.0, 7.0, 12.0]:
				var q := c + pk * o
				hi = maxf(hi, _interp(H, q.x, q.y))
			var r_bank := r_bed + clampf((hi - bed) / BANK_SLOPE + 2.0, 7.0, 30.0)
			var cells := ceili(r_bank / GRID) + 1
			var ci := roundi((c.x - gx0) / GRID)
			var cj := roundi((c.y - gz0) / GRID)
			for j in range(cj - cells, cj + cells + 1):
				if j < 0 or j >= gnz:
					continue
				for i in range(ci - cells, ci + cells + 1):
					if i < 0 or i >= gnx:
						continue
					var idx := j * gnx + i
					if _road_edge_d.size() > idx and _road_edge_d[idx] < 1.0:
						continue  # sotto le strade non si scava: diventano ponti
					var d := c.distance_to(Vector2(gx0 + i * GRID, gz0 + j * GRID))
					if d > r_bank:
						continue
					if d <= r_bed:
						H[idx] = minf(H[idx], bed)
						continue
					var t := (d - r_bed) / (r_bank - r_bed)
					t = t * t * (3.0 - 2.0 * t)
					if H[idx] >= surf[k] + 0.3:
						# sponda: risale dal fondo con pendenza ~40 gradi, cosi' l'acqua resta nel suo letto
						H[idx] = minf(H[idx], bed + (d - r_bed) * BANK_SLOPE)
					else:
						# terreno piu' basso dell'acqua (lato a valle): argine stretto (3 m) che contiene l'acqua,
						# non un ripiano largo quanto la sponda
						var tl := clampf((d - r_bed) / 3.0, 0.0, 1.0)
						tl = tl * tl * (3.0 - 2.0 * tl)
						H[idx] = maxf(H[idx], lerpf(surf[k] + 0.3, H[idx], tl))
			_mark(c, 1, _occupied)


## Superficie dell'acqua lungo gli alvei scavati, con lo shader dell'acqua.
func _build_water(waterways: Array) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var any := false
	for wv in waterways:
		if wv.size() < 4:
			continue
		var dense: PackedVector2Array = wv[2]
		var surf: PackedFloat32Array = wv[3]
		var w: float = wv[1]
		var n := dense.size()
		if n < 2:
			continue
		any = true
		# tratti in cui l'acqua si vede (non sotto/accanto alle strade, non nei salti di quota)
		var seg_ok := PackedByteArray()
		seg_ok.resize(maxi(n - 1, 0))
		for k in n - 1:
			var a0 := dense[k]
			var b0 := dense[k + 1]
			seg_ok[k] = 0 if (road_edge_at(a0.x, a0.y) < 2.0 or road_edge_at(b0.x, b0.y) < 2.0) else 1
			# acqua sotto il fondo dello scavo (tratto "in tombino"): non si vede
			if surf[k] < height_at(a0.x, a0.y) - 0.6 or surf[k + 1] < height_at(b0.x, b0.y) - 0.6:
				seg_ok[k] = 0
		# riva: per ogni punto e lato, la distanza a cui la sponda sale sopra il livello dell'acqua
		var shore_l := PackedFloat32Array()
		var shore_r := PackedFloat32Array()
		var perps := PackedVector2Array()
		shore_l.resize(n)
		shore_r.resize(n)
		perps.resize(n)
		for k in n:
			var dk := (dense[mini(k + 1, n - 1)] - dense[maxi(k - 1, 0)]).normalized()
			perps[k] = Vector2(-dk.y, dk.x)
			for side in 2:
				var sgn := -1.0 if side == 0 else 1.0
				var off := w * 0.5
				while off < w * 0.5 + 9.0:
					var q: Vector2 = dense[k] + perps[k] * sgn * off
					if height_at(q.x, q.y) >= surf[k] + 0.02:
						break
					off += 0.4
				# alle estremita' del torrente la larghezza si stringe a zero
				var gap := 4  # distanza (in campioni) dall'estremita' o dall'interruzione piu' vicina
				for dd in range(0, 4):
					if k - dd - 1 < 0 or k + dd > n - 2 or seg_ok[maxi(k - dd - 1, 0)] == 0 or seg_ok[mini(k + dd, n - 2)] == 0:
						gap = dd
						break
				var taper := clampf(gap / 3.0, 0.0, 1.0)
				if side == 0:
					shore_l[k] = (off + 0.3) * taper
				else:
					shore_r[k] = (off + 0.3) * taper
		var along := 0.0
		for k in n - 1:
			var a := dense[k]
			var b := dense[k + 1]
			var seg := a.distance_to(b)
			if seg_ok[k] == 0:
				along += seg
				continue  # sotto il ponte l'acqua non si vede
			var v0 := along / w
			var v1 := (along + seg) / w
			var al := a - perps[k] * shore_l[k]
			var ar := a + perps[k] * shore_r[k]
			var br := b + perps[k + 1] * shore_r[k + 1]
			var bl := b - perps[k + 1] * shore_l[k + 1]
			var q0 := Vector3(al.x, surf[k], al.y)
			var q1 := Vector3(ar.x, surf[k], ar.y)
			var q2 := Vector3(br.x, surf[k + 1], br.y)
			var q3 := Vector3(bl.x, surf[k + 1], bl.y)
			st.set_normal(Vector3.UP)
			st.set_uv(Vector2(0, v0))
			st.add_vertex(q0)
			st.set_uv(Vector2(1, v0))
			st.add_vertex(q1)
			st.set_uv(Vector2(1, v1))
			st.add_vertex(q2)
			st.set_uv(Vector2(0, v0))
			st.add_vertex(q0)
			st.set_uv(Vector2(1, v1))
			st.add_vertex(q2)
			st.set_uv(Vector2(0, v1))
			st.add_vertex(q3)
			along += seg
	if not any:
		return
	var mesh := st.commit()
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/water.gdshader")
	for pname in ["wave_a", "wave_b"]:
		var nz := FastNoiseLite.new()
		nz.seed = 31 if pname == "wave_a" else 57
		nz.frequency = 0.03
		nz.fractal_octaves = 3
		var tex := NoiseTexture2D.new()
		tex.width = 256
		tex.height = 256
		tex.seamless = true
		tex.as_normal_map = true
		tex.bump_strength = 4.0
		tex.noise = nz
		tex.generate_mipmaps = true
		mat.set_shader_parameter(pname, tex)
	mesh.surface_set_material(0, mat)
	var mi := MeshInstance3D.new()
	mi.name = "Acqua"
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)

# ====================================================================== piazze e aree

const SPORT_KINDS := ["pitch", "basket", "court", "skate"]

const PLAZA_COLORS := {
	"square": Color(0.62, 0.55, 0.50),   # porfido / pietra
	"parking": Color(0.31, 0.31, 0.33),
	"pitch": Color(0.24, 0.47, 0.25),    # erba sintetica
	"basket": Color(0.72, 0.42, 0.32),   # rosso mattone, come dal satellite
	"court": Color(0.42, 0.52, 0.72),    # polivalente blu
	"skate": Color(0.66, 0.80, 0.62),    # verde chiaro
	"park": Color(0.42, 0.60, 0.30),
}


## Leviga il terreno dentro parcheggi, spiana i campi sportivi; le piazze diventano terrazze piane.
func _level_plazas(plazas: Array) -> void:
	var sport_sets: Array = []  # [rettangolo, celle] di ogni campo sportivo
	for pl in plazas:
		var poly := _clean_poly(pl[0])
		if poly.size() < 3:
			pl.append(0.0)
			continue
		var kind: String = pl[1]
		if kind == "square":
			var pc := Vector2.ZERO
			var srect := Rect2(poly[0], Vector2.ZERO)
			for p in poly:
				pc += p
				srect = srect.expand(p)
			_plaza_centers.append(pc / poly.size())
			_square_polys.append([srect.grow(7.0), poly])
		var inside := PackedInt32Array()
		var rect := Rect2(poly[0], Vector2.ZERO)
		for p in poly:
			rect = rect.expand(p)
			_mark(p, 0, _occupied)
		rect = rect.grow(GRID)
		var i0 := clampi(floori((rect.position.x - gx0) / GRID), 0, gnx - 1)
		var i1 := clampi(ceili((rect.end.x - gx0) / GRID), 0, gnx - 1)
		var j0 := clampi(floori((rect.position.y - gz0) / GRID), 0, gnz - 1)
		var j1 := clampi(ceili((rect.end.y - gz0) / GRID), 0, gnz - 1)
		for j in range(j0, j1 + 1):
			for i in range(i0, i1 + 1):
				var q := Vector2(gx0 + i * GRID, gz0 + j * GRID)
				var in_poly := Geometry2D.is_point_in_polygon(q, poly)
				if in_poly or (kind != "square" and _dist_to_poly(q, poly) < GRID):
					inside.append(j * gnx + i)
					_mark(q, 0, _occupied)
		if kind == "square":
			var spec: Dictionary = _square_spec.get(poly[0], {})
			if spec.get("flush", false):
				# a filo strada: piano inclinato come la via che la costeggia
				_flush_plane(poly, spec)
				pl.append(float(spec["y0"]))
				for k in inside:
					if _road_edge_d[k] > 1.0:
						var q := Vector2(gx0 + (k % gnx) * GRID, gz0 + (k / gnx) * GRID)
						H[k] = _plane_y(spec, q, 0.0) - 0.05
				continue
			# terrazza: due gradini sopra la strada piu' alta che la costeggia
			var target := _square_level(poly)
			pl.append(target)
			for k in inside:
				if _road_edge_d[k] > 1.0:
					H[k] = target - 0.05
			continue
		pl.append(0.0)
		if inside.is_empty():
			continue
		if kind in SPORT_KINDS:
			# spianati dopo, a gruppi: campi vicini dello stesso centro sportivo alla stessa quota
			sport_sets.append([rect, inside])
			var spc := Vector2.ZERO
			for p in poly:
				spc += p
			_sport_centers.append(spc / poly.size())
			_no_tree_polys.append(poly)
		elif kind != "park":
			_no_tree_polys.append(poly)  # parcheggi: niente alberi
			for _pass in 4:
				var copy := H.duplicate()
				for k in inside:
					var i := k % gnx
					var j := k / gnx
					var acc := 0.0
					var cnt := 0
					for dj in range(-1, 2):
						for di in range(-1, 2):
							var ii := i + di
							var jj := j + dj
							if ii >= 0 and ii < gnx and jj >= 0 and jj < gnz:
								acc += copy[jj * gnx + ii]
								cnt += 1
					H[k] = acc / cnt
	# campi sportivi: gruppi di aree che si toccano (entro 8 m) spianati alla quota media comune
	var group := []
	for i in sport_sets.size():
		group.append(i)
	for i in sport_sets.size():
		for j in range(i + 1, sport_sets.size()):
			var ri: Rect2 = sport_sets[i][0]
			if ri.grow(8.0).intersects(sport_sets[j][0]):
				var gi: int = group[i]
				var gj: int = group[j]
				for q in group.size():
					if group[q] == gj:
						group[q] = gi
	var done := {}
	for i in sport_sets.size():
		var g: int = group[i]
		if done.has(g):
			continue
		done[g] = true
		var cells := {}
		for j in sport_sets.size():
			if group[j] == g:
				for k in sport_sets[j][1]:
					cells[k] = true
		if cells.is_empty():
			continue
		var avg := 0.0
		for k in cells:
			avg += H[k]
		avg /= cells.size()
		for k in cells:
			# a ridosso della strada resta la quota della strada: niente denti d'erba sull'asfalto
			if _road_edge_d[k] < 3.0:
				continue
			H[k] = avg


## Piano di una piazza "a filo strada": quote della strada lungo i bordi, retta di regressione lungo
## la direzione principale dei campioni (di traverso resta in piano).
func _flush_plane(poly: PackedVector2Array, spec: Dictionary) -> void:
	var ps: Array = []
	var ys: Array = []
	for i in poly.size():
		var a := poly[i]
		var b := poly[(i + 1) % poly.size()]
		var seg := a.distance_to(b)
		var t := 0.0
		while t <= seg:
			var p := a.lerp(b, t / maxf(seg, 0.01))
			var ry := _road_y_near(p, 3.0)
			if ry > -INF:
				ps.append(p)
				ys.append(ry)
			t += 2.0
	if ps.is_empty():
		var lv := _square_level(poly) - 0.32
		spec["y0"] = lv
		spec["c"] = poly[0]
		spec["dir"] = Vector2.RIGHT
		spec["slope"] = 0.0
		return
	var c := Vector2.ZERO
	var ym := 0.0
	for i in ps.size():
		c += ps[i]
		ym += ys[i]
	c /= ps.size()
	ym /= ps.size()
	# direzione principale (covarianza 2x2)
	var sxx := 0.0
	var szz := 0.0
	var sxz := 0.0
	for p: Vector2 in ps:
		var d := p - c
		sxx += d.x * d.x
		szz += d.y * d.y
		sxz += d.x * d.y
	var ang := 0.5 * atan2(2.0 * sxz, sxx - szz)
	var dir := Vector2(cos(ang), sin(ang))
	var num := 0.0
	var den := 0.0
	for i in ps.size():
		var tt: float = (ps[i] - c).dot(dir)
		num += tt * (ys[i] - ym)
		den += tt * tt
	spec["c"] = c
	spec["dir"] = dir
	spec["slope"] = clampf(num / den, -0.12, 0.12) if den > 1.0 else 0.0
	spec["y0"] = ym + 0.03


## Quota della piazza nel punto p: piano della scheda se a filo strada, altrimenti "level".
func _plane_y(spec: Dictionary, p: Vector2, level: float) -> float:
	if not spec.has("y0"):
		return level
	return float(spec["y0"]) + float(spec["slope"]) * (p - (spec["c"] as Vector2)).dot(spec["dir"])


## Quota della terrazza: due gradini (0.32 m) sopra la strada piu' alta lungo il bordo; se nessuna
## strada la tocca, la quota media del terreno.
func _square_level(poly: PackedVector2Array) -> float:
	var best := -INF
	var avg := 0.0
	var cnt := 0
	for i in poly.size():
		var a := poly[i]
		var b := poly[(i + 1) % poly.size()]
		var seg := a.distance_to(b)
		var t := 0.0
		while t <= seg:
			var p := a.lerp(b, t / maxf(seg, 0.01))
			avg += height_at(p.x, p.y)
			cnt += 1
			var ry := _road_y_near(p, 4.0)
			if ry > -INF:
				best = maxf(best, ry)
			t += 2.0
	if best > -INF:
		return best + 0.32
	return avg / maxi(cnt, 1)


## Piazza meno le strade: per ogni strada carrabile vicina sottrae la sua sagoma allargata di 1.4 m
## (dove stanno marciapiede o scalini). Restituisce i pezzi rimasti (senza buchi).
func _clip_square(poly: PackedVector2Array) -> Array:
	var rect := Rect2(poly[0], Vector2.ZERO)
	for p in poly:
		rect = rect.expand(p)
	rect = rect.grow(20.0)
	var pieces: Array = [poly]
	for r in drive_roads:
		var pts3: PackedVector3Array = r["points"]
		var line := PackedVector2Array()
		var touches := false
		for q in pts3:
			line.append(Vector2(q.x, q.z))
			touches = touches or rect.has_point(Vector2(q.x, q.z))
		if not touches or line.size() < 2:
			continue
		var buffers := Geometry2D.offset_polyline(line, float(r["width"]) * 0.5 + 1.4,
				Geometry2D.JOIN_ROUND, Geometry2D.END_ROUND)
		for b in _outer_only(buffers):
			var next: Array = []
			for piece in pieces:
				for res in _outer_only(Geometry2D.clip_polygons(piece, b)):
					if absf(_signed_area(res)) > 4.0:
						next.append(res)
			pieces = next
	return pieces


## Scarta i "buchi": un poligono il cui primo vertice cade dentro un altro poligono del gruppo.
func _outer_only(polys: Array) -> Array:
	var out: Array = []
	for i in polys.size():
		var hole := false
		for j in polys.size():
			if i != j and absf(_signed_area(polys[j])) > absf(_signed_area(polys[i])) \
					and Geometry2D.is_point_in_polygon(polys[i][0], polys[j]):
				hole = true
				break
		if not hole:
			out.append(polys[i])
	return out


## Quota della superficie stradale piu' vicina entro max_d, oppure -INF.
func _road_y_near(p: Vector2, max_d: float) -> float:
	var best := max_d * max_d
	var y := -INF
	for r in drive_roads:
		var pts: PackedVector3Array = r["points"]
		var w: float = r["width"]
		for q in pts:
			var d := Vector2(q.x - p.x, q.z - p.y).length_squared()
			var lim := (w * 0.5 + max_d) * (w * 0.5 + max_d)
			if d < lim and d - w * w * 0.25 < best:
				best = maxf(d - w * w * 0.25, 0.0)
				y = q.y
	return y


## Distanza (circa) dal bordo carreggiata piu' vicino, dal nodo di griglia piu' vicino.
func road_edge_at(x: float, z: float) -> float:
	var i := clampi(roundi((x - gx0) / GRID), 0, gnx - 1)
	var j := clampi(roundi((z - gz0) / GRID), 0, gnz - 1)
	return _road_edge_d[j * gnx + i]


## Superfici: le piazze sono terrazze piane (con scalini, muri e balaustra), il resto e' adagiato al terreno.
func _build_plazas(plazas: Array) -> void:
	var st := _new_st()
	var faces := PackedVector3Array()
	for pl in plazas:
		var poly := _clean_poly(pl[0])
		if poly.size() < 3:
			continue
		var kind: String = pl[1]
		var level: float = pl[2] if pl.size() > 2 else 0.0
		if kind == "square":
			# terrazza: la forma della piazza meno la sagoma esatta delle strade (+ fascia per gli scalini)
			var spec: Dictionary = _square_spec.get(poly[0], {})
			var pieces := _clip_square(poly)
			var col: Color = SQUARE_SURFACES.get(spec.get("surface", "porfido"), PLAZA_COLORS[kind])
			for piece in pieces:
				var tri_idx := Geometry2D.triangulate_polygon(piece)
				st.set_color(col)
				st.set_normal(Vector3.UP)
				for ti in range(0, tri_idx.size(), 3):
					var pa: Vector2 = piece[tri_idx[ti]]
					var pb: Vector2 = piece[tri_idx[ti + 1]]
					var pc: Vector2 = piece[tri_idx[ti + 2]]
					var va := Vector3(pa.x, _plane_y(spec, pa, level), pa.y)
					var vb := Vector3(pb.x, _plane_y(spec, pb, level), pb.y)
					var vc := Vector3(pc.x, _plane_y(spec, pc, level), pc.y)
					_tri_n(st, va, vb, vc, Vector3.UP)
					faces.append_array([va, vb, vc])
				_square_edges(st, faces, piece, level, spec)
			# alberi e arredi una volta per piazza (non per ogni pezzo: niente "boschetti" a griglia)
			var big: PackedVector2Array = pieces[0] if not pieces.is_empty() else poly
			for pc2 in pieces:
				if absf(_signed_area(pc2)) > absf(_signed_area(big)):
					big = pc2
			if absf(_signed_area(big)) > 40.0:
				_plaza_furniture(st, big, level, spec)
			continue
		# i campi stanno sopra parcheggi e piazzali OSM che a volte li coprono
		var lift := 0.17 if kind in SPORT_KINDS else 0.11
		var pts := poly.duplicate()
		var rect := Rect2(poly[0], Vector2.ZERO)
		for p in poly:
			rect = rect.expand(p)
		var step := 3.0
		var y := rect.position.y + step * 0.5
		while y < rect.end.y:
			var x := rect.position.x + step * 0.5
			while x < rect.end.x:
				var q := Vector2(x, y)
				if Geometry2D.is_point_in_polygon(q, poly) and _dist_to_poly(q, poly) > 0.8:
					pts.append(q)
				x += step
			y += step
		var tris := Geometry2D.triangulate_delaunay(pts)
		st.set_color(PLAZA_COLORS[kind])
		st.set_normal(Vector3.UP)
		for i in range(0, tris.size(), 3):
			var a := pts[tris[i]]
			var b := pts[tris[i + 1]]
			var c := pts[tris[i + 2]]
			var cen := (a + b + c) / 3.0
			if not Geometry2D.is_point_in_polygon(cen, poly):
				continue
			if kind == "square":
				if road_edge_at(cen.x, cen.y) < 0.3:
					continue  # la strada che attraversa il poligono resta strada
				var va := Vector3(a.x, level, a.y)
				var vb := Vector3(b.x, level, b.y)
				var vc := Vector3(c.x, level, c.y)
				_tri_n(st, va, vb, vc, Vector3.UP)
				faces.append_array([va, vb, vc])
			else:
				_tri_n(st, Vector3(a.x, height_at(a.x, a.y) + lift, a.y),
						Vector3(b.x, height_at(b.x, b.y) + lift, b.y),
						Vector3(c.x, height_at(c.x, c.y) + lift, c.y), Vector3.UP)
		if kind == "square":
			_square_edges(st, faces, poly, level)
			_plaza_furniture(st, poly, level)
			st.set_color(PLAZA_COLORS[kind])
		# righe bianche: perimetro interno dei campi
		if kind in SPORT_KINDS:
			_sport_details(st, faces, poly, kind, lift)
			st.set_color(PLAZA_COLORS[kind])
	_commit(st, true, "PiazzeParcheggiCampi")
	if faces.size() > 0:
		var body := StaticBody3D.new()
		body.name = "PiazzeCollisioni"
		var cs := CollisionShape3D.new()
		var shape := ConcavePolygonShape3D.new()
		shape.backface_collision = true
		shape.set_faces(faces)
		cs.shape = shape
		body.add_child(cs)
		add_child(body)


const PLAZA_STONE := Color(0.70, 0.67, 0.61)
const SQUARE_SURFACES := {
	"porfido": Color(0.55, 0.47, 0.43),
	"ghiaia": Color(0.72, 0.69, 0.62),  # calcestre / ghiaia battuta chiara
	"pietra": Color(0.70, 0.67, 0.61),
}

## Bordi della terrazza, a tratti di 1.5 m: verso la strada scalini in pietra fino all'asfalto,
## verso valle muro di sostegno (con balaustra e lampioni a globo se il salto supera 1 m),
## verso monte muro di contenimento.
func _square_edges(st: SurfaceTool, faces: PackedVector3Array, poly: PackedVector2Array, level_base: float,
		spec: Dictionary = {}) -> void:
	var level := level_base
	var c := Vector2.ZERO
	for p in poly:
		c += p
	c /= poly.size()
	var lamp_acc := 6.0
	for i in poly.size():
		var a := poly[i]
		var b := poly[(i + 1) % poly.size()]
		var seg := a.distance_to(b)
		if seg < 0.5:
			continue
		var dir := (b - a) / seg
		var out := Vector2(dir.y, -dir.x)
		if Geometry2D.is_point_in_polygon((a + b) * 0.5 + out * 0.1, poly):
			out = -out
		var t := 0.0
		while t < seg:
			var t1 := minf(t + 1.5, seg)
			var p0 := a + dir * t
			var p1 := a + dir * t1
			var pm := (p0 + p1) * 0.5
			var probe := pm + out * 1.2
			t = t1
			if building_at(probe) or road_edge_at(pm.x, pm.y) < 0.3:
				continue  # contro un edificio, o il tratto e' gia' strada
			level = _plane_y(spec, pm, level_base)
			var road_y := _road_y_near(probe, 2.5)
			if road_y > -INF and spec.has("band"):
				# fascia in porfido lungo la strada (dove stanno i tigli)
				var bw: float = spec["band"]
				var b0 := p0 - out * bw
				var b1 := p1 - out * bw
				var w0 := Vector3(p0.x, _plane_y(spec, p0, level_base) + 0.012, p0.y)
				var w1 := Vector3(p1.x, _plane_y(spec, p1, level_base) + 0.012, p1.y)
				var w2 := Vector3(b1.x, _plane_y(spec, b1, level_base) + 0.012, b1.y)
				var w3 := Vector3(b0.x, _plane_y(spec, b0, level_base) + 0.012, b0.y)
				if Geometry2D.is_point_in_polygon((b0 + b1) * 0.5, poly):
					st.set_color(SQUARE_SURFACES["porfido"])
					st.set_normal(Vector3.UP)
					_tri_n(st, w0, w1, w2, Vector3.UP)
					_tri_n(st, w0, w2, w3, Vector3.UP)
			var o3 := Vector3(out.x, 0, out.y)
			if road_y > -INF:
				# scalini fino alla strada (alzata ~16 cm, pedata 33 cm)
				# la fascia di 1.4 m tra piazza e strada e' sempre pavimentata: scalini, o una lastra
				# a filo strada se il dislivello e' minimo
				var diff := maxf(level - road_y, 0.0)
				var k := clampi(ceili(diff / 0.17), 1, 4)
				var rise := diff / k
				var tread := 1.4 / k
				for s in k:
					var y_top := level - s * rise
					var y_low := maxf(level - (s + 1) * rise, road_y + 0.02)
					var q0 := p0 + out * (s * tread)
					var q1 := p1 + out * (s * tread)
					var r0 := p0 + out * ((s + 1) * tread)
					var r1 := p1 + out * ((s + 1) * tread)
					# alzata
					_quad_v(st, faces, q0, q1, y_low, y_top, o3, PLAZA_STONE.darkened(0.08))
					# pedata
					var v0 := Vector3(q0.x, y_low, q0.y)
					var v1 := Vector3(q1.x, y_low, q1.y)
					var v2 := Vector3(r1.x, y_low, r1.y)
					var v3 := Vector3(r0.x, y_low, r0.y)
					st.set_color(PLAZA_STONE)
					st.set_normal(Vector3.UP)
					_tri_n(st, v0, v1, v2, Vector3.UP)
					_tri_n(st, v0, v2, v3, Vector3.UP)
					faces.append_array([v0, v1, v2, v0, v2, v3])
				continue
			var ground := height_at(probe.x, probe.y)
			var drop := level - ground
			if drop > 0.2:
				# muro di sostegno verso valle, fino sotto il terreno
				_quad_v(st, faces, p0, p1, ground - 0.4, level, o3, Color(0.55, 0.52, 0.47))
				# copertina in pietra
				_quad_v(st, faces, p0 + out * 0.05, p1 + out * 0.05, level - 0.12, level + 0.05, o3, PLAZA_STONE)
				if drop > 1.0:
					_balustrade_piece(st, faces, p0 - out * 0.25, p1 - out * 0.25, level, out)
					lamp_acc += t1 - (t - (t1 - t))
					lamp_acc += 1.5
					if lamp_acc >= 12.0:
						lamp_acc = 0.0
						_globe_lamp(Vector3(pm.x, level, pm.y) - o3 * 0.8)
			elif drop < -0.2:
				# il terreno sale: muro di contenimento rivolto verso la piazza
				_quad_v(st, faces, p0, p1, level - 0.1, ground + 0.15, -o3, Color(0.55, 0.52, 0.47))


## Rettangolo verticale tra p0 e p1, da y0 a y1, rivolto verso n3 (grafica + collisione).
func _quad_v(st: SurfaceTool, faces: PackedVector3Array, p0: Vector2, p1: Vector2, y0: float, y1: float,
		n3: Vector3, col: Color) -> void:
	var v0 := Vector3(p0.x, y0, p0.y)
	var v1 := Vector3(p1.x, y0, p1.y)
	var v2 := Vector3(p1.x, y1, p1.y)
	var v3 := Vector3(p0.x, y1, p0.y)
	st.set_color(col)
	st.set_normal(n3)
	_tri_n(st, v0, v1, v2, n3)
	_tri_n(st, v0, v2, v3, n3)
	faces.append_array([v0, v1, v2, v0, v2, v3])


## Balaustra in pietra (zoccolo, colonnine, corrimano) sul bordo della terrazza.
func _balustrade_piece(st: SurfaceTool, faces: PackedVector3Array, p0: Vector2, p1: Vector2, y: float, out: Vector2) -> void:
	var stone := Color(0.80, 0.77, 0.70)
	var seg := p0.distance_to(p1)
	if seg < 0.2:
		return
	var d3 := Vector3((p1 - p0).x, 0, (p1 - p0).y) / seg
	var o3 := Vector3(out.x, 0, out.y)
	var pm := (p0 + p1) * 0.5
	var mid3 := Vector3(pm.x, y, pm.y)
	var half := seg * 0.5
	_box_st(st, mid3 + Vector3.UP * 0.12, d3 * half, o3 * 0.2, 0.12, stone.darkened(0.1))
	var bars := maxi(1, int(seg / 0.3))
	for k in bars:
		var bp := mid3 + d3 * (-half + 0.15 + k * 0.3) + Vector3.UP * 0.55
		_box_st(st, bp, d3 * 0.07, o3 * 0.07, 0.31, stone)
	_box_st(st, mid3 + Vector3.UP * 0.95, d3 * half, o3 * 0.18, 0.06, stone.lightened(0.1))
	var ca := Vector3(p0.x, y, p0.y)
	var cb := Vector3(p1.x, y, p1.y)
	faces.append_array([ca, cb, cb + Vector3.UP * 1.0, ca, cb + Vector3.UP * 1.0, ca + Vector3.UP * 1.0])


## Tigli lungo il bordo della piazza (ogni ~9 m, rientrati di 2.5 m) e una panchina in pietra ogni due
## alberi; solo sulla terrazza, mai sulla strada.
func _plaza_furniture(st: SurfaceTool, poly: PackedVector2Array, level: float, spec: Dictionary = {}) -> void:
	var c := Vector2.ZERO
	for p in poly:
		c += p
	c /= poly.size()
	var trees: String = spec.get("trees", "edges")
	if trees == "none":
		return
	if trees == "center":
		# un albero al centro (piu' giovane) e qualche tavolo da picnic attorno
		var cc := c if Geometry2D.is_point_in_polygon(c, poly) else poly[0].lerp(c, 0.8)
		var s0 := _rng.randf_range(0.55, 0.7)
		_extra_trees.append(Transform3D(Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3(s0, s0, s0)), Vector3(cc.x, _plane_y(spec, cc, level), cc.y)))
		var nt: int = spec.get("tables", 0)
		for k in nt:
			var a := TAU * (k + 0.3) / maxf(nt, 1)
			var tp := cc + Vector2(cos(a), sin(a)) * 3.2
			if Geometry2D.is_point_in_polygon(tp, poly) and road_edge_at(tp.x, tp.y) > 1.5:
				_picnic_table(st, tp, Vector2(cos(a), sin(a)), _plane_y(spec, tp, level))
		return
	if trees == "road_row":
		# una fila di tigli lungo la strada, dentro la fascia in porfido, con panchine tra un albero e l'altro
		var step: float = spec.get("tree_step", 7.5)
		var inset: float = float(spec.get("band", 3.0)) * 0.5
		var n2 := poly.size()
		var acc2 := step * 0.5
		var cnt2 := 0
		for i in n2:
			var a2 := poly[i]
			var b2 := poly[(i + 1) % n2]
			var seg2 := a2.distance_to(b2)
			if seg2 < 0.5:
				continue
			var dir2 := (b2 - a2) / seg2
			var inw := Vector2(-dir2.y, dir2.x)
			if not Geometry2D.is_point_in_polygon((a2 + b2) * 0.5 + inw * 0.1, poly):
				inw = -inw
			var t2 := 0.0
			while t2 < seg2:
				var p2 := a2 + dir2 * t2
				var along_road := _road_y_near(p2 - inw * 1.6, 2.5) > -INF
				if along_road and acc2 >= step:
					var q2 := p2 + inw * inset
					if Geometry2D.is_point_in_polygon(q2, poly) and not building_at(q2):
						acc2 = 0.0
						cnt2 += 1
						var s2 := _rng.randf_range(1.0, 1.25)  # tigli grandi
						_extra_trees.append(Transform3D(Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3(s2, s2, s2)), Vector3(q2.x, _plane_y(spec, q2, level), q2.y)))
						var bp2 := q2 + dir2 * step * 0.5
						if spec.get("benches", false) and Geometry2D.is_point_in_polygon(bp2, poly):
							_bench(st, bp2, dir2, inw, _plane_y(spec, bp2, level))
				t2 += 1.0
				acc2 += 1.0
		return
	var n := poly.size()
	var acc := 4.5
	var count := 0
	for i in n:
		var a := poly[i]
		var b := poly[(i + 1) % n]
		var seg := a.distance_to(b)
		if seg < 0.5:
			continue
		var dir := (b - a) / seg
		var inward := Vector2(-dir.y, dir.x)
		if not Geometry2D.is_point_in_polygon((a + b) * 0.5 + inward * 0.1, poly):
			inward = -inward
		var t := 0.0
		while t < seg:
			if acc >= 9.0:
				var p := a + dir * t
				var q := p + inward * 2.5
				if Geometry2D.is_point_in_polygon(q, poly) and road_edge_at(q.x, q.y) > 2.0 and not building_at(q):
					acc = 0.0
					var s := _rng.randf_range(0.9, 1.15)
					_extra_trees.append(Transform3D(Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3(s, s, s)), Vector3(q.x, level, q.y)))
					count += 1
					var bp := q + dir * 2.4
					if count % 2 == 0 and Geometry2D.is_point_in_polygon(bp, poly) and road_edge_at(bp.x, bp.y) > 2.0:
						_bench(st, bp, dir, inward, level)
			t += 1.0
			acc += 1.0


## Belvedere: sui lati della piazza dove fuori il terreno scende, balaustra in pietra con
## colonnine e lampioni a globo (come la terrazza panoramica della piazza).
func _belvedere(st: SurfaceTool, poly: PackedVector2Array) -> void:
	var c := Vector2.ZERO
	for p in poly:
		c += p
	c /= poly.size()
	var faces := PackedVector3Array()
	var stone := Color(0.80, 0.77, 0.70)
	var n := poly.size()
	var lamp_acc := 6.0
	for i in n:
		var a := poly[i]
		var b := poly[(i + 1) % n]
		var seg := a.distance_to(b)
		if seg < 2.0:
			continue
		var dir := (b - a) / seg
		var out := Vector2(dir.y, -dir.x)
		if out.dot((a + b) * 0.5 - c) < 0.0:
			out = -out
		var t := 0.0
		while t < seg:
			var t1 := minf(t + 2.0, seg)
			var p0 := a + dir * t - out * 0.2
			var p1 := a + dir * t1 - out * 0.2
			var pm := (p0 + p1) * 0.5
			var y0 := height_at(p0.x, p0.y) + 0.13
			var y1 := height_at(p1.x, p1.y) + 0.13
			var outside := pm + out * 4.0
			var drop := (y0 + y1) * 0.5 - raw_height_at(outside.x, outside.y)
			var near_bldg := building_at(pm + out * 1.5)
			if drop > 1.2 and not near_bldg:
				var d3 := Vector3(dir.x, 0, dir.y)
				var o3 := Vector3(out.x, 0, out.y)
				var mid3 := Vector3(pm.x, (y0 + y1) * 0.5, pm.y)
				var half := (t1 - t) * 0.5
				# zoccolo, colonnine e corrimano
				_box_st(st, mid3 + Vector3.UP * 0.12, d3 * half, o3 * 0.22, 0.12, stone.darkened(0.1))
				var bars := int((t1 - t) / 0.3)
				for k in bars:
					var bp := mid3 + d3 * (-half + 0.15 + k * 0.3) + Vector3.UP * 0.55
					_box_st(st, bp, d3 * 0.07, o3 * 0.07, 0.31, stone)
				_box_st(st, mid3 + Vector3.UP * 0.95, d3 * half, o3 * 0.2, 0.06, stone.lightened(0.1))
				# pilastrino a ogni modulo
				_box_st(st, mid3 - d3 * half + Vector3.UP * 0.5, d3 * 0.16, o3 * 0.16, 0.5, stone.darkened(0.05))
				# collisione: pannello pieno alto 1 m
				var ca := Vector3(p0.x, y0, p0.y)
				var cb := Vector3(p1.x, y1, p1.y)
				faces.append_array([ca, cb, cb + Vector3.UP * 1.0, ca, cb + Vector3.UP * 1.0, ca + Vector3.UP * 1.0])
				lamp_acc += t1 - t
				if lamp_acc >= 12.0:
					lamp_acc = 0.0
					_globe_lamp(Vector3(p0.x, y0, p0.y) - o3 * 0.6)
			t = t1
	if faces.size() > 0:
		var body := StaticBody3D.new()
		body.name = "BalaustraCollisioni"
		var cs := CollisionShape3D.new()
		var shape := ConcavePolygonShape3D.new()
		shape.backface_collision = true
		shape.set_faces(faces)
		cs.shape = shape
		body.add_child(cs)
		add_child(body)


## Lampione a globo bianco su palo scuro (piazza e belvedere).
func _globe_lamp(pos: Vector3) -> void:
	var root := Node3D.new()
	root.name = "LampioneGlobo"
	root.position = pos
	var pole := MeshInstance3D.new()
	var pm := CylinderMesh.new()
	pm.top_radius = 0.05
	pm.bottom_radius = 0.09
	pm.height = 3.6
	pm.radial_segments = 8
	pm.rings = 1
	var pmat := StandardMaterial3D.new()
	pmat.albedo_color = Color(0.12, 0.14, 0.13)
	pmat.metallic = 0.5
	pm.material = pmat
	pole.mesh = pm
	pole.position = Vector3(0, 1.8, 0)
	root.add_child(pole)
	var globe := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.28
	sm.height = 0.56
	sm.radial_segments = 12
	sm.rings = 6
	var gmat := StandardMaterial3D.new()
	gmat.albedo_color = Color(0.97, 0.96, 0.92)
	gmat.emission_enabled = true
	gmat.emission = Color(1.0, 0.95, 0.85)
	gmat.emission_energy_multiplier = 0.4
	sm.material = gmat
	globe.mesh = sm
	globe.position = Vector3(0, 3.85, 0)
	root.add_child(globe)
	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var shape := CylinderShape3D.new()
	shape.radius = 0.12
	shape.height = 3.6
	cs.shape = shape
	cs.position = Vector3(0, 1.8, 0)
	body.add_child(cs)
	root.add_child(body)
	add_child(root)


## Tavolo da picnic in legno con due panche.
func _picnic_table(st: SurfaceTool, p: Vector2, along: Vector2, y: float) -> void:
	var wood := Color(0.50, 0.36, 0.22)
	var d3 := Vector3(along.x, 0, along.y).normalized()
	var s3 := Vector3(-d3.z, 0, d3.x)
	var c := Vector3(p.x, y, p.y)
	_box_st(st, c + Vector3.UP * 0.74, d3 * 0.9, s3 * 0.38, 0.03, wood)  # piano
	for sd in [-1.0, 1.0]:
		_box_st(st, c + s3 * sd * 0.62 + Vector3.UP * 0.44, d3 * 0.9, s3 * 0.14, 0.025, wood.darkened(0.1))  # panche
		for ed in [-1.0, 1.0]:
			_box_st(st, c + d3 * ed * 0.7 + s3 * sd * 0.3 + Vector3.UP * 0.37, d3 * 0.04, s3 * 0.04, 0.37, wood.darkened(0.2))


func _bench(st: SurfaceTool, p: Vector2, along: Vector2, facing: Vector2, y: float) -> void:
	# panchina in pietra come quelle della piazza: lastra su due blocchi
	var stone := Color(0.70, 0.67, 0.62)
	var d3s := Vector3(along.x, 0, along.y)
	var f3s := Vector3(facing.x, 0, facing.y)
	var os := Vector3(p.x, y, p.y)
	_box_st(st, os + Vector3.UP * 0.42, d3s * 0.95, f3s * 0.22, 0.05, stone)
	for s in [-0.7, 0.7]:
		_box_st(st, os + d3s * s + Vector3.UP * 0.19, d3s * 0.12, f3s * 0.18, 0.19, stone.darkened(0.1))
	return
	var seat := Color(0.45, 0.30, 0.18)
	var leg := Color(0.20, 0.20, 0.22)
	var d3 := Vector3(along.x, 0, along.y)
	var f3 := Vector3(facing.x, 0, facing.y)
	var o := Vector3(p.x, y, p.y)
	# seduta e schienale
	_box_st(st, o + Vector3.UP * 0.45, d3 * 0.9, f3 * 0.22, 0.05, seat)
	_box_st(st, o + Vector3.UP * 0.75 - f3 * 0.2, d3 * 0.9, f3 * 0.03, 0.3, seat)
	for s in [-0.75, 0.75]:
		_box_st(st, o + d3 * s + Vector3.UP * 0.22, d3 * 0.04, f3 * 0.2, 0.22, leg)


## Parallelepipedo orientato: centro, semiassi orizzontali ax/az e semialtezza hy.
func _box_st(st: SurfaceTool, c: Vector3, ax: Vector3, az: Vector3, hy: float, col: Color) -> void:
	st.set_color(col)
	var up := Vector3.UP * hy
	var faces_def := [[ax, az, up], [-ax, az, up], [az, ax, up], [-az, ax, up], [up, ax, az], [-up, ax, az]]
	for fd in faces_def:
		var n: Vector3 = fd[0]
		var u: Vector3 = fd[1]
		var v: Vector3 = fd[2]
		var cc: Vector3 = c + n
		var nn := n.normalized()
		st.set_normal(nn)
		_tri_n(st, cc - u - v, cc + u - v, cc + u + v, nn)
		_tri_n(st, cc - u - v, cc + u + v, cc - u + v, nn)


func _poly_outline(st: SurfaceTool, poly: PackedVector2Array, inset: float, lift: float) -> void:
	var c := Vector2.ZERO
	for p in poly:
		c += p
	c /= poly.size()
	st.set_color(Color(0.92, 0.92, 0.88))
	var n := poly.size()
	for i in n:
		var a := poly[i].move_toward(c, inset)
		var b := poly[(i + 1) % n].move_toward(c, inset)
		var a2 := poly[i].move_toward(c, inset + 0.12)
		var b2 := poly[(i + 1) % n].move_toward(c, inset + 0.12)
		_tri_n(st, Vector3(a.x, height_at(a.x, a.y) + lift, a.y), Vector3(b.x, height_at(b.x, b.y) + lift, b.y),
				Vector3(b2.x, height_at(b2.x, b2.y) + lift, b2.y), Vector3.UP)
		_tri_n(st, Vector3(a.x, height_at(a.x, a.y) + lift, a.y), Vector3(b2.x, height_at(b2.x, b2.y) + lift, b2.y),
				Vector3(a2.x, height_at(a2.x, a2.y) + lift, a2.y), Vector3.UP)


## Rettangolo orientato di area minima che contiene il poligono: [centro, asse lungo u, asse v, mezza lunghezza, mezza larghezza].
func _min_rect(poly: PackedVector2Array) -> Array:
	var best := INF
	var res: Array = []
	for i in poly.size():
		var e := poly[(i + 1) % poly.size()] - poly[i]
		if e.length() < 0.5:
			continue
		var u := e.normalized()
		var v := Vector2(-u.y, u.x)
		var a0 := INF
		var a1 := -INF
		var b0 := INF
		var b1 := -INF
		for p in poly:
			a0 = minf(a0, p.dot(u))
			a1 = maxf(a1, p.dot(u))
			b0 = minf(b0, p.dot(v))
			b1 = maxf(b1, p.dot(v))
		var area := (a1 - a0) * (b1 - b0)
		if area < best:
			best = area
			var c := u * (a0 + a1) * 0.5 + v * (b0 + b1) * 0.5
			if a1 - a0 >= b1 - b0:
				res = [c, u, v, (a1 - a0) * 0.5, (b1 - b0) * 0.5]
			else:
				res = [c, v, -u, (b1 - b0) * 0.5, (a1 - a0) * 0.5]
	return res


## Riga bianca piatta da a a b (coordinate locali del campo: x lungo u, y lungo v).
func _court_line(st: SurfaceTool, r: Array, a: Vector2, b: Vector2, y: float, w := 0.12) -> void:
	var c: Vector2 = r[0]
	var u: Vector2 = r[1]
	var v: Vector2 = r[2]
	var pa := c + u * a.x + v * a.y
	var pb := c + u * b.x + v * b.y
	var d := (pb - pa).normalized()
	var n := Vector2(-d.y, d.x) * w * 0.5
	_tri_n(st, Vector3(pa.x + n.x, y, pa.y + n.y), Vector3(pb.x + n.x, y, pb.y + n.y), Vector3(pb.x - n.x, y, pb.y - n.y), Vector3.UP)
	_tri_n(st, Vector3(pa.x + n.x, y, pa.y + n.y), Vector3(pb.x - n.x, y, pb.y - n.y), Vector3(pa.x - n.x, y, pa.y - n.y), Vector3.UP)


func _court_rect(st: SurfaceTool, r: Array, x0: float, y0: float, x1: float, y1: float, y: float, fill := false) -> void:
	if fill:
		var c: Vector2 = r[0]
		var u: Vector2 = r[1]
		var v: Vector2 = r[2]
		var q := [c + u * x0 + v * y0, c + u * x1 + v * y0, c + u * x1 + v * y1, c + u * x0 + v * y1]
		var w: Array = []
		for p: Vector2 in q:
			w.append(Vector3(p.x, y, p.y))
		_tri_n(st, w[0], w[1], w[2], Vector3.UP)
		_tri_n(st, w[0], w[2], w[3], Vector3.UP)
		return
	_court_line(st, r, Vector2(x0, y0), Vector2(x1, y0), y)
	_court_line(st, r, Vector2(x1, y0), Vector2(x1, y1), y)
	_court_line(st, r, Vector2(x1, y1), Vector2(x0, y1), y)
	_court_line(st, r, Vector2(x0, y1), Vector2(x0, y0), y)


func _court_circle(st: SurfaceTool, r: Array, cx: float, rad: float, y: float, a0 := 0.0, a1 := TAU) -> void:
	var seg := 20
	for i in seg:
		var t0 := lerpf(a0, a1, float(i) / seg)
		var t1 := lerpf(a0, a1, float(i + 1) / seg)
		_court_line(st, r, Vector2(cx + cos(t0) * rad, sin(t0) * rad), Vector2(cx + cos(t1) * rad, sin(t1) * rad), y)


## Righe, porte, canestri, recinzione e fari dei campi sportivi (dal satellite del Centro Sportivo F. Taglioli).
func _sport_details(st: SurfaceTool, faces: PackedVector3Array, poly: PackedVector2Array, kind: String, lift: float) -> void:
	var r := _min_rect(poly)
	if r.is_empty():
		return
	var c: Vector2 = r[0]
	var u: Vector2 = r[1]
	var v: Vector2 = r[2]
	var hu: float = r[3]
	var hv: float = r[4]
	var base := height_at(c.x, c.y) + lift
	var y := base + 0.012
	var white := Color(0.94, 0.94, 0.90)
	var u3 := Vector3(u.x, 0, u.y)
	var v3 := Vector3(v.x, 0, v.y)
	var c3 := Vector3(c.x, base, c.y)
	match kind:
		"pitch":
			if hu * hv * 4.0 < 1500.0:
				st.set_color(white)
				_court_rect(st, r, -hu + 1.0, -hv + 1.0, hu - 1.0, hv - 1.0, y)
				return
			# fascia in terra rossa attorno al campo (sotto le righe e sotto i campi vicini)
			st.set_color(Color(0.70, 0.40, 0.28))
			for s: float in [-1.0, 1.0]:
				_court_rect(st, r, -hu - 4.0, s * hv, hu + 4.0, s * (hv + 4.0), base - 0.025, true)
				_court_rect(st, r, s * hu, -hv, s * (hu + 4.0), hv, base - 0.025, true)
			var ix := hu - 1.5
			var iy := hv - 1.5
			st.set_color(white)
			_court_rect(st, r, -ix, -iy, ix, iy, y)
			_court_line(st, r, Vector2(0, -iy), Vector2(0, iy), y)
			var cr := minf(9.15, iy * 0.35)
			_court_circle(st, r, 0.0, cr, y)
			var pw := minf(20.15, iy * 0.8)
			var gw := minf(9.15, iy * 0.4)
			for s: float in [-1.0, 1.0]:
				_court_rect(st, r, s * ix, -pw, s * (ix - 16.5), pw, y)
				_court_rect(st, r, s * ix, -gw, s * (ix - 5.5), gw, y)
				# lunetta dell'area di rigore (la parte fuori dall'area, verso il centro)
				if cr > 5.6:
					var half_a := acos(5.5 / cr)
					var mid := PI if s > 0 else 0.0
					_court_circle(st, r, s * (ix - 11.0), cr, y, mid - half_a, mid + half_a)
				# porta: due pali e traversa
				for side: float in [-1.0, 1.0]:
					_box_st(st, c3 + u3 * (s * (ix + 0.3)) + v3 * (side * 3.66) + Vector3.UP * 1.22,
							u3 * 0.06, v3 * 0.06, 1.22, white)
				_box_st(st, c3 + u3 * (s * (ix + 0.3)) + Vector3.UP * 2.4, u3 * 0.06, v3 * 3.72, 0.06, white)
			# recinzione verde e fari ai quattro angoli
			var fence := Color(0.20, 0.32, 0.22)
			for s: float in [-1.0, 1.0]:
				var t := -hu - 4.0
				while t <= hu + 4.0:
					_box_st(st, c3 + u3 * t + v3 * (s * (hv + 4.2)) + Vector3.UP * 2.0, u3 * 0.05, v3 * 0.05, 2.0, fence)
					t += 3.0
				_box_st(st, c3 + v3 * (s * (hv + 4.2)) + Vector3.UP * 3.95, u3 * (hu + 4.0), v3 * 0.04, 0.04, fence)
				_box_st(st, c3 + v3 * (s * (hv + 4.2)) + Vector3.UP * 1.2, u3 * (hu + 4.0), v3 * 0.03, 0.03, fence)
				for e: float in [-1.0, 1.0]:
					var fp := c3 + u3 * (e * (hu + 5.0)) + v3 * (s * (hv + 5.0))
					_box_st(st, fp + Vector3.UP * 8.0, u3 * 0.18, v3 * 0.18, 8.0, Color(0.55, 0.56, 0.58))
					_box_st(st, fp + Vector3.UP * 16.2 - (u3 * e + v3 * s) * 0.3, u3 * 0.7, v3 * 0.7, 0.35, Color(0.85, 0.86, 0.80))
		"basket", "court":
			var ix := hu - 0.8
			var iy := hv - 0.8
			if kind == "basket":
				st.set_color(Color(0.58, 0.70, 0.80))  # aree azzurre sotto i canestri
				for s: float in [-1.0, 1.0]:
					_court_rect(st, r, s * ix, -2.45, s * (ix - 5.8), 2.45, y - 0.004, true)
			st.set_color(white)
			_court_rect(st, r, -ix, -iy, ix, iy, y)
			_court_line(st, r, Vector2(0, -iy), Vector2(0, iy), y)
			_court_circle(st, r, 0.0, 1.8, y)
			for s: float in [-1.0, 1.0]:
				_court_rect(st, r, s * ix, -2.45, s * (ix - 5.8), 2.45, y)
				if s > 0:
					_court_circle(st, r, s * (ix - 5.8), 1.8, y, PI * 0.5, PI * 1.5)
				else:
					_court_circle(st, r, s * (ix - 5.8), 1.8, y, -PI * 0.5, PI * 0.5)
				# canestro: palo, tabellone, ferro arancione
				var bp := c3 + u3 * (s * (ix + 0.6))
				_box_st(st, bp + Vector3.UP * 1.6, u3 * 0.08, v3 * 0.08, 1.6, Color(0.30, 0.32, 0.36))
				_box_st(st, bp - u3 * s * 0.9 + Vector3.UP * 3.3, u3 * 0.03, v3 * 0.9, 0.5, white)
				_box_st(st, bp - u3 * s * 1.25 + Vector3.UP * 3.05, u3 * 0.23, v3 * 0.23, 0.02, Color(0.90, 0.40, 0.10))
			if kind == "court":
				# rete da pallavolo a centrocampo
				for side: float in [-1.0, 1.0]:
					_box_st(st, c3 + v3 * (side * (iy + 0.4)) + Vector3.UP * 1.2, u3 * 0.05, v3 * 0.05, 1.2, Color(0.30, 0.32, 0.36))
				_box_st(st, c3 + Vector3.UP * 2.1, u3 * 0.01, v3 * (iy + 0.4), 0.4, Color(0.15, 0.15, 0.15))
		"skate":
			# rampe e box in cemento grigio, calpestabili
			var grey := Color(0.62, 0.63, 0.62)
			var ramps := [[-0.55, 0.0, 1.0], [0.55, 0.0, -1.0], [0.0, 0.45, 0.0]]
			for rp: Array in ramps:
				var p := c + u * (hu * float(rp[0])) + v * (hv * float(rp[1]))
				var dirv: float = rp[2]
				if dirv == 0.0:
					_box_st(st, Vector3(p.x, base + 0.3, p.y), u3 * 2.0, v3 * 0.9, 0.3, grey)
					faces.append_array(_box_faces(Vector3(p.x, base + 0.3, p.y), u3 * 2.0, v3 * 0.9, 0.3))
					continue
				# piano inclinato: sale verso il bordo corto
				var w := v * 2.5
				var lo := p - u * dirv * 2.0
				var hi := p + u * dirv * 1.0
				var q0 := Vector3(lo.x - w.x, base, lo.y - w.y)
				var q1 := Vector3(lo.x + w.x, base, lo.y + w.y)
				var q2 := Vector3(hi.x + w.x, base + 1.2, hi.y + w.y)
				var q3 := Vector3(hi.x - w.x, base + 1.2, hi.y - w.y)
				st.set_color(grey)
				var nn := (q1 - q0).cross(q3 - q0).normalized()
				if nn.y < 0:
					nn = -nn
				_tri_n(st, q0, q1, q2, nn)
				_tri_n(st, q0, q2, q3, nn)
				faces.append_array([q0, q1, q2, q0, q2, q3])
				var top := Vector3(hi.x, base + 0.6, hi.y) + u3 * dirv * 0.5
				_box_st(st, top, u3 * 0.5, v3 * 2.5, 0.6, grey)
				faces.append_array(_box_faces(top, u3 * 0.5, v3 * 2.5, 0.6))


func _box_faces(c: Vector3, ax: Vector3, az: Vector3, hy: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	var up := Vector3.UP * hy
	for fd: Array in [[ax, az, up], [-ax, az, up], [az, ax, up], [-az, ax, up], [up, ax, az]]:
		var n: Vector3 = fd[0]
		var uu: Vector3 = fd[1]
		var vv: Vector3 = fd[2]
		var cc := c + n
		out.append_array([cc - uu - vv, cc + uu - vv, cc + uu + vv, cc - uu - vv, cc + uu + vv, cc - uu + vv])
	return out


func _dist_to_poly(q: Vector2, poly: PackedVector2Array) -> float:
	var best := INF
	for i in poly.size():
		var cp := Geometry2D.get_closest_point_to_segment(q, poly[i], poly[(i + 1) % poly.size()])
		best = minf(best, q.distance_to(cp))
	return best


# ====================================================================== edifici

const BUILDING_TILE := 150.0  # metri: edifici raggruppati per riquadro (vedi _build_terrain)


func _build_buildings(buildings: Array) -> void:
	var tiles := {}  # riquadro -> [muri, tetti]
	var faces := PackedVector3Array()
	for b in buildings:
		var c := Vector2.ZERO
		for p in b[0]:
			c += p
		c /= maxi(1, b[0].size())
		var key := Vector2i(floori(c.x / BUILDING_TILE), floori(c.y / BUILDING_TILE))
		if not tiles.has(key):
			tiles[key] = [_new_st(), _new_st()]
		if _add_building(b[0], b[1], b[2], tiles[key][0], tiles[key][1], faces):
			building_count += 1
	for key in tiles:
		_commit(tiles[key][0], true, "Muri")
		_commit(tiles[key][1], true, "Tetti")
	if faces.size() > 0:
		var body := StaticBody3D.new()
		body.name = "EdificiCollisioni"
		body.collision_layer = 1 | 4  # layer 3: la telecamera evita gli edifici
		var cs := CollisionShape3D.new()
		var shape := ConcavePolygonShape3D.new()
		shape.backface_collision = true
		shape.set_faces(faces)
		cs.shape = shape
		body.add_child(cs)
		add_child(body)


## Tribuna: file di gradoni in cemento che salgono allontanandosi dal campo piu' vicino, con
## fianchi a scalini, muro di schiena e ringhiera in cima. Con la scheda "stand_roof" ha anche
## una tettoia su pilastri (tribuna coperta del Centro Sportivo Comunale).
func _grandstand(poly: PackedVector2Array, id: int, walls: SurfaceTool, roofs: SurfaceTool,
		faces: PackedVector3Array) -> void:
	var r := _min_rect(poly)
	if r.is_empty():
		return
	var c: Vector2 = r[0]
	var u: Vector2 = r[1]
	var v: Vector2 = r[2]
	var hu: float = r[3]
	var hv: float = r[4]
	# il fronte (gradino piu' basso) guarda il campo piu' vicino
	var best := INF
	var pitch := c - v
	for sc in _sport_centers:
		var d := sc.distance_to(c)
		if d < best:
			best = d
			pitch = sc
	if (pitch - c).dot(v) > 0.0:
		v = -v  # v punta dal fronte (lato campo) verso il retro
	var y0 := INF
	for p in poly:
		y0 = minf(y0, height_at(p.x, p.y))
	var ov: Dictionary = _overrides.get(str(id), {})
	var concrete := Color(0.70, 0.69, 0.66)
	var seat := Color(0.62, 0.61, 0.58)
	var tiers := clampi(int(hv * 2.0 / 1.0), 3, 10)
	var depth := hv * 2.0 / tiers
	var rise := 0.42
	var u3 := Vector3(u.x, 0, u.y)
	var v3 := Vector3(v.x, 0, v.y)
	var front := Vector3(c.x, y0, c.y) - v3 * hv
	var ext := u3 * hu
	for i in tiers:
		var yt := y0 + rise * (i + 1)
		var f0 := front + v3 * (depth * i)
		var f1 := f0 + v3 * depth
		# alzata (verso il campo) e pedata
		walls.set_color(concrete)
		var a0 := f0 - ext + Vector3(0, yt - rise - f0.y, 0)
		var b0 := f0 + ext + Vector3(0, yt - rise - f0.y, 0)
		var a1 := f0 - ext + Vector3(0, yt - f0.y, 0)
		var b1 := f0 + ext + Vector3(0, yt - f0.y, 0)
		if i == 0:
			a0.y = y0 - 0.3
			b0.y = y0 - 0.3
		walls.set_normal(-v3)
		_tri_n(walls, a0, b0, b1, -v3)
		_tri_n(walls, a0, b1, a1, -v3)
		walls.set_color(seat if i % 2 == 0 else concrete)
		var c0 := f1 - ext + Vector3(0, yt - f1.y, 0)
		var c1 := f1 + ext + Vector3(0, yt - f1.y, 0)
		walls.set_normal(Vector3.UP)
		_tri_n(walls, a1, b1, c1, Vector3.UP)
		_tri_n(walls, a1, c1, c0, Vector3.UP)
		faces.append_array([a0, b0, b1, a0, b1, a1, a1, b1, c1, a1, c1, c0])
		# fianchi a scalini
		walls.set_color(concrete.darkened(0.08))
		for s: float in [-1.0, 1.0]:
			var e := u3 * (hu * s)
			var q0 := front + e + v3 * (depth * i) + Vector3(0, y0 - 0.3 - front.y, 0)
			var q1 := front + e + v3 * (depth * (i + 1)) + Vector3(0, y0 - 0.3 - front.y, 0)
			var q2 := q1 + Vector3(0, yt - (y0 - 0.3), 0)
			var q3 := q0 + Vector3(0, yt - (y0 - 0.3), 0)
			walls.set_normal(u3 * s)
			_tri_n(walls, q0, q1, q2, u3 * s)
			_tri_n(walls, q0, q2, q3, u3 * s)
			faces.append_array([q0, q1, q2, q0, q2, q3])
	# schiena e ringhiera
	var top := y0 + rise * tiers
	var back := front + v3 * (hv * 2.0)
	var k0 := back - ext + Vector3(0, y0 - 0.3 - back.y, 0)
	var k1 := back + ext + Vector3(0, y0 - 0.3 - back.y, 0)
	var k2 := back + ext + Vector3(0, top + 0.1 - back.y, 0)
	var k3 := back - ext + Vector3(0, top + 0.1 - back.y, 0)
	walls.set_color(concrete.darkened(0.1))
	walls.set_normal(v3)
	_tri_n(walls, k0, k1, k2, v3)
	_tri_n(walls, k0, k2, k3, v3)
	faces.append_array([k0, k1, k2, k0, k2, k3])
	var railc := Color(0.25, 0.30, 0.28)
	var rb := Vector3(back.x, top + 1.0, back.z) - v3 * 0.1
	_box_st(walls, rb, u3 * hu, v3 * 0.03, 0.03, railc)
	var t := -hu
	while t <= hu + 0.01:
		_box_st(walls, Vector3(back.x, top + 0.5, back.z) - v3 * 0.1 + u3 * t, u3 * 0.03, v3 * 0.03, 0.5, railc)
		t += 2.0
	if ov.get("stand_roof", false):
		# tettoia a sbalzo verso il campo, su pilastri lungo la schiena
		var ry := top + 3.2
		var rf := front + v3 * (-0.5)
		var r0 := Vector3(back.x, ry + 0.4, back.z) - ext
		var r1 := Vector3(back.x, ry + 0.4, back.z) + ext
		var r2 := Vector3(rf.x, ry, rf.z) + ext
		var r3 := Vector3(rf.x, ry, rf.z) - ext
		roofs.set_color(Color(0.55, 0.57, 0.60))
		roofs.set_normal(Vector3.UP)
		_tri_n(roofs, r0, r1, r2, Vector3.UP)
		_tri_n(roofs, r0, r2, r3, Vector3.UP)
		roofs.set_normal(Vector3.DOWN)
		_tri_n(roofs, r0, r2, r1, Vector3.DOWN)
		_tri_n(roofs, r0, r3, r2, Vector3.DOWN)
		var np := maxi(2, int(hu * 2.0 / 5.0) + 1)
		for i in np:
			var tp := lerpf(-hu + 0.3, hu - 0.3, float(i) / (np - 1))
			var pc := Vector3(back.x, 0, back.z) + u3 * tp + v3 * 0.2
			_box_st(walls, Vector3(pc.x, (y0 + ry + 0.4) * 0.5, pc.z), u3 * 0.15, v3 * 0.15, (ry + 0.4 - y0) * 0.5, Color(0.55, 0.56, 0.58))


## Stili ripresi da Street View: intonaco colorato (il piu' comune), condominio anni '70 chiaro
## con balconi continui, villetta in mattoni, casa vecchia in sasso.
const CONDO_COLORS := [Color(0.86, 0.85, 0.80), Color(0.80, 0.78, 0.72), Color(0.88, 0.84, 0.72)]
const BRICK := Color(0.58, 0.31, 0.22)
const STONE := Color(0.56, 0.52, 0.46)
const FRAME := Color(0.91, 0.89, 0.83)
const DOOR := Color(0.33, 0.20, 0.12)
const RAILING_BROWN := Color(0.32, 0.20, 0.13)


func _add_building(pts: PackedVector2Array, tags: Dictionary, id: int,
		walls: SurfaceTool, roofs: SurfaceTool, faces: PackedVector3Array) -> bool:
	var poly := _clean_poly(pts)
	if poly.size() < 3:
		return false
	var idx := Geometry2D.triangulate_polygon(poly)
	if idx.is_empty():
		return false

	var rng := RandomNumberGenerator.new()
	rng.seed = id
	var btype: String = tags["building"]
	if btype == "grandstand":
		_grandstand(poly, id, walls, roofs, faces)  # tribune: gradoni, non un edificio chiuso
		return true
	var is_bell: bool = btype == "bell_tower" or tags.get("tower:type") == "bell_tower"
	var is_church := btype in ["church", "chapel", "cathedral"]
	var is_industrial := btype in ["industrial", "warehouse", "supermarket"]
	var area := absf(_signed_area(poly))
	# le costruzioni minuscole (box, casotti, rimesse) restano basse e senza finestre
	var is_small: bool = btype in SMALL_BUILDINGS or (area < 25.0 and btype in ["yes", "house"])
	var is_plain := is_small or btype in ["ruins", "transformer_tower"]

	# altezza in base alla superficie (OSM qui non indica il numero di piani)
	var h := rng.randf_range(6.0, 9.5)  # 60-150 m2: due o tre piani
	if area < 60.0:
		h = rng.randf_range(3.2, 4.2) if rng.randf() < 0.7 else rng.randf_range(6.0, 6.8)
	elif area >= 400.0 and not is_industrial:
		h = rng.randf_range(9.5, 13.0)
	elif area >= 150.0 and not is_industrial:
		h = rng.randf_range(8.5, 12.5)  # palazzine
	if tags.has("height"):
		h = maxf(3.0, String(tags["height"]).to_float())
	elif tags.has("building:levels"):
		h = maxf(1.0, String(tags["building:levels"]).to_float()) * 3.0 + 0.8
	elif is_bell:
		h = 26.0
	elif is_church:
		h = maxf(h, 12.0)
	elif is_industrial:
		h = rng.randf_range(6.0, 8.0)
	elif btype == "ruins":
		h = 3.0
	elif btype == "transformer_tower":
		h = 8.0
	elif is_small:
		h = rng.randf_range(2.6, 3.4)

	# scheda da Street View (se c'e')
	var ov: Dictionary = _overrides.get(str(id), {})
	if ov.has("floors"):
		h = float(ov["floors"]) * 3.0 + 0.8
		if ov.get("shops", false) or ov.has("portico"):
			h += 0.5

	# stile
	var style := "plaster"
	if is_bell or is_church or btype == "ruins":
		style = "sandstone"
	elif is_industrial:
		style = "industrial"
	elif is_plain:
		style = "plain"
	else:
		var r := rng.randf()
		if area > 250.0 and h >= 9.5 and r < 0.5:
			style = "condo"
		elif r < 0.12:
			style = "brick"
		elif r < 0.24 and h < 10.5:
			style = "stone"

	var wall_col: Color = WALL_COLORS[rng.randi() % WALL_COLORS.size()]
	match style:
		"sandstone": wall_col = SANDSTONE
		"industrial": wall_col = Color(0.72, 0.72, 0.70)
		"condo": wall_col = CONDO_COLORS[rng.randi() % CONDO_COLORS.size()]
		"brick": wall_col = BRICK
		"stone": wall_col = STONE
	if btype == "transformer_tower":
		wall_col = Color(0.85, 0.84, 0.80)
	var shutter := SHUTTER_BROWN if rng.randf() < 0.75 else SHUTTER_GREEN
	if rng.randf() < 0.15 or style == "condo":
		shutter = Color(0, 0, 0, 0)  # senza persiane (i condomini hanno le tapparelle)
	var railing := RAILING_BROWN if style == "condo" or rng.randf() < 0.3 else RAILING
	if ov.has("style"):
		style = ov["style"]
		if style == "stone":
			wall_col = STONE
		elif style == "wood":
			is_plain = true
	if ov.has("color"):
		var oc: Array = ov["color"]
		wall_col = Color(oc[0], oc[1], oc[2])
	match String(ov.get("shutters", "")):
		"brown": shutter = SHUTTER_BROWN
		"green": shutter = SHUTTER_GREEN
		"white": shutter = Color(0.90, 0.90, 0.88)
		"none", "roller": shutter = Color(0, 0, 0, 0)

	# quota: pareti dal punto piu' basso, piani a partire dal punto piu' alto
	var n := poly.size()
	var g_min := INF
	var g_max := -INF
	for p in poly:
		var gh := height_at(p.x, p.y)
		g_min = minf(g_min, gh)
		g_max = maxf(g_max, gh)
	var floor0 := g_max
	var bottom := g_min - 0.6
	var top := floor0 + h

	# negozi al piano terra se affaccia su una strada carrabile ed e' abbastanza alto
	var near_road := false
	for p in poly:
		if _road_cells.has(Vector2i(floori(p.x / CELL), floori(p.y / CELL))):
			near_road = true
			break
	var residential := style in ["plaster", "condo", "brick", "stone"]
	var in_centre := Vector2(spawn_point.x, spawn_point.z).distance_to(poly[0]) < 170.0
	var shops: bool = residential and h >= 8.0 and near_road \
			and ((in_centre and rng.randf() < 0.35) or tags.has("shop") or tags.has("amenity"))
	var balconies: bool = style == "condo" or (residential and h >= 8.5 and rng.randf() < 0.55)
	var awning: Color = AWNINGS[rng.randi() % AWNINGS.size()] if rng.randf() < 0.5 else Color(0, 0, 0, 0)
	if ov.has("shops"):
		shops = ov["shops"]
		awning = Color(0, 0, 0, 0)
	if ov.has("balconies"):
		balconies = ov["balconies"]
	if ov.has("awning"):
		var aw: Array = ov["awning"]
		awning = Color(aw[0], aw[1], aw[2])
	var bpois: Array = _pois_by_building.get(id, [])
	if not bpois.is_empty() and not is_church and not is_bell:
		shops = true
	var portico: String = ov.get("portico", "")
	var portico_street: String = ov.get("portico_street", "")
	# tettoia sporgente (es. "wood": pilastri in cemento, puntoni e travetti in legno) sul lato indicato
	var canopy: String = ov.get("canopy", "")
	var cs: Array = ov.get("canopy_side", [0.0, 1.0])
	var canopy_side := Vector2(float(cs[0]), float(cs[1])).normalized()
	var front_street: String = ov.get("front_street", portico_street)
	var opts := {
		"roller": ov.get("shutters", "") == "roller",
		"garage": ov.get("ground", "") == "garage",
		"frames": STONE.lightened(0.15) if ov.get("frames", "") == "stone" else Color(0, 0, 0, 0),
		"skip_ground": false,
		"rng": rng,
		# serramenti: legno scuro con le persiane marroni, altrimenti bianchi
		"sash": Color(0.36, 0.24, 0.15) if shutter == SHUTTER_BROWN and rng.randf() < 0.55 else Color(0.90, 0.89, 0.86),
	}
	var base_stone: bool = ov.get("base", "") == "stone"
	var want_flag: bool = ov.get("flag", false)
	for bp in bpois:
		if bp.get("kind", "") == "carabinieri":
			want_flag = true  # tricolore sulla facciata della stazione
	var door_done := shops or portico != ""
	var cornice_col := wall_col.lightened(0.3) if style != "stone" else STONE.darkened(0.15)
	# chiesa: portone e rosone sul lato che guarda la piazza
	var facade_edge := -1
	if ov.get("oculus", false) and not _plaza_centers.is_empty():
		var best_fd := INF
		for i in poly.size():
			var ea := poly[i]
			var eb := poly[(i + 1) % poly.size()]
			var eo := Vector2((eb - ea).y, -(eb - ea).x).normalized()
			if Geometry2D.is_point_in_polygon((ea + eb) * 0.5 + eo * 0.05, poly):
				eo = -eo
			var probe := (ea + eb) * 0.5 + eo * 6.0
			for pc in _plaza_centers:
				if probe.distance_to(pc) < best_fd:
					best_fd = probe.distance_to(pc)
					facade_edge = i

	var centroid := Vector2.ZERO
	for i in n:
		centroid += poly[i]
		_mark(poly[i], 1, _occupied)
		var a := poly[i]
		var b := poly[(i + 1) % n]
		var d := b - a
		if d.length_squared() < 0.0001:
			continue
		var out := Vector2(d.y, -d.x).normalized()
		if Geometry2D.is_point_in_polygon((a + b) * 0.5 + out * 0.05, poly):
			out = -out
		var nrm := Vector3(out.x, 0, out.y)
		var seg_len := a.distance_to(b)
		var dir := d / seg_len
		var edge_ground := maxf(height_at(a.x, a.y), height_at(b.x, b.y))
		var mid_probe := (a + b) * 0.5 + out * 4.0
		var faces_road := _road_cells.has(Vector2i(floori(mid_probe.x / CELL), floori(mid_probe.y / CELL)))
		var street := street_name_at(Vector3(mid_probe.x, 0, mid_probe.y)) if faces_road else ""
		# ogni facciata parte dalla quota della propria strada: sul lato a valle compaiono piani in piu'
		# (seminterrati, garage, negozi a livello strada) invece di vetrine sospese nel vuoto
		var floor_e := minf(floor0, edge_ground)
		var h_e := top - floor_e
		var portico_here := portico != "" and faces_road and seg_len > 4.0 \
				and (portico_street == "" or street == portico_street)
		walls.set_color(wall_col)
		walls.set_normal(nrm)
		if portico_here:
			# il piano terra rientra: si cammina sotto il portico
			var ph := floor_e + 3.3
			_wall_band(walls, faces, a, b, nrm, bottom, floor_e)
			_wall_band(walls, faces, a, b, nrm, ph, top)
			_portico(walls, faces, a, dir, out, seg_len, floor_e, ph, wall_col, portico)
		else:
			_wall_band(walls, faces, a, b, nrm, bottom, top)
		if canopy != "" and seg_len > 6.0 and out.dot(canopy_side) > 0.6:
			_canopy(walls, faces, a, dir, out, seg_len, floor_e, minf(top - 0.3, floor_e + 3.7))
		if is_plain:
			continue
		opts["skip_ground"] = portico_here
		# basamento in pietra a vista, oppure zoccolo; cornicione sotto il tetto
		if base_stone:
			_wall_quad(walls, a, dir, out * 0.04, 0.0, seg_len, bottom, floor_e + 3.0, STONE)
			_wall_quad(walls, a, dir, out * 0.06, 0.0, seg_len, floor_e + 2.95, floor_e + 3.15, STONE.lightened(0.2))
		elif style != "stone":
			_wall_quad(walls, a, dir, out * 0.03, 0.0, seg_len, bottom, edge_ground + 0.6, PLINTH)
		if want_flag and faces_road and seg_len > 5.0 and h_e > 7.0:
			_flag(a + dir * seg_len * 0.5, out, floor_e + 6.6)
			want_flag = false
		if i == facade_edge:
			_church_front(walls, a, dir, out, seg_len, floor_e, h_e)
		if style != "industrial":
			_wall_quad(walls, a, dir, out * 0.1, -0.1, seg_len + 0.1, top - 0.4, top, cornice_col)
			# pluviale in rame (o lamiera) all'inizio della facciata
			if seg_len > 5.0 and not is_church and not is_bell:
				var pipe := Color(0.52, 0.34, 0.22) if (id & 1) == 0 else Color(0.55, 0.55, 0.53)
				_wall_box(walls, a, dir, out, 0.25, 0.35, bottom + 0.6, top - 0.2, 0.03, 0.13, pipe)
				_wall_box(walls, a, dir, out, 0.20, 0.40, top - 0.4, top - 0.2, 0.0, 0.18, pipe)
		# aperture
		if is_bell:
			# cella campanaria ad arco con persiane verdi e orologio bianco (come nelle foto del campanile)
			var louver := Color(0.20, 0.38, 0.28)
			_wall_quad(walls, a, dir, out * 0.05, seg_len * 0.5 - 0.7, seg_len * 0.5 + 0.7, top - 5.0, top - 1.8, louver)
			_wall_disc(walls, a + dir * seg_len * 0.5, out * 0.06, dir, top - 1.8, 0.7, louver)
			_wall_quad(walls, a, dir, out * 0.08, -0.1, seg_len + 0.1, top - 5.6, top - 5.2, SANDSTONE.darkened(0.15))
			_wall_disc(walls, a + dir * seg_len * 0.5, out * 0.08, dir, top - 7.4, 1.0, Color(0.93, 0.93, 0.90))
			_wall_disc(walls, a + dir * seg_len * 0.5, out * 0.1, dir, top - 7.4, 0.08, Color(0.1, 0.1, 0.1))
		elif is_church:
			_church_windows(walls, a, dir, out, seg_len, floor_e, h_e)
		else:
			# negozi e portone solo sulle facciate che danno su una strada (al livello di quella strada);
			# se la scheda indica la via principale, le vetrine stanno su quella
			var shop_here: bool = shops and faces_road and (front_street == "" or street == front_street)
			var want_door := not door_done and seg_len > 4.0 and faces_road
			if _facade(walls, a, dir, out, seg_len, floor_e, h_e, shutter, style, shop_here, balconies,
					awning, railing, want_door, opts):
				door_done = true
	centroid /= n
	if is_bell:
		bell_tower = Vector3(centroid.x, top - 5.0, centroid.y)  # cella campanaria (per il suono)
	for poi in bpois:
		_shop_sign(poly, poi, floor0, h)

	# tetto
	if btype == "ruins":
		return true
	var roof_col := ROOF_COLOR if rng.randf() < 0.8 else ROOF_COLOR_DARK
	var roof_kind: String = ov.get("roof", "")
	if is_industrial or roof_kind == "flat" or (n > 14 and area > 900.0 and roof_kind == ""):
		roofs.set_color(FLAT_ROOF if is_industrial else roof_col)
		roofs.set_normal(Vector3.UP)
		for i in range(0, idx.size(), 3):
			var tri := PackedVector3Array()
			for k in 3:
				var p := poly[idx[i + k]]
				tri.append(Vector3(p.x, top, p.y))
			_tri_n(roofs, tri[0], tri[1], tri[2], Vector3.UP)
			faces.append_array(tri)
		return true
	var parts: Array = [poly] if _is_convex(poly) else Geometry2D.decompose_polygon_in_convex(poly)
	var gable := rng.randf() < 0.3 and not is_bell and not is_church
	if roof_kind == "gable":
		gable = true
	elif roof_kind == "hip":
		gable = false
	for part in parts:
		_roof_part(roofs, walls, part, top, roof_col, wall_col, is_bell, gable or is_church, faces, {
			"extras": residential and not is_church and not is_bell and h >= 4.0,
			"rafters": style in ["plaster", "stone", "brick"] and rng.randf() < 0.55,
			"pipe": Color(0.52, 0.34, 0.22) if (id & 1) == 0 else Color(0.55, 0.55, 0.53),
			"seed": id,
		})
	return true


## Fascia di parete piena lungo a-b, da y0 a y1 (grafica + collisione).
func _wall_band(st: SurfaceTool, faces: PackedVector3Array, a: Vector2, b: Vector2, nrm: Vector3,
		y0: float, y1: float) -> void:
	if y1 - y0 < 0.01:
		return
	var a0 := Vector3(a.x, y0, a.y)
	var b0 := Vector3(b.x, y0, b.y)
	var a1 := Vector3(a.x, y1, a.y)
	var b1 := Vector3(b.x, y1, b.y)
	st.set_normal(nrm)
	_tri_n(st, a0, b0, b1, nrm)
	_tri_n(st, a0, b1, a1, nrm)
	faces.append_array([a0, b0, b1, a0, b1, a1])


## Portico: parete di fondo rientrata di 2.4 m (in ombra, con vetrine), soffitto, pilastri
## sul filo della facciata e, per i portici ad archi, raccordi triangolari sotto la trave.
func _portico(st: SurfaceTool, faces: PackedVector3Array, a: Vector2, dir: Vector2, out: Vector2,
		seg_len: float, floor0: float, ph: float, wall_col: Color, kind: String) -> void:
	var depth := 2.4
	var back := a - out * depth
	var bb := back + dir * seg_len
	var o3 := Vector3(out.x, 0, out.y)
	# fondo del portico con vetrine
	st.set_color(wall_col.darkened(0.35))
	_wall_band(st, faces, back, bb, o3, floor0 - 0.1, ph)
	var cols := maxi(1, int(seg_len / 3.4))
	for c in cols:
		var t := (c + 0.5) * seg_len / cols
		_wall_quad(st, back, dir, out * 0.05, t - 1.0, t + 1.0, floor0 + 0.1, floor0 + 2.5, GLASS)
	# pavimento e soffitto
	var e := a + dir * seg_len
	st.set_color(Color(0.62, 0.58, 0.52))
	st.set_normal(Vector3.UP)
	var f0 := Vector3(back.x, floor0 + 0.02, back.y)
	var f1 := Vector3(bb.x, floor0 + 0.02, bb.y)
	var f2 := Vector3(e.x, floor0 + 0.02, e.y)
	var f3 := Vector3(a.x, floor0 + 0.02, a.y)
	_tri_n(st, f0, f1, f2, Vector3.UP)
	_tri_n(st, f0, f2, f3, Vector3.UP)
	faces.append_array([f0, f1, f2, f0, f2, f3])
	st.set_color(wall_col.lightened(0.15))
	st.set_normal(Vector3.DOWN)
	var c0 := Vector3(back.x, ph, back.y)
	var c1 := Vector3(bb.x, ph, bb.y)
	var c2 := Vector3(e.x, ph, e.y)
	var c3 := Vector3(a.x, ph, a.y)
	_tri_n(st, c0, c1, c2, Vector3.DOWN)
	_tri_n(st, c0, c2, c3, Vector3.DOWN)
	# trave sul fronte
	st.set_color(wall_col)
	_wall_quad(st, a, dir, out * 0.01, 0.0, seg_len, ph - 0.6, ph, wall_col)
	# pilastri
	var n := maxi(2, int(seg_len / 3.6) + 1)
	var pcol := STONE.lightened(0.1) if kind == "pillars" else wall_col.lightened(0.05)
	for i in n:
		var t := clampf(seg_len * i / (n - 1), 0.3, seg_len - 0.3)
		var center := a + dir * t - out * 0.3
		_pillar(st, faces, center, dir, out, 0.55, floor0 - 0.3, ph - 0.6, pcol)
		if kind == "arches" and i < n - 1:
			var t2 := clampf(seg_len * (i + 1) / (n - 1), 0.3, seg_len - 0.3)
			var span := t2 - t
			st.set_color(wall_col)
			for side in [0, 1]:
				var x0 := t + 0.28 if side == 0 else t2 - 0.28
				var x1 := t + span * 0.3 if side == 0 else t2 - span * 0.3
				var p0 := a + dir * x0 + out * 0.01
				var p1 := a + dir * x1 + out * 0.01
				var tri_n3 := o3
				st.set_normal(tri_n3)
				_tri_n(st, Vector3(p0.x, ph - 0.6, p0.y), Vector3(p1.x, ph - 0.6, p1.y),
						Vector3(p0.x, ph - 0.6 - span * 0.28, p0.y), tri_n3)


## Tettoia sporgente lungo la facciata a-(a+dir*seg_len): falda in legno scuro inclinata verso l'esterno,
## pilastri in cemento sul filo esterno, trave e travetti in legno, puntoni diagonali (come in Via Bosco dei Grilli).
func _canopy(st: SurfaceTool, faces: PackedVector3Array, a: Vector2, dir: Vector2, out: Vector2,
		seg_len: float, floor0: float, y_wall: float) -> void:
	var depth := 3.2
	var y_out := y_wall - 0.5
	var wood := Color(0.45, 0.30, 0.18)
	var o3 := Vector3(out.x, 0, out.y)
	var d3 := Vector3(dir.x, 0, dir.y)
	var b := a + dir * seg_len
	var ao := a + out * depth
	var bo := b + out * depth
	# falda: sopra (copertura) e sotto (assito in legno), entrambe visibili
	var r0 := Vector3(a.x, y_wall, a.y)
	var r1 := Vector3(b.x, y_wall, b.y)
	var r2 := Vector3(bo.x, y_out, bo.y)
	var r3 := Vector3(ao.x, y_out, ao.y)
	var up := (r1 - r0).cross(r3 - r0).normalized()
	if up.y < 0:
		up = -up
	st.set_color(Color(0.36, 0.24, 0.16))
	_tri_n(st, r0, r1, r2, up)
	_tri_n(st, r0, r2, r3, up)
	st.set_color(wood)
	var dn := Vector3(r0.x, r0.y - 0.04, r0.z)
	_tri_n(st, dn, Vector3(r1.x, r1.y - 0.04, r1.z), Vector3(r2.x, r2.y - 0.04, r2.z), -up)
	_tri_n(st, dn, Vector3(r2.x, r2.y - 0.04, r2.z), Vector3(r3.x, r3.y - 0.04, r3.z), -up)
	faces.append_array([r0, r1, r2, r0, r2, r3])
	# trave di bordo
	var mid := (ao + bo) * 0.5
	_box_st(st, Vector3(mid.x, y_out - 0.15, mid.y) - o3 * 0.2, d3 * (seg_len * 0.5), o3 * 0.12, 0.15, wood)
	# travetti ogni 1.2 m
	var t := 0.6
	while t < seg_len:
		var p := a + dir * t + out * (depth * 0.5)
		_box_st(st, Vector3(p.x, (y_wall + y_out) * 0.5 - 0.12, p.y), d3 * 0.06, o3 * (depth * 0.5), 0.07, wood)
		t += 1.2
	# pilastri in cemento e puntoni diagonali in legno verso il muro
	var n := maxi(2, int(seg_len / 5.0) + 1)
	for i in n:
		var tp := clampf(seg_len * i / (n - 1), 0.4, seg_len - 0.4)
		var pc := a + dir * tp + out * (depth - 0.25)
		_pillar(st, faces, pc, dir, out, 0.35, floor0 - 0.3, y_out - 0.3, Color(0.70, 0.69, 0.66))
		var p_lo := Vector3(pc.x, y_out - 1.1, pc.y)
		var w_hi := a + dir * tp + out * 0.05
		var p_hi := Vector3(w_hi.x, y_wall - 0.25, w_hi.y)
		var half := d3 * 0.07
		st.set_color(wood)
		for nn: Vector3 in [d3, -d3]:
			_tri_n(st, p_lo - half, p_lo + half, p_hi + half, nn)
			_tri_n(st, p_lo - half, p_hi + half, p_hi - half, nn)
	# pavimentazione sotto la tettoia
	st.set_color(Color(0.60, 0.58, 0.54))
	var f0 := Vector3(a.x, floor0 + 0.03, a.y)
	var f1 := Vector3(b.x, floor0 + 0.03, b.y)
	var f2 := Vector3(bo.x, floor0 + 0.03, bo.y)
	var f3 := Vector3(ao.x, floor0 + 0.03, ao.y)
	_tri_n(st, f0, f1, f2, Vector3.UP)
	_tri_n(st, f0, f2, f3, Vector3.UP)


func _pillar(st: SurfaceTool, faces: PackedVector3Array, c: Vector2, dir: Vector2, out: Vector2,
		size: float, y0: float, y1: float, col: Color) -> void:
	var hs := size * 0.5
	var corners := [c - dir * hs - out * hs, c + dir * hs - out * hs, c + dir * hs + out * hs, c - dir * hs + out * hs]
	st.set_color(col)
	for i in 4:
		var p: Vector2 = corners[i]
		var q: Vector2 = corners[(i + 1) % 4]
		var mid := (p + q) * 0.5 - c
		var n3 := Vector3(mid.x, 0, mid.y).normalized()
		var v0 := Vector3(p.x, y0, p.y)
		var v1 := Vector3(q.x, y0, q.y)
		var v2 := Vector3(q.x, y1, q.y)
		var v3 := Vector3(p.x, y1, p.y)
		st.set_normal(n3)
		_tri_n(st, v0, v1, v2, n3)
		_tri_n(st, v0, v2, v3, n3)
		faces.append_array([v0, v1, v2, v0, v2, v3])


const SIGN_COLORS := {
	"bar": [Color(0.15, 0.30, 0.20), Color(0.98, 0.95, 0.85)],
	"tabacchi": [Color(0.10, 0.18, 0.45), Color(1, 1, 1)],
	"ristorante": [Color(0.45, 0.12, 0.10), Color(0.98, 0.92, 0.80)],
	"supermercato": [Color(0.80, 0.10, 0.10), Color(1, 1, 1)],
	"farmacia": [Color(0.10, 0.55, 0.25), Color(1, 1, 1)],
	"banca": [Color(0.08, 0.30, 0.55), Color(1, 1, 1)],
	"posta": [Color(0.98, 0.80, 0.10), Color(0.05, 0.15, 0.45)],
	"municipio": [Color(0.85, 0.83, 0.78), Color(0.15, 0.15, 0.15)],
	"parrucchiere": [Color(0.20, 0.20, 0.22), Color(0.95, 0.85, 0.60)],
}

## Insegna sulla facciata piu' vicina al punto d'interesse, sopra le vetrine del piano terra.
func _shop_sign(poly: PackedVector2Array, poi: Dictionary, floor0: float, h: float) -> void:
	var p: Vector2 = poi["p"]
	var n := poly.size()
	var best := INF
	var bi := 0
	var bt := 0.0
	for i in n:
		var a := poly[i]
		var b := poly[(i + 1) % n]
		var cp := Geometry2D.get_closest_point_to_segment(p, a, b)
		var d := p.distance_to(cp)
		# preferisce le facciate che guardano una strada
		var dir := (b - a).normalized()
		var out := Vector2(dir.y, -dir.x)
		if Geometry2D.is_point_in_polygon((a + b) * 0.5 + out * 0.05, poly):
			out = -out
		var probe := (a + b) * 0.5 + out * 4.0
		if not _road_cells.has(Vector2i(floori(probe.x / CELL), floori(probe.y / CELL))):
			d += 6.0
		# mai su una parete addossata a un altro edificio (resterebbe nascosta)
		if building_at((a + b) * 0.5 + out * 1.5):
			d += 40.0
		if d < best and a.distance_to(b) > 2.0:
			best = d
			bi = i
			bt = a.distance_to(cp)
	var a := poly[bi]
	var b := poly[(bi + 1) % n]
	var seg := a.distance_to(b)
	var dir := (b - a) / seg
	var out := Vector2(dir.y, -dir.x)
	if Geometry2D.is_point_in_polygon((a + b) * 0.5 + out * 0.05, poly):
		out = -out
	var fe := minf(floor0, maxf(height_at(a.x, a.y), height_at(b.x, b.y)))
	var name: String = poi.get("sign", poi["name"])  # testo come sull'insegna vera
	var sc := float(poi.get("scale", 1.0))  # insegne grandi (es. supermercato)
	var width := minf((name.length() * 0.16 + 0.5) * sc, seg - 0.4)
	var t := clampf(bt, width * 0.5 + 0.2, seg - width * 0.5 - 0.2)
	# due locali nello stesso edificio (es. Lambro e Bayon's): insegne affiancate, non sovrapposte
	var key := "%d_%d_%d" % [roundi(a.x * 10), roundi(a.y * 10), bi]
	var spans: Array = _sign_spans.get(key, [])
	for sp in spans:
		if t + width * 0.5 > sp[0] - 0.3 and t - width * 0.5 < sp[1] + 0.3:
			var right: float = sp[1] + 0.4 + width * 0.5
			var left: float = sp[0] - 0.4 - width * 0.5
			t = right if right + width * 0.5 < seg or left - width * 0.5 < 0.0 else left
	spans.append([t - width * 0.5, t + width * 0.5])
	_sign_spans[key] = spans
	var pos := a + dir * t + out * 0.14
	var cols: Array = SIGN_COLORS.get(poi["kind"], [Color(0.2, 0.2, 0.2), Color(1, 1, 1)]).duplicate()
	if poi.has("bg"):
		cols[0] = _col(poi["bg"])
	if poi.has("fg"):
		cols[1] = _col(poi["fg"])
	var root := Node3D.new()
	root.name = "Insegna_%s" % String(poi["name"]).validate_node_name()
	root.position = Vector3(pos.x, fe + 3.5, pos.y)  # sopra le tende da sole
	root.basis = Basis.looking_at(Vector3(-out.x, 0, -out.y), Vector3.UP)
	var plate := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(width, 0.55 * sc, 0.08)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = cols[0]
	bm.material = mat
	plate.mesh = bm
	root.add_child(plate)
	var lbl := Label3D.new()
	lbl.text = name
	lbl.font_size = 64
	lbl.pixel_size = 0.0042 * sc
	lbl.modulate = cols[1]
	lbl.outline_size = 0
	lbl.double_sided = false
	lbl.shaded = true
	lbl.width = width / (0.0042 * sc)
	lbl.autowrap_mode = TextServer.AUTOWRAP_OFF
	lbl.position = Vector3(0, 0, 0.05)  # +Z = verso la strada
	root.add_child(lbl)
	# croce verde luminosa per le farmacie, insegna "T" per i tabacchi
	if poi["kind"] in ["farmacia", "tabacchi"] or poi.has("cross"):
		# a bandiera, perpendicolare alla facciata: croce per le farmacie, pannello "T" per i tabacchi
		var icol := Color(0.1, 0.8, 0.3) if poi["kind"] == "farmacia" else Color(0.1, 0.15, 0.4)
		if poi.has("cross"):
			icol = _col(poi["cross"])
		var imat := StandardMaterial3D.new()
		imat.albedo_color = icol
		imat.emission_enabled = true
		imat.emission = icol
		imat.emission_energy_multiplier = 0.5
		var arms: Array = [Vector3(0.7, 0.7, 0.1)] if poi["kind"] == "tabacchi" else [Vector3(0.7, 0.24, 0.1), Vector3(0.24, 0.7, 0.1)]
		for sz: Vector3 in arms:
			var icon := MeshInstance3D.new()
			var im := BoxMesh.new()
			im.size = sz
			im.material = imat
			icon.mesh = im
			icon.position = Vector3(width * 0.5 + 0.3, 0.3, 0.55)
			icon.rotation.y = PI * 0.5
			root.add_child(icon)
		if poi["kind"] == "tabacchi":
			var t_lbl := Label3D.new()
			t_lbl.text = "T"
			t_lbl.font_size = 96
			t_lbl.pixel_size = 0.005
			t_lbl.modulate = Color(1, 1, 1)
			t_lbl.double_sided = true
			t_lbl.position = Vector3(width * 0.5 + 0.3, 0.3, 0.55)
			t_lbl.rotation.y = PI * 0.5
			root.add_child(t_lbl)
	add_child(root)


func _col(a: Array) -> Color:
	return Color(float(a[0]), float(a[1]), float(a[2]))


## Bandiera italiana su asta inclinata, fissata alla facciata.
func _flag(base: Vector2, out: Vector2, y: float) -> void:
	var root := Node3D.new()
	root.name = "Bandiera"
	root.position = Vector3(base.x, y, base.y)
	root.basis = Basis.looking_at(Vector3(out.x, 0, out.y), Vector3.UP)
	var pole := MeshInstance3D.new()
	var pm := CylinderMesh.new()
	pm.top_radius = 0.025
	pm.bottom_radius = 0.025
	pm.height = 2.4
	pm.radial_segments = 6
	pm.rings = 1
	var pmat := StandardMaterial3D.new()
	pmat.albedo_color = Color(0.75, 0.70, 0.45)
	pmat.metallic = 0.6
	pm.material = pmat
	pole.mesh = pm
	pole.rotation.x = deg_to_rad(-50.0)
	pole.position = Vector3(0, 0.75, -0.9)
	root.add_child(pole)
	var cols := [Color(0.0, 0.55, 0.27), Color(0.96, 0.96, 0.94), Color(0.80, 0.10, 0.15)]
	for i in 3:
		var m := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.02, 0.9, 0.42)
		var mat := StandardMaterial3D.new()
		mat.albedo_color = cols[i]
		bm.material = mat
		m.mesh = bm
		m.position = Vector3(0, 1.05, -1.75 - i * 0.42)
		root.add_child(m)
	add_child(root)


## Facciata principale della chiesa: grande portale in pietra e rosone.
func _church_front(st: SurfaceTool, a: Vector2, dir: Vector2, out: Vector2, seg_len: float, floor0: float, h: float) -> void:
	var t := seg_len * 0.5
	_wall_quad(st, a, dir, out * 0.06, t - 1.5, t + 1.5, floor0 - 0.05, floor0 + 4.6, SANDSTONE.darkened(0.1))
	_wall_quad(st, a, dir, out * 0.09, t - 1.1, t + 1.1, floor0 - 0.05, floor0 + 3.9, DOOR)
	# lesene ai lati
	for s in [-1.0, 1.0]:
		_wall_quad(st, a, dir, out * 0.07, t + s * (seg_len * 0.5 - 0.7) - 0.35, t + s * (seg_len * 0.5 - 0.7) + 0.35,
				floor0 - 0.05, floor0 + h, Color(0.95, 0.92, 0.82))
	var center := a + dir * t
	var yc := floor0 + h * 0.66
	_wall_disc(st, center, out * 0.07, dir, yc, 1.25, SANDSTONE.darkened(0.1))
	_wall_disc(st, center, out * 0.1, dir, yc, 0.95, GLASS)


func _wall_disc(st: SurfaceTool, center: Vector2, off: Vector2, dir: Vector2, yc: float, r: float, col: Color) -> void:
	var n3 := Vector3(off.x, 0, off.y).normalized()
	var c3 := Vector3(center.x + off.x, yc, center.y + off.y)
	st.set_color(col)
	st.set_normal(n3)
	var segs := 12
	for k in segs:
		var a1 := TAU * k / segs
		var a2 := TAU * (k + 1) / segs
		var p1 := c3 + Vector3(dir.x, 0, dir.y) * cos(a1) * r + Vector3.UP * sin(a1) * r
		var p2 := c3 + Vector3(dir.x, 0, dir.y) * cos(a2) * r + Vector3.UP * sin(a2) * r
		_tri_n(st, c3, p1, p2, n3)


## Tetto di una parte convessa: a padiglione (o a capanna) sui quadrilateri, a piramide sugli altri.
func _roof_part(roofs: SurfaceTool, walls: SurfaceTool, part: PackedVector2Array, top: float,
		roof_col: Color, wall_col: Color, is_bell: bool, gable: bool, faces: PackedVector3Array,
		deco: Dictionary = {}) -> void:
	var m := part.size()
	if m < 3 or absf(_signed_area(part)) < 2.0:
		return
	var c := Vector2.ZERO
	for p in part:
		c += p
	c /= m
	var eave := 0.0 if is_bell else 0.5
	var q := PackedVector2Array()
	for p in part:
		q.append(p + (p - c).normalized() * eave)
	var ye := top - (0.0 if is_bell else 0.15)
	roofs.set_color(roof_col)

	if m == 4 and not is_bell:
		var p4 := part.duplicate()
		var l01 := part[0].distance_to(part[1]) + part[2].distance_to(part[3])
		var l12 := part[1].distance_to(part[2]) + part[3].distance_to(part[0])
		if l12 > l01:  # ruota: i lati lunghi diventano 0-1 e 2-3
			q = PackedVector2Array([q[1], q[2], q[3], q[0]])
			p4 = PackedVector2Array([part[1], part[2], part[3], part[0]])
		var long_len := maxf(l01, l12) * 0.5
		var short_len := minf(l01, l12) * 0.5
		var m30 := (q[3] + q[0]) * 0.5
		var m12 := (q[1] + q[2]) * 0.5
		var u := (m12 - m30).normalized()
		var mid := (m30 + m12) * 0.5
		var rise := clampf(short_len * 0.28, 0.8, 3.2)
		var yr := ye + rise
		var ra2 := m30
		var rb2 := m12
		if not gable:
			var half := maxf(0.0, (long_len - short_len) * 0.5)
			ra2 = mid - u * half
			rb2 = mid + u * half
		var v0 := Vector3(q[0].x, ye, q[0].y)
		var v1 := Vector3(q[1].x, ye, q[1].y)
		var v2 := Vector3(q[2].x, ye, q[2].y)
		var v3 := Vector3(q[3].x, ye, q[3].y)
		var ra := Vector3(ra2.x, yr, ra2.y)
		var rb := Vector3(rb2.x, yr, rb2.y)
		_roof_tri(roofs, v0, v1, rb, faces)
		_roof_tri(roofs, v0, rb, ra, faces)
		_roof_tri(roofs, v2, v3, ra, faces)
		_roof_tri(roofs, v2, ra, rb, faces)
		var rt: Array = [[v0, v1, rb], [v0, rb, ra], [v2, v3, ra], [v2, ra, rb]]
		if not gable:
			rt.append_array([[v1, v2, rb], [v3, v0, ra]])
		if not deco.is_empty():
			var ridges: Array = [[ra, rb]]
			var eaves: Array = [[0, 1], [2, 3]]
			var rakes: Array = []
			if gable:
				rakes = [[v1, rb], [rb, v2], [v3, ra], [ra, v0]]
			else:
				ridges.append_array([[v0, ra], [v3, ra], [v1, rb], [v2, rb]])
				eaves.append_array([[1, 2], [3, 0]])
			_roof_extras(roofs, walls, p4, q, ye, rt, ridges, eaves, rakes, roof_col, wall_col, deco)
		if gable:
			# timpani nel colore del muro, sul filo della facciata
			var c3 := Vector3(c.x, top, c.y)
			var pa := (p4[3] + p4[0]) * 0.5
			var pb := (p4[1] + p4[2]) * 0.5
			_gable_tri(walls, Vector3(p4[1].x, top, p4[1].y), Vector3(p4[2].x, top, p4[2].y),
					Vector3(pb.x, yr - 0.15, pb.y), c3, wall_col, faces)
			_gable_tri(walls, Vector3(p4[3].x, top, p4[3].y), Vector3(p4[0].x, top, p4[0].y),
					Vector3(pa.x, yr - 0.15, pa.y), c3, wall_col, faces)
		else:
			_roof_tri(roofs, v1, v2, rb, faces)
			_roof_tri(roofs, v3, v0, ra, faces)
		return

	if is_bell:
		roofs.set_color(Color(0.56, 0.54, 0.50))  # cuspide in pietra grigia
	var apex_h := 7.5 if is_bell else clampf(sqrt(absf(_signed_area(part))) * 0.22, 1.0, 3.2)
	var apex := Vector3(c.x, ye + apex_h, c.y)
	var rt2: Array = []
	var ridges2: Array = []
	var eaves2: Array = []
	for i in m:
		var va := Vector3(q[i].x, ye, q[i].y)
		var vb := Vector3(q[(i + 1) % m].x, ye, q[(i + 1) % m].y)
		_roof_tri(roofs, va, vb, apex, faces)
		rt2.append([va, vb, apex])
		ridges2.append([va, apex])
		eaves2.append([i, (i + 1) % m])
	if not deco.is_empty() and not is_bell:
		_roof_extras(roofs, walls, part, q, ye, rt2, ridges2, eaves2, [], roof_col, wall_col, deco)


## Dettagli del tetto: fascia e sottogronda (con i travetti di legno nelle case vecchie), canale di
## gronda, coppi di colmo sulle linee di colmo e di displuvio, comignoli col cappello di coppi,
## antenne TV e qualche parabola. part/q: perimetro sul filo del muro e sul bordo della gronda.
func _roof_extras(roofs: SurfaceTool, walls: SurfaceTool, part: PackedVector2Array, q: PackedVector2Array,
		ye: float, rt: Array, ridges: Array, eaves: Array, rakes: Array, roof_col: Color, wall_col: Color,
		deco: Dictionary) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(deco.get("seed", 0)) * 7919 + 13
	var c := Vector2.ZERO
	for p in part:
		c += p
	c /= part.size()
	var fascia := 0.16
	var pipe: Color = deco.get("pipe", Color(0.55, 0.55, 0.53))
	var soffit := wall_col.lightened(0.15)
	var wood := Color(0.36, 0.25, 0.16)
	var rafters: bool = deco.get("rafters", false)
	if rafters:
		soffit = Color(0.55, 0.42, 0.30)  # tavolato di legno
	for e in eaves:
		var qa := q[e[0]]
		var qb := q[e[1]]
		var pa := part[e[0]]
		var pb := part[e[1]]
		var elen := qa.distance_to(qb)
		if elen < 0.5:
			continue
		var dir := (qb - qa) / elen
		var out := Vector2(-dir.y, dir.x)
		if out.dot((qa + qb) * 0.5 - c) < 0.0:
			out = -out
		var o3 := Vector3(out.x, 0, out.y)
		# fascia frontale della gronda
		walls.set_color(wall_col.lightened(0.25))
		_quad_n(walls, Vector3(qa.x, ye - fascia, qa.y), Vector3(qb.x, ye - fascia, qb.y),
				Vector3(qb.x, ye + 0.02, qb.y), Vector3(qa.x, ye + 0.02, qa.y), o3)
		# sottogronda: dal muro al bordo
		walls.set_color(soffit)
		_quad_n(walls, Vector3(pa.x, ye - fascia, pa.y), Vector3(pb.x, ye - fascia, pb.y),
				Vector3(qb.x, ye - fascia, qb.y), Vector3(qa.x, ye - fascia, qa.y), Vector3.DOWN)
		# travetti
		var depth := pa.distance_to(qa)
		if rafters and depth > 0.2:
			var wl := pa.distance_to(pb)
			var wdir := (pb - pa) / maxf(wl, 0.01)
			var n_r := int(wl / 0.65)
			for k in range(1, n_r):
				var tt := k * wl / n_r
				_wall_box(walls, pa, wdir, out, tt - 0.05, tt + 0.05, ye - fascia - 0.12, ye - fascia,
						0.0, depth * 0.92, wood)
		# canale di gronda
		_wall_box(walls, qa, dir, out, -0.05, elen + 0.05, ye - fascia - 0.02, ye - 0.02, 0.0, 0.13, pipe)
	# fasce sui lati inclinati dei timpani
	for r in rakes:
		var a: Vector3 = r[0]
		var b: Vector3 = r[1]
		var hd := Vector3(b.x - a.x, 0, b.z - a.z)
		var o := Vector3(hd.z, 0, -hd.x).normalized()
		if o.dot(Vector3((a.x + b.x) * 0.5 - c.x, 0, (a.z + b.z) * 0.5 - c.y)) < 0.0:
			o = -o
		# la fascia guarda verso l'esterno lungo l'asse del colmo
		walls.set_color(wall_col.lightened(0.25))
		var dn := Vector3(0, fascia, 0)
		_quad_n(walls, a - dn, b - dn, b + Vector3(0, 0.02, 0), a + Vector3(0, 0.02, 0), o)
	# coppi di colmo
	var ridge_col := roof_col.darkened(0.12)
	for r in ridges:
		_ridge_cap(roofs, r[0], r[1], ridge_col)
	if not deco.get("extras", false):
		return
	# comignoli
	var area := absf(_signed_area(part))
	var n_ch := 1 + (1 if area > 140.0 else 0) + (1 if area > 320.0 else 0)
	var ax := (part[1] - part[0]).normalized()
	for i in n_ch:
		for attempt in 8:
			var v := part[rng.randi() % part.size()]
			var p := c.lerp(v, rng.randf_range(0.25, 0.7))
			if not Geometry2D.is_point_in_polygon(p, part) or _dist_to_poly(p, part) < 0.9:
				continue
			var yb := _roof_y(rt, p)
			if yb < -1e8:
				continue
			_chimney(walls, roofs, p, ax, yb, wall_col, roof_col, rng)
			break
	# antenna TV (e a volte la parabola) vicino al colmo
	if rng.randf() < 0.55:
		var r0: Array = ridges[0]
		var rp: Vector3 = (r0[0] as Vector3).lerp(r0[1], rng.randf_range(0.2, 0.8))
		var p2 := Vector2(rp.x, rp.z) + ax * 0.3
		var yb2 := _roof_y(rt, p2)
		if yb2 > -1e8:
			_antenna(walls, p2, ax, yb2, rng)


## Quota del tetto nel punto p (xz) cercando il triangolo sotto; -INF se fuori.
func _roof_y(rt: Array, p: Vector2) -> float:
	var best := -INF
	for tr in rt:
		var a: Vector3 = tr[0]
		var b: Vector3 = tr[1]
		var cc: Vector3 = tr[2]
		var v0 := Vector2(b.x - a.x, b.z - a.z)
		var v1 := Vector2(cc.x - a.x, cc.z - a.z)
		var v2 := Vector2(p.x - a.x, p.y - a.z)
		var den := v0.x * v1.y - v1.x * v0.y
		if absf(den) < 1e-6:
			continue
		var s := (v2.x * v1.y - v1.x * v2.y) / den
		var tt := (v0.x * v2.y - v2.x * v0.y) / den
		if s >= -0.001 and tt >= -0.001 and s + tt <= 1.001:
			best = maxf(best, a.y + s * (b.y - a.y) + tt * (cc.y - a.y))
	return best


## Fila di coppi sul colmo: piccolo "tetto" a V rovesciata sopra la linea a-b.
func _ridge_cap(st: SurfaceTool, a: Vector3, b: Vector3, col: Color) -> void:
	var hd := Vector2(b.x - a.x, b.z - a.z)
	if hd.length() < 0.2:
		return
	var s2 := Vector2(-hd.y, hd.x).normalized() * 0.13
	var s := Vector3(s2.x, -0.07, s2.y)
	var sm := Vector3(-s2.x, -0.07, -s2.y)
	var up := Vector3(0, 0.07, 0)
	st.set_color(col)
	var n1 := Vector3(s2.x, 0.13, s2.y).normalized()
	var n2 := Vector3(-s2.x, 0.13, -s2.y).normalized()
	_quad_n(st, a + up, b + up, b + s, a + s, n1)
	_quad_n(st, a + up, b + up, b + sm, a + sm, n2)


## Parallelepipedo orientato (asse x lungo ax nel piano), da y0 a y1.
func _obox(st: SurfaceTool, c: Vector2, ax: Vector2, hx: float, hz: float, y0: float, y1: float, col: Color) -> void:
	var az := Vector2(-ax.y, ax.x)
	_wall_box(st, c - az * hz - ax * hx, ax, az, 0.0, hx * 2.0, y0, y1, 0.0, hz * 2.0, col)
	# faccia posteriore (la _wall_box lascia aperto il lato verso il "muro")
	var p0 := c - az * hz - ax * hx
	var p1 := c - az * hz + ax * hx
	st.set_color(col)
	_quad_n(st, Vector3(p0.x, y0, p0.y), Vector3(p1.x, y0, p1.y), Vector3(p1.x, y1, p1.y), Vector3(p0.x, y1, p0.y),
			Vector3(-az.x, 0, -az.y))


## Comignolo all'italiana: canna intonacata (o in mattoni), lastra, bocca scura e cappello di coppi.
func _chimney(walls: SurfaceTool, roofs: SurfaceTool, p: Vector2, ax: Vector2, yb: float, wall_col: Color,
		roof_col: Color, rng: RandomNumberGenerator) -> void:
	var hx := rng.randf_range(0.25, 0.38)
	var hz := rng.randf_range(0.22, 0.30)
	var col := wall_col if rng.randf() < 0.65 else BRICK
	var yt := yb + rng.randf_range(0.9, 1.5)
	_obox(walls, p, ax, hx, hz, yb - 0.8, yt, col)
	_obox(walls, p, ax, hx + 0.05, hz + 0.05, yt, yt + 0.06, Color(0.70, 0.68, 0.64))
	_obox(walls, p, ax, hx - 0.06, hz - 0.06, yt + 0.06, yt + 0.30, Color(0.10, 0.09, 0.09))
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			var az := Vector2(-ax.y, ax.x)
			_obox(walls, p + ax * sx * (hx - 0.04) + az * sz * (hz - 0.04), ax, 0.04, 0.04, yt + 0.06, yt + 0.30, col)
	# cappello a due falde
	var az2 := Vector2(-ax.y, ax.x)
	var ex := hx + 0.12
	var ez := hz + 0.14
	var y0 := yt + 0.28
	var y1 := yt + 0.48
	var r0 := p - ax * ex
	var r1 := p + ax * ex
	roofs.set_color(roof_col)
	for sz: float in [-1.0, 1.0]:
		var e0 := r0 + az2 * sz * ez
		var e1 := r1 + az2 * sz * ez
		var n := Vector3(az2.x * sz * 0.2, ez, az2.y * sz * 0.2).normalized()
		_quad_n(roofs, Vector3(r0.x, y1, r0.y), Vector3(r1.x, y1, r1.y), Vector3(e1.x, y0, e1.y), Vector3(e0.x, y0, e0.y), n)


## Antenna TV: palo con due culle di elementi; a volte una parabola sul palo.
func _antenna(st: SurfaceTool, p: Vector2, ax: Vector2, yb: float, rng: RandomNumberGenerator) -> void:
	var grey := Color(0.62, 0.62, 0.60)
	var top := yb + rng.randf_range(2.0, 3.0)
	_obox(st, p, ax, 0.025, 0.025, yb - 0.2, top, grey)
	var bd := ax.rotated(rng.randf_range(-0.6, 0.6))
	for k in 2:
		var y := top - 0.15 - k * 0.55
		var half := 0.75 - k * 0.15
		_obox(st, p + bd * half * 0.5, bd, half * 0.5 + 0.05, 0.012, y - 0.012, y + 0.012, grey)
		var perp := Vector2(-bd.y, bd.x)
		var ne := 6 - k
		for i in ne:
			var ep := p + bd * (half * i / float(ne))
			_obox(st, ep, perp, 0.22 - i * 0.02, 0.008, y - 0.008, y + 0.008, grey)
	if rng.randf() < 0.45:
		# parabola: disco bianco inclinato verso sud (z+ nel mondo e' sud)
		var dc := Vector3(p.x, top - 1.3, p.y + 0.12)
		var nrm := Vector3(0, 0.45, 1).normalized()
		var u := Vector3(1, 0, 0)
		var w := nrm.cross(u).normalized()
		st.set_color(Color(0.88, 0.88, 0.86))
		var r := 0.33
		for i in 10:
			var a0 := TAU * i / 10.0
			var a1 := TAU * (i + 1) / 10.0
			var v0 := dc + (u * cos(a0) + w * sin(a0)) * r
			var v1 := dc + (u * cos(a1) + w * sin(a1)) * r
			st.set_normal(nrm)
			_tri_n(st, dc + nrm * 0.08, v0, v1, nrm)


func _roof_tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, faces: PackedVector3Array) -> void:
	var nrm := (b - a).cross(c - a)
	if nrm.length_squared() < 0.000001:
		return
	nrm = nrm.normalized()
	if nrm.y < 0.0:
		nrm = -nrm
	st.set_normal(nrm)
	_tri_n(st, a, b, c, nrm)
	faces.append_array([a, b, c])


func _gable_tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, center: Vector3, col: Color,
		faces: PackedVector3Array) -> void:
	var nrm := (b - a).cross(c - a)
	if nrm.length_squared() < 0.000001:
		return
	nrm = nrm.normalized()
	if nrm.dot((a + b) * 0.5 - center) < 0.0:
		nrm = -nrm
	st.set_color(col)
	st.set_normal(nrm)
	_tri_n(st, a, b, c, nrm)
	faces.append_array([a, b, c])


## Facciata: finestre con cornice e persiane, balconi, vetrine con tende, portone.
## Restituisce true se ha messo il portone.
func _facade(st: SurfaceTool, a: Vector2, dir: Vector2, out: Vector2, seg_len: float, floor0: float,
		h: float, shutter: Color, style: String, shops: bool, balconies: bool, awning: Color,
		railing: Color, want_door: bool, opts: Dictionary = {}) -> bool:
	if seg_len < 2.5:
		return false
	var off := out * 0.07
	if style == "industrial":
		var bands := maxi(1, int(seg_len / 5.0))
		for c in bands:
			var t := (c + 0.5) * seg_len / bands
			_wall_quad(st, a, dir, off, t - 1.6, t + 1.6, floor0 + 2.6, floor0 + 3.6, GLASS)
		return false
	if style == "modern":
		# grandi vetrate al piano terra, finestre a nastro sopra
		_wall_quad(st, a, dir, off, 0.4, seg_len - 0.4, floor0 + 0.15, floor0 + 3.0, GLASS)
		var mf := maxi(1, int((h - 3.5) / 3.0))
		for f in mf:
			var y0 := floor0 + 3.6 + f * 3.0
			_wall_quad(st, a, dir, off, 0.6, seg_len - 0.6, y0 + 0.6, y0 + 1.9, GLASS)
		return false
	var framed := style != "stone"
	var frame_col := FRAME if style != "stone" else STONE.lightened(0.25)
	var oframe: Color = opts.get("frames", Color(0, 0, 0, 0))
	if oframe.a > 0.0:
		frame_col = oframe
	var cols := maxi(1, int(seg_len / 3.4))
	var spacing := seg_len / cols
	var floors := maxi(1, int((h - 0.6) / 3.0))
	var door_placed := false
	for f in floors:
		var fy := floor0 + f * 3.0
		if fy + 2.6 > floor0 + h - 0.3:
			break
		for c in cols:
			var t := (c + 0.5) * spacing
			if f == 0 and opts.get("skip_ground", false):
				continue
			if f == 0 and opts.get("garage", false) and not shops and c % 2 == 0 and spacing > 2.6:
				# serranda del garage
				_wall_quad(st, a, dir, off, t - 1.2, t + 1.2, fy - 0.05, fy + 2.3, Color(0.58, 0.57, 0.55))
				_wall_quad(st, a, dir, out * 0.09, t - 1.2, t + 1.2, fy + 2.15, fy + 2.3, Color(0.45, 0.44, 0.42))
				continue
			if f == 0 and shops:
				# vetrina: telaio scuro, vetro chiaro, porta d'ingresso a lato, fascia per l'insegna sopra
				var vw := spacing * 0.40
				_wall_quad(st, a, dir, out * 0.05, t - vw, t + vw, fy + 0.15, fy + 2.7, SHOP_FRAME)
				_wall_quad(st, a, dir, off, t - vw + 0.08, t + vw * 0.35, fy + 0.45, fy + 2.6, SHOP_GLASS)
				_wall_quad(st, a, dir, off, t + vw * 0.35 + 0.08, t + vw - 0.08, fy + 0.05, fy + 2.6, SHOP_GLASS.darkened(0.25))
				_wall_quad(st, a, dir, out * 0.08, t - vw * 0.3 - 0.03, t - vw * 0.3 + 0.03, fy + 0.45, fy + 2.6, SHOP_FRAME)
				if awning.a <= 0.0:
					_wall_quad(st, a, dir, out * 0.06, t - vw, t + vw, fy + 2.75, fy + 3.1, SHOP_FRAME.lightened(0.15))
				if awning.a > 0.0 and spacing > 2.0:
					_awning(st, a, dir, out, t - spacing * 0.42, t + spacing * 0.42, fy + 2.95, awning)
				continue
			if f == 0 and want_door and not door_placed and c == cols / 2:
				# portone con cornice
				_door(st, a, dir, out, t, fy, frame_col)
				door_placed = true
				continue
			var balcony := balconies and f >= 1 and seg_len > 6.0 and (style == "condo" or c % 2 == 0)
			var y0 := fy + (0.25 if balcony else 1.0)
			var y1 := fy + (2.4 if balcony else 2.35)
			var hw := 0.5 if balcony else 0.45
			_window(st, a, dir, out, t, hw, y0, y1, framed, frame_col, shutter, style, balcony, f == 0, opts)
			if balcony:
				var bw := minf(spacing * (0.98 if style == "condo" else 0.9), 3.4)
				_balcony(st, a, dir, out, t, fy, bw, railing)
	return door_placed


## Finestra in rilievo: cornice sporgente con le spallette in ombra, davanzale, vetro arretrato,
## serramento a due ante con traverso, e a seconda dell'edificio persiane a lamelle
## (aperte, chiuse o socchiuse), tapparella abbassata a varie altezze, inferriata al piano terra.
func _window(st: SurfaceTool, a: Vector2, dir: Vector2, out: Vector2, t: float, hw: float, y0: float, y1: float,
		framed: bool, frame_col: Color, shutter: Color, style: String, door_win: bool, ground: bool,
		opts: Dictionary) -> void:
	var wr: RandomNumberGenerator = opts["rng"]
	var sash: Color = opts.get("sash", FRAME)
	var roller: bool = style == "condo" or opts.get("roller", false)
	# vetro un po' arretrato; qualche finestra con la tenda chiara dietro
	var gcol := GLASS
	var curtain := wr.randf() < 0.3
	_wall_quad(st, a, dir, out * 0.015, t - hw, t + hw, y0, y1, gcol)
	if curtain:
		_wall_quad(st, a, dir, out * 0.02, t - hw, t + hw, lerpf(y0, y1, 0.35), y1,
				Color(0.80, 0.78, 0.72).lerp(gcol, 0.35))
	# cornice in rilievo (architrave, stipiti) e davanzale
	if framed:
		var fw := 0.13
		_wall_box(st, a, dir, out, t - hw - fw, t + hw + fw, y1, y1 + fw, 0.0, 0.09, frame_col)
		_wall_box(st, a, dir, out, t - hw - fw, t - hw, y0, y1, 0.0, 0.08, frame_col)
		_wall_box(st, a, dir, out, t + hw, t + hw + fw, y0, y1, 0.0, 0.08, frame_col)
		if not door_win:
			_wall_box(st, a, dir, out, t - hw - fw - 0.06, t + hw + fw + 0.06, y0 - 0.09, y0, 0.0, 0.17,
					frame_col.darkened(0.08))
		else:
			_wall_box(st, a, dir, out, t - hw - fw, t + hw + fw, y0 - 0.06, y0, 0.0, 0.10, frame_col.darkened(0.08))
	elif not door_win:
		_wall_box(st, a, dir, out, t - hw - 0.05, t + hw + 0.05, y0 - 0.07, y0, 0.0, 0.14, STONE.lightened(0.1))
	# serramento: telaio, montante centrale, traverso
	var sw := 0.055
	var so := out * 0.04
	_wall_quad(st, a, dir, so, t - hw, t + hw, y0, y0 + sw, sash)
	_wall_quad(st, a, dir, so, t - hw, t + hw, y1 - sw, y1, sash)
	_wall_quad(st, a, dir, so, t - hw, t - hw + sw, y0 + sw, y1 - sw, sash)
	_wall_quad(st, a, dir, so, t + hw - sw, t + hw, y0 + sw, y1 - sw, sash)
	_wall_quad(st, a, dir, so, t - 0.025, t + 0.025, y0 + sw, y1 - sw, sash)
	var ytr := lerpf(y0, y1, 0.72 if not door_win else 0.8)
	_wall_quad(st, a, dir, so, t - hw + sw, t - 0.025, ytr - 0.022, ytr + 0.022, sash)
	_wall_quad(st, a, dir, so, t + 0.025, t + hw - sw, ytr - 0.022, ytr + 0.022, sash)
	if roller:
		# cassonetto e tapparella abbassata a caso (spesso a meta')
		_wall_box(st, a, dir, out, t - hw - 0.02, t + hw + 0.02, y1 - 0.25, y1, 0.0, 0.07, Color(0.30, 0.26, 0.22))
		var drop: float = [0.0, 0.0, 0.25, 0.45, 0.6, 1.0][wr.randi() % 6]
		if drop > 0.0:
			var yr := lerpf(y1 - 0.25, y0, drop)
			var rcol := Color(0.62, 0.60, 0.56) if style == "condo" else Color(0.50, 0.40, 0.30)
			_wall_box(st, a, dir, out, t - hw, t + hw, yr, y1 - 0.25, 0.04, 0.06, rcol)
			var ly := y1 - 0.30
			while ly > yr + 0.03:
				_wall_quad(st, a, dir, out * 0.062, t - hw, t + hw, ly - 0.012, ly, rcol.darkened(0.25))
				ly -= 0.09
	if shutter.a > 0.0:
		# persiane: 0 aperte, 1 chiuse, 2 una chiusa e una aperta
		var state := 0
		var r := wr.randf()
		if r < 0.18:
			state = 1
		elif r < 0.27:
			state = 2
		for side: float in [-1.0, 1.0]:
			var closed := state == 1 or (state == 2 and side > 0.0)
			var s0: float
			var s1: float
			var d0: float
			if closed:
				s0 = t if side < 0.0 else t
				s1 = t + side * hw
				d0 = 0.05
			else:
				s0 = t + side * (hw + 0.03)
				s1 = t + side * (hw + 0.03 + hw)
				d0 = 0.08 if framed else 0.0
			_shutter_leaf(st, a, dir, out, minf(s0, s1), maxf(s0, s1), y0, y1, d0, shutter)
	if ground and not door_win and wr.randf() < 0.6 and style != "condo":
		# inferriata al piano terra
		var gc := Color(0.12, 0.12, 0.12)
		var nb := maxi(3, int(hw * 2.0 / 0.14))
		for i in nb + 1:
			var bt := t - hw + hw * 2.0 * i / nb
			_wall_quad(st, a, dir, out * 0.12, bt - 0.014, bt + 0.014, y0, y1, gc)
		for yy in [y0 + 0.1, y1 - 0.1]:
			_wall_quad(st, a, dir, out * 0.122, t - hw, t + hw, yy - 0.018, yy + 0.018, gc)


## Portone di legno a due ante con riquadri, cornice in rilievo, sopraluce e gradino.
func _door(st: SurfaceTool, a: Vector2, dir: Vector2, out: Vector2, t: float, fy: float, frame_col: Color) -> void:
	var hw := 0.6
	var yt := fy + 2.4
	_wall_box(st, a, dir, out, t - hw - 0.16, t + hw + 0.16, yt, yt + 0.6, 0.0, 0.10, frame_col)
	_wall_box(st, a, dir, out, t - hw - 0.16, t - hw, fy - 0.05, yt, 0.0, 0.09, frame_col)
	_wall_box(st, a, dir, out, t + hw, t + hw + 0.16, fy - 0.05, yt, 0.0, 0.09, frame_col)
	_wall_quad(st, a, dir, out * 0.02, t - hw, t + hw, yt, yt + 0.45, GLASS)  # sopraluce
	_wall_quad(st, a, dir, out * 0.03, t - hw, t + hw, fy - 0.05, yt, DOOR)
	_wall_quad(st, a, dir, out * 0.035, t - 0.015, t + 0.015, fy, yt, DOOR.darkened(0.4))
	for side: float in [-1.0, 1.0]:
		var c := t + side * hw * 0.5
		for py in [[fy + 0.25, fy + 1.05], [fy + 1.25, yt - 0.2]]:
			_wall_box(st, a, dir, out, c - hw * 0.32, c + hw * 0.32, py[0], py[1], 0.03, 0.05, DOOR.lightened(0.08))
		_wall_box(st, a, dir, out, t + side * 0.09 - 0.015, t + side * 0.09 + 0.015, fy + 1.05, fy + 1.2, 0.03, 0.09,
				Color(0.70, 0.60, 0.35))  # maniglia in ottone
	_wall_box(st, a, dir, out, t - hw - 0.25, t + hw + 0.25, fy - 0.25, fy - 0.03, 0.0, 0.45, STONE.lightened(0.15))


## Anta di persiana alla veneziana: telaio e lamelle orizzontali in ombra.
func _shutter_leaf(st: SurfaceTool, a: Vector2, dir: Vector2, out: Vector2, s0: float, s1: float,
		y0: float, y1: float, d0: float, col: Color) -> void:
	var d1 := d0 + 0.035
	_wall_box(st, a, dir, out, s0, s1, y0, y1, d0, d1, col.darkened(0.25))
	var f := 0.05
	var fo := out * (d1 + 0.004)
	_wall_quad(st, a, dir, fo, s0, s0 + f, y0, y1, col)
	_wall_quad(st, a, dir, fo, s1 - f, s1, y0, y1, col)
	_wall_quad(st, a, dir, fo, s0 + f, s1 - f, y0, y0 + f, col)
	_wall_quad(st, a, dir, fo, s0 + f, s1 - f, y1 - f, y1, col)
	var y := y0 + f + 0.06
	while y < y1 - f - 0.02:
		_wall_quad(st, a, dir, fo, s0 + f, s1 - f, y - 0.055, y, col)
		y += 0.10


## Parallelepipedo appoggiato alla parete: da t0 a t1 lungo il muro, da y0 a y1, sporgente da d0 a d1.
func _wall_box(st: SurfaceTool, a: Vector2, dir: Vector2, out: Vector2, t0: float, t1: float,
		y0: float, y1: float, d0: float, d1: float, col: Color) -> void:
	var p0 := a + dir * t0
	var p1 := a + dir * t1
	var a0 := p0 + out * d0
	var a1 := p1 + out * d0
	var b0 := p0 + out * d1
	var b1 := p1 + out * d1
	var o3 := Vector3(out.x, 0, out.y)
	var d3 := Vector3(dir.x, 0, dir.y)
	var f00 := Vector3(b0.x, y0, b0.y)
	var f10 := Vector3(b1.x, y0, b1.y)
	var f11 := Vector3(b1.x, y1, b1.y)
	var f01 := Vector3(b0.x, y1, b0.y)
	var w00 := Vector3(a0.x, y0, a0.y)
	var w10 := Vector3(a1.x, y0, a1.y)
	var w11 := Vector3(a1.x, y1, a1.y)
	var w01 := Vector3(a0.x, y1, a0.y)
	st.set_color(col)
	_quad_n(st, f00, f10, f11, f01, o3)
	_quad_n(st, w01, w11, f11, f01, Vector3.UP)
	_quad_n(st, w00, w10, f10, f00, Vector3.DOWN)
	_quad_n(st, w00, f00, f01, w01, -d3)
	_quad_n(st, w10, f10, f11, w11, d3)


## Quad piano a-b-c-d rivolto verso n (normale impostata, avvolgimento scelto una volta sola).
func _quad_n(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, n: Vector3) -> void:
	st.set_normal(n)
	if (b - a).cross(c - a).dot(n) > 0.0:
		st.add_vertex(a)
		st.add_vertex(c)
		st.add_vertex(b)
		st.add_vertex(a)
		st.add_vertex(d)
		st.add_vertex(c)
	else:
		st.add_vertex(a)
		st.add_vertex(b)
		st.add_vertex(c)
		st.add_vertex(a)
		st.add_vertex(c)
		st.add_vertex(d)


func _church_windows(st: SurfaceTool, a: Vector2, dir: Vector2, out: Vector2, seg_len: float, floor0: float, h: float) -> void:
	var cols := maxi(1, int(seg_len / 5.0))
	for c in cols:
		var t := (c + 0.5) * seg_len / cols
		_wall_quad(st, a, dir, out * 0.06, t - 0.4, t + 0.4, floor0 + h * 0.4, floor0 + h * 0.75, GLASS)


func _balcony(st: SurfaceTool, a: Vector2, dir: Vector2, out: Vector2, t: float, fy: float, width: float,
		railing: Color) -> void:
	var depth := 1.0
	var p0 := a + dir * (t - width * 0.5)
	var p1 := a + dir * (t + width * 0.5)
	var q0 := p0 + out * depth
	var q1 := p1 + out * depth
	var ys := fy + 0.05
	var yt := fy + 0.2
	var o3 := Vector3(out.x, 0, out.y)
	var d3 := Vector3(dir.x, 0, dir.y)
	# soletta
	st.set_color(Color(0.80, 0.78, 0.74))
	st.set_normal(Vector3.UP)
	_tri_n(st, Vector3(p0.x, yt, p0.y), Vector3(p1.x, yt, p1.y), Vector3(q1.x, yt, q1.y), Vector3.UP)
	_tri_n(st, Vector3(p0.x, yt, p0.y), Vector3(q1.x, yt, q1.y), Vector3(q0.x, yt, q0.y), Vector3.UP)
	st.set_normal(o3)
	_tri_n(st, Vector3(q0.x, ys, q0.y), Vector3(q1.x, ys, q1.y), Vector3(q1.x, yt, q1.y), o3)
	_tri_n(st, Vector3(q0.x, ys, q0.y), Vector3(q1.x, yt, q1.y), Vector3(q0.x, yt, q0.y), o3)
	st.set_normal(Vector3.DOWN)
	_tri_n(st, Vector3(p0.x, ys, p0.y), Vector3(q1.x, ys, q1.y), Vector3(p1.x, ys, p1.y), Vector3.DOWN)
	_tri_n(st, Vector3(p0.x, ys, p0.y), Vector3(q0.x, ys, q0.y), Vector3(q1.x, ys, q1.y), Vector3.DOWN)
	# ringhiera: corrimano e parte bassa piena, in mezzo "sbarre" (fasce verticali)
	var yr := yt + 1.0
	st.set_color(railing)
	st.set_normal(o3)
	_tri_n(st, Vector3(q0.x, yr - 0.08, q0.y), Vector3(q1.x, yr - 0.08, q1.y), Vector3(q1.x, yr, q1.y), o3)
	_tri_n(st, Vector3(q0.x, yr - 0.08, q0.y), Vector3(q1.x, yr, q1.y), Vector3(q0.x, yr, q0.y), o3)
	_tri_n(st, Vector3(q0.x, yt, q0.y), Vector3(q1.x, yt, q1.y), Vector3(q1.x, yt + 0.12, q1.y), o3)
	_tri_n(st, Vector3(q0.x, yt, q0.y), Vector3(q1.x, yt + 0.12, q1.y), Vector3(q0.x, yt + 0.12, q0.y), o3)
	var bars := int(width / 0.25)
	for i in bars + 1:
		var bp := q0.lerp(q1, float(i) / bars)
		var s0 := bp - dir * 0.025
		var s1 := bp + dir * 0.025
		_tri_n(st, Vector3(s0.x, yt, s0.y), Vector3(s1.x, yt, s1.y), Vector3(s1.x, yr, s1.y), o3)
		_tri_n(st, Vector3(s0.x, yt, s0.y), Vector3(s1.x, yr, s1.y), Vector3(s0.x, yr, s0.y), o3)
	for side in [[p1, q1, d3], [p0, q0, -d3]]:
		var pp: Vector2 = side[0]
		var qq: Vector2 = side[1]
		var sn: Vector3 = side[2]
		st.set_normal(sn)
		_tri_n(st, Vector3(pp.x, yr - 0.08, pp.y), Vector3(qq.x, yr - 0.08, qq.y), Vector3(qq.x, yr, qq.y), sn)
		_tri_n(st, Vector3(pp.x, yr - 0.08, pp.y), Vector3(qq.x, yr, qq.y), Vector3(pp.x, yr, pp.y), sn)


func _awning(st: SurfaceTool, a: Vector2, dir: Vector2, out: Vector2, t0: float, t1: float, y: float, col: Color) -> void:
	var p0 := a + dir * t0 + out * 0.05
	var p1 := a + dir * t1 + out * 0.05
	var q0 := p0 + out * 1.3
	var q1 := p1 + out * 1.3
	var y2 := y - 0.55
	var o3 := Vector3(out.x, 0, out.y)
	var slope := Vector3(out.x, 1.0, out.y).normalized()
	st.set_color(col)
	st.set_normal(slope)
	_tri_n(st, Vector3(p0.x, y, p0.y), Vector3(p1.x, y, p1.y), Vector3(q1.x, y2, q1.y), slope)
	_tri_n(st, Vector3(p0.x, y, p0.y), Vector3(q1.x, y2, q1.y), Vector3(q0.x, y2, q0.y), slope)
	# bordo frontale
	st.set_normal(o3)
	_tri_n(st, Vector3(q0.x, y2 - 0.25, q0.y), Vector3(q1.x, y2 - 0.25, q1.y), Vector3(q1.x, y2, q1.y), o3)
	_tri_n(st, Vector3(q0.x, y2 - 0.25, q0.y), Vector3(q1.x, y2, q1.y), Vector3(q0.x, y2, q0.y), o3)


## Rettangolo appoggiato sulla parete (t lungo il muro, y in altezza), staccato di "off".
func _wall_quad(st: SurfaceTool, a: Vector2, dir: Vector2, off: Vector2,
		t0: float, t1: float, y0: float, y1: float, col: Color) -> void:
	var p0 := a + dir * t0 + off
	var p1 := a + dir * t1 + off
	var n3 := Vector3(off.x, 0, off.y).normalized()
	st.set_color(col)
	_quad_n(st, Vector3(p0.x, y0, p0.y), Vector3(p1.x, y0, p1.y), Vector3(p1.x, y1, p1.y), Vector3(p0.x, y1, p0.y), n3)


## Triangolo con la faccia anteriore rivolta verso n (Godot: fronte = senso orario visto da davanti).
func _tri_n(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, n: Vector3) -> void:
	if (b - a).cross(c - a).dot(n) > 0.0:
		_tri(st, a, c, b)
	else:
		_tri(st, a, b, c)


# ====================================================================== alberi

func _build_trees(forest: PackedByteArray) -> void:
	var transforms: Array[Transform3D] = []
	var max_trees := 40000
	transforms.append_array(_extra_trees)  # tigli della piazza
	var tries := 0
	var w := (gnx - 1) * GRID
	var d := (gnz - 1) * GRID
	while transforms.size() < max_trees and tries < 220000:
		tries += 1
		var c := Vector2(gx0 + _rng.randf() * w, gz0 + _rng.randf() * d)
		if _is_occupied(c) or is_overlay(c):
			continue  # anche dietro i muri di sostegno (terreno di dettaglio)
		var i := clampi(roundi((c.x - gx0) / GRID), 0, gnx - 1)
		var j := clampi(roundi((c.y - gz0) / GRID), 0, gnz - 1)
		var in_forest := forest[j * gnx + i] == 1
		if not in_forest and _rng.randf() > 0.03:
			continue
		var s := _rng.randf_range(0.75, 1.3)
		var basis := Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3(s, s * _rng.randf_range(0.9, 1.15), s))
		transforms.append(Transform3D(basis, Vector3(c.x, height_at(c.x, c.y) - 0.2, c.y)))
	# alberi nei giardini del paese: le foto mostrano molto verde tra le case
	var town_keys: Array = _town_cells.keys()
	var garden := 0
	tries = 0
	while garden < 1800 and tries < 40000 and not town_keys.is_empty():
		tries += 1
		var cell: Vector2i = town_keys[_rng.randi() % town_keys.size()]
		var c := (Vector2(cell) + Vector2(_rng.randf(), _rng.randf())) * CELL
		if road_edge_at(c.x, c.y) < 5.0 or is_overlay(c):
			continue
		if _is_paved(c.x, c.y):
			continue  # cortili pavimentati attorno alle case e piazze
		var crowded := false
		for sp: PackedVector2Array in _no_tree_polys:
			if Geometry2D.is_point_in_polygon(c, sp) or _dist_to_poly(c, sp) < 7.0:
				crowded = true
				break
		for pc: Vector2 in _plaza_centers:
			if pc.distance_to(c) < 30.0:
				crowded = true
				break
		if crowded or absf(height_at(c.x, c.y) - raw_height_at(c.x, c.y)) > 1.5:
			continue  # niente alberi su terrapieni, scarpate o letti dei fiumi
		var s := _rng.randf_range(0.5, 0.9)
		transforms.append(Transform3D(Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3(s, s, s)),
				Vector3(c.x, height_at(c.x, c.y) - 0.2, c.y)))
		garden += 1
	if transforms.is_empty():
		return

	# specie: nei boschi faggi, roverelle e castagni, con macchie di conifere dei rimboschimenti;
	# nei giardini qualche conifera tra le latifoglie
	var patch := FastNoiseLite.new()
	patch.seed = 17
	patch.frequency = 0.004
	var by_species := {}
	for sp in TreeModel.SPECIES:
		by_species[sp] = {}
	var n_plaza := _extra_trees.size()
	for ti in transforms.size():
		var tr: Transform3D = transforms[ti]
		var sp: String
		if ti < n_plaza:
			sp = "castagno"  # tigli della piazza: chioma tonda
		elif patch.get_noise_2d(tr.origin.x, tr.origin.z) > 0.32 or _rng.randf() < 0.06:
			sp = "conifera"
		else:
			sp = ["faggio", "roverella", "castagno"][_rng.randi() % 3]
		# blocchi da 125 m: Godot scarta quelli fuori inquadratura e sceglie il dettaglio per distanza
		var key := Vector2i(floori(tr.origin.x / 125.0), floori(tr.origin.z / 125.0))
		var chunks: Dictionary = by_species[sp]
		if not chunks.has(key):
			chunks[key] = [] as Array[Transform3D]
		chunks[key].append(tr)
	for sp in by_species:
		var near_mesh := TreeModel.mesh(sp, true)
		var far_mesh := TreeModel.mesh(sp, false)
		# alberi lontani: blocchi grandi (FAR_CHUNK), si vedono quasi sempre tutti e ogni blocco
		# e' una chiamata di disegno in piu' (sul web costano molto)
		var far_chunks := {}
		for key in by_species[sp]:
			var list: Array[Transform3D] = by_species[sp][key]
			var n := _multimesh(near_mesh, list, Vector3.ZERO, "Alberi", 260.0)
			n.visibility_range_end_margin = 40.0
			n.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
			var fkey := Vector2i(floori(key.x * 125.0 / FAR_CHUNK), floori(key.y * 125.0 / FAR_CHUNK))
			if not far_chunks.has(fkey):
				far_chunks[fkey] = [] as Array[Transform3D]
			far_chunks[fkey].append_array(list)
		for fkey in far_chunks:
			var f := _multimesh(far_mesh, far_chunks[fkey], Vector3.ZERO, "AlberiLontani", 2500.0)
			f.visibility_range_begin = 260.0
			f.visibility_range_begin_margin = 40.0
			f.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
			f.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


const FAR_CHUNK := 750.0


## Oggetti piccoli (cartelli, insegne, pali, scritte): inutile disegnarli da lontano.
func _limit_small_props(n: Node) -> void:
	for c in n.get_children():
		if c is Label3D:
			if c.visibility_range_end == 0.0:
				c.visibility_range_end = 120.0
		elif c is MeshInstance3D and c.mesh and c.visibility_range_end == 0.0:
			var sz: Vector3 = c.get_aabb().size
			if maxf(sz.x, maxf(sz.y, sz.z)) < 12.0:
				c.visibility_range_end = 300.0
				c.visibility_range_end_margin = 20.0
		_limit_small_props(c)


func _multimesh(mesh: Mesh, transforms: Array[Transform3D], offset: Vector3, node_name: String,
		max_distance: float = 0.0) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = transforms.size()
	for i in transforms.size():
		var t := transforms[i]
		mm.set_instance_transform(i, Transform3D(t.basis, t.origin + t.basis * offset))
	var mmi := MultiMeshInstance3D.new()
	mmi.name = _unique_name(node_name)
	mmi.multimesh = mm
	if max_distance > 0.0:
		mmi.visibility_range_end = max_distance
		mmi.visibility_range_end_margin = 50.0
	add_child(mmi)
	return mmi


# ====================================================================== utilita'

func _new_st() -> SurfaceTool:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	return st


func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3) -> void:
	st.add_vertex(a)
	st.add_vertex(b)
	st.add_vertex(c)


func _vc_material() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.roughness = 0.95
	return mat


## Materiale con dettaglio procedurale (shaders/surface_detail.gdshader): 0 asfalto, 1 intonaco,
## 2 coppi, 3 pietra/cemento. Il colore base resta quello dei vertici.
func _detail_material(mode: int) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/surface_detail.gdshader")
	mat.set_shader_parameter("mode", mode)
	return mat


func _commit(st: SurfaceTool, shadows: bool, node_name: String) -> void:
	var mesh := st.commit()
	if mesh.get_surface_count() == 0:
		return
	var detail_mode: int = {"Strade": 0, "Muri": 1, "Tetti": 2, "MuriDiSostegno": 3, "Segnaletica": 4}.get(node_name, -1)
	mesh.surface_set_material(0, _detail_material(detail_mode) if detail_mode >= 0 else _vc_material())
	var mi := MeshInstance3D.new()
	mi.name = _unique_name(node_name)
	mi.mesh = mesh
	if not shadows:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


## Nomi leggibili anche per i nodi ripetuti (Muri, Muri_2, ...): altrimenti Godot li chiama @MeshInstance3D@123.
var _name_count := {}


func _unique_name(base: String) -> String:
	var i: int = _name_count.get(base, 0) + 1
	_name_count[base] = i
	return base if i == 1 else "%s_%d" % [base, i]


func _clean_poly(pts: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in pts:
		if out.is_empty() or out[out.size() - 1].distance_squared_to(p) > 0.0001:
			out.append(p)
	if out.size() > 1 and out[0].distance_squared_to(out[out.size() - 1]) < 0.0001:
		out.remove_at(out.size() - 1)
	return out


func _signed_area(p: PackedVector2Array) -> float:
	var a := 0.0
	for i in p.size():
		var q := p[(i + 1) % p.size()]
		a += p[i].x * q.y - q.x * p[i].y
	return a * 0.5


func _is_convex(p: PackedVector2Array) -> bool:
	var sgn := 0
	for i in p.size():
		var a := p[i]
		var b := p[(i + 1) % p.size()]
		var c := p[(i + 2) % p.size()]
		var cr := (b - a).cross(c - b)
		if absf(cr) < 0.0001:
			continue
		var s := 1 if cr > 0 else -1
		if sgn == 0:
			sgn = s
		elif s != sgn:
			return false
	return true
