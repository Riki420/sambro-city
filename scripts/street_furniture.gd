extends RefCounted
## Arredo stradale: oggetti dai nodi OSM (isole ecologiche, fontanelle, panchine, distributore,
## fermate dell'autobus, bacheche) piu' gruppi di cassonetti lungo le vie del paese, e i cartelli
## stradali usati da road_builder (STOP, attraversamento pedonale, limite 50, inizio paese).
## Tutto low-poly con primitive di Godot; gli oggetti grandi hanno una collisione a scatola.

const DETAIL_DATA := "res://data/osm_detail.json"
const POLE := Color(0.45, 0.47, 0.50)

var map: Node3D
var root: Node3D
var _mats := {}
var _rng := RandomNumberGenerator.new()
static var _count := 0


func _init(map_node: Node3D) -> void:
	map = map_node


func build() -> void:
	_rng.seed = 4242
	root = Node3D.new()
	root.name = "ArredoStradale"
	map.add_child(root)
	var used: Array[Vector2] = []
	if FileAccess.file_exists(DETAIL_DATA):
		var data = JSON.parse_string(FileAccess.get_file_as_string(DETAIL_DATA))
		if data is Dictionary:
			for el in data.get("elements", []):
				if el.get("type") != "node":
					continue
				var t: Dictionary = el.get("tags", {})
				var p: Vector2 = map.geo_to_local(el["lat"], el["lon"])
				var kind := ""
				match String(t.get("amenity", "")):
					"recycling", "waste_disposal": kind = "bins"
					"drinking_water": kind = "fountain"
					"bench": kind = "bench"
					"fuel": kind = "fuel"
				if t.get("highway", "") == "bus_stop":
					kind = "bus"
				elif t.get("tourism", "") == "information":
					kind = "info"
				if kind == "":
					continue
				_spawn(kind, p, String(t.get("name", "")))
				used.append(p)
	_generated_bins(used)


# ------------------------------------------------------------------ posizionamento

## Punto di strada carrabile piu' vicino: [punto3D, distanza].
func _nearest_road(p: Vector2) -> Array:
	var best := INF
	var bp := Vector3.ZERO
	var bw := 6.0
	for r in map.drive_roads:
		var pts: PackedVector3Array = r["points"]
		for q in pts:
			var d := Vector2(q.x, q.z).distance_squared_to(p)
			if d < best:
				best = d
				bp = q
				bw = r["width"]
	return [bp, sqrt(best), bw]


## Posizione e orientamento: l'oggetto guarda la strada piu' vicina e non sta mai sulla carreggiata.
func _place(p: Vector2, min_off: float) -> Transform3D:
	var nr := _nearest_road(p)
	var rp: Vector3 = nr[0]
	var to_road := Vector2(rp.x, rp.z) - p
	if to_road.length() < 0.01:
		to_road = Vector2(0, 1)
	var dir := to_road.normalized()
	var edge: float = float(nr[2]) * 0.5 + min_off
	if nr[1] < edge and nr[1] < 60.0:
		p = Vector2(rp.x, rp.z) - dir * edge
	var y: float = map.height_at(p.x, p.y)
	if map.road_edge_at(p.x, p.y) < 2.5:
		y = maxf(y, rp.y + 0.1)  # sul marciapiede/banchina, non sotto
	var basis := Basis.looking_at(Vector3(-dir.x, 0, -dir.y), Vector3.UP)  # +Z verso la strada
	return Transform3D(basis, Vector3(p.x, y, p.y))


func _spawn(kind: String, p: Vector2, name: String) -> void:
	match kind:
		"bins":
			_bins(_place(p, 1.4))
		"fountain":
			_fountain(_place(p, 1.2))
		"bench":
			_bench(_place(p, 1.6))
		"fuel":
			_fuel(_place(p, 5.0))
		"bus":
			_bus_stop(_place(p, 1.2), name)
		"info":
			_info(_place(p, 1.5))


## Gruppi di cassonetti lungo le vie del paese (~ogni 200 m), dove c'e' spazio e non ci sono incroci.
func _generated_bins(used: Array[Vector2]) -> void:
	for r in map.drive_roads:
		if r["type"] in ["service", "track"]:
			continue
		var pts: PackedVector3Array = r["points"]
		var acc := 120.0
		var side := 1.0
		for k in range(1, pts.size() - 1):
			acc += Vector2(pts[k].x, pts[k].z).distance_to(Vector2(pts[k - 1].x, pts[k - 1].z))
			if acc < 300.0:
				continue
			var c := Vector2(pts[k].x, pts[k].z)
			if not map.is_town(c) or map.near_junction(c):
				continue
			var d := Vector2(pts[k + 1].x - pts[k - 1].x, pts[k + 1].z - pts[k - 1].z).normalized()
			var perp := Vector2(-d.y, d.x) * side
			var p: Vector2 = c + perp * (float(r["width"]) * 0.5 + 1.6)
			var clear := true
			for t: float in [-2.5, 0.0, 2.5]:
				var q: Vector2 = p + d * t
				if map.building_at(q) or map.building_at(q + perp * 1.0) or map.road_edge_at(q.x, q.y) < 0.6:
					clear = false
			for u in used:
				if u.distance_to(p) < 60.0:
					clear = false
			if not clear:
				side = -side
				continue
			used.append(p)
			acc = 0.0
			side = -side
			_bins(_place(p, 1.4))


# ------------------------------------------------------------------ primitive

func _mat(col: Color, emissive := false) -> StandardMaterial3D:
	var key := "%s_%s" % [col.to_html(), emissive]
	if _mats.has(key):
		return _mats[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = 0.8
	if emissive:
		m.emission_enabled = true
		m.emission = col
		m.emission_energy_multiplier = 0.6
	_mats[key] = m
	return m


func _box(parent: Node3D, size: Vector3, pos: Vector3, col: Color, rot := Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	bm.material = _mat(col)
	mi.mesh = bm
	mi.position = pos
	mi.rotation = rot
	parent.add_child(mi)
	return mi


func _cyl(parent: Node3D, rt: float, rb: float, h: float, pos: Vector3, col: Color, segs := 8, rot := Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = rt
	cm.bottom_radius = rb
	cm.height = h
	cm.radial_segments = segs
	cm.rings = 1
	cm.material = _mat(col)
	mi.mesh = cm
	mi.position = pos
	mi.rotation = rot
	parent.add_child(mi)
	return mi


func _label(parent: Node3D, text: String, pos: Vector3, col: Color, size := 64, px := 0.004) -> void:
	var l := Label3D.new()
	l.text = text
	l.font_size = size
	l.pixel_size = px
	l.modulate = col
	l.outline_size = 0
	l.shaded = true
	l.double_sided = false
	l.position = pos
	parent.add_child(l)


func _collider(parent: Node3D, size: Vector3, pos: Vector3) -> void:
	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = size
	cs.shape = sh
	body.add_child(cs)
	body.position = pos
	body.collision_layer = 1
	parent.add_child(body)


func _node(xf: Transform3D, name: String) -> Node3D:
	var n := Node3D.new()
	_count += 1
	n.name = "%s_%d" % [name, _count]  # nomi unici: Godot rinominerebbe i doppioni
	n.transform = xf
	root.add_child(n)
	return n


# ------------------------------------------------------------------ oggetti

## Isola ecologica: indifferenziata, carta, plastica, organico e campana del vetro, in fila lungo la strada.
func _bins(xf: Transform3D) -> void:
	var n := _node(xf, "Cassonetti")
	var cols := [Color(0.38, 0.40, 0.42), Color(0.20, 0.38, 0.68), Color(0.88, 0.76, 0.15), Color(0.45, 0.30, 0.18)]
	var x := -2.6
	for c: Color in cols:
		_box(n, Vector3(1.3, 1.25, 1.0), Vector3(x, 0.68, 0), c)
		_box(n, Vector3(1.34, 0.08, 1.06), Vector3(x, 1.33, 0), c.darkened(0.25))
		for wx: float in [-0.5, 0.5]:
			_cyl(n, 0.08, 0.08, 0.06, Vector3(x + wx, 0.08, 0.42), Color(0.1, 0.1, 0.1), 8, Vector3(0, 0, PI * 0.5))
		x += 1.4
	# campana del vetro verde
	_cyl(n, 0.55, 0.75, 1.5, Vector3(x + 0.2, 0.75, 0), Color(0.18, 0.45, 0.25), 10)
	_cyl(n, 0.0, 0.55, 0.3, Vector3(x + 0.2, 1.65, 0), Color(0.18, 0.45, 0.25), 10)
	_collider(n, Vector3(7.0, 1.4, 1.1), Vector3(-0.6, 0.7, 0))


## Fontanella: colonnina in ghisa verde su base di pietra, con vaschetta.
func _fountain(xf: Transform3D) -> void:
	var n := _node(xf, "Fontanella")
	_box(n, Vector3(0.9, 0.12, 0.7), Vector3(0, 0.06, 0), Color(0.66, 0.64, 0.60))
	_box(n, Vector3(0.6, 0.25, 0.4), Vector3(0, 0.25, 0.1), Color(0.60, 0.58, 0.55))
	_cyl(n, 0.09, 0.13, 1.1, Vector3(0, 0.6, -0.15), Color(0.15, 0.30, 0.20), 8)
	_cyl(n, 0.12, 0.12, 0.08, Vector3(0, 1.18, -0.15), Color(0.15, 0.30, 0.20), 8)
	_cyl(n, 0.025, 0.025, 0.25, Vector3(0, 0.95, -0.02), Color(0.55, 0.50, 0.35), 6, Vector3(PI * 0.5, 0, 0))
	_collider(n, Vector3(0.9, 1.2, 0.7), Vector3(0, 0.6, 0))


## Panchina in legno su piedi in ghisa, girata verso la strada.
func _bench(xf: Transform3D) -> void:
	var n := _node(xf, "Panchina")
	var wood := Color(0.50, 0.33, 0.18)
	for i in 3:
		_box(n, Vector3(1.8, 0.04, 0.12), Vector3(0, 0.45, -0.15 + i * 0.14), wood)
	for i in 2:
		_box(n, Vector3(1.8, 0.12, 0.04), Vector3(0, 0.62 + i * 0.16, -0.26), wood, Vector3(-0.2, 0, 0))
	for sx: float in [-0.75, 0.75]:
		_box(n, Vector3(0.06, 0.45, 0.45), Vector3(sx, 0.22, -0.05), Color(0.15, 0.16, 0.17))
	_collider(n, Vector3(1.8, 0.5, 0.5), Vector3(0, 0.25, -0.05))


## Distributore: pensilina bianca su quattro pilastri, due colonnine e il totem dei prezzi.
func _fuel(xf: Transform3D) -> void:
	var n := _node(xf, "Distributore")
	_box(n, Vector3(9.0, 0.6, 6.0), Vector3(0, 4.7, 0), Color(0.94, 0.94, 0.92))
	_box(n, Vector3(9.05, 0.22, 6.05), Vector3(0, 4.45, 0), Color(0.75, 0.12, 0.10))
	for sx: float in [-3.5, 3.5]:
		for sz: float in [-2.2, 2.2]:
			_box(n, Vector3(0.35, 4.4, 0.35), Vector3(sx, 2.2, sz), Color(0.90, 0.90, 0.88))
	_box(n, Vector3(8.0, 0.18, 1.2), Vector3(0, 0.09, 0), Color(0.70, 0.68, 0.64))
	for sx: float in [-1.8, 1.8]:
		_box(n, Vector3(0.9, 1.7, 0.5), Vector3(sx, 1.0, 0), Color(0.92, 0.92, 0.90))
		_box(n, Vector3(0.92, 0.35, 0.52), Vector3(sx, 1.65, 0), Color(0.75, 0.12, 0.10))
		_box(n, Vector3(0.5, 0.35, 0.53), Vector3(sx, 1.2, 0), Color(0.15, 0.18, 0.22))
		_collider(n, Vector3(0.9, 1.8, 0.5), Vector3(sx, 0.9, 0))
	for sx: float in [-3.5, 3.5]:
		for sz: float in [-2.2, 2.2]:
			_collider(n, Vector3(0.35, 4.4, 0.35), Vector3(sx, 2.2, sz))
	# totem dei prezzi verso la strada
	_box(n, Vector3(1.2, 3.0, 0.3), Vector3(5.8, 1.5, 2.6), Color(0.94, 0.94, 0.92))
	_box(n, Vector3(1.0, 0.6, 0.32), Vector3(5.8, 2.6, 2.6), Color(0.75, 0.12, 0.10))
	_label(n, "1,79\n1,69", Vector3(5.8, 1.6, 2.77), Color(0.1, 0.1, 0.1), 48, 0.006)
	_collider(n, Vector3(1.2, 3.0, 0.3), Vector3(5.8, 1.5, 2.6))


## Fermata dell'autobus: palina con cartello e pensilina in vetro con panchina.
func _bus_stop(xf: Transform3D, name: String) -> void:
	var n := _node(xf, "FermataBus")
	_cyl(n, 0.04, 0.04, 2.6, Vector3(1.8, 1.3, 0.3), POLE, 6)
	_box(n, Vector3(0.5, 0.6, 0.03), Vector3(1.8, 2.45, 0.3), Color(0.95, 0.80, 0.10))
	_label(n, "BUS", Vector3(1.8, 2.5, 0.32), Color(0.1, 0.15, 0.35), 64, 0.004)
	if name != "":
		_label(n, name, Vector3(1.8, 2.25, 0.32), Color(0.1, 0.1, 0.1), 32, 0.003)
	# pensilina
	_box(n, Vector3(3.0, 0.08, 1.4), Vector3(-0.3, 2.5, -0.4), Color(0.30, 0.32, 0.35))
	for sx: float in [-1.7, 1.1]:
		_box(n, Vector3(0.08, 2.5, 0.08), Vector3(sx, 1.25, 0.2), Color(0.30, 0.32, 0.35))
	_box(n, Vector3(3.0, 2.2, 0.04), Vector3(-0.3, 1.3, -1.05), Color(0.65, 0.75, 0.80))
	_box(n, Vector3(2.0, 0.06, 0.4), Vector3(-0.3, 0.48, -0.8), Color(0.50, 0.33, 0.18))
	_collider(n, Vector3(3.0, 2.5, 0.1), Vector3(-0.3, 1.25, -1.05))


## Bacheca / cartello escursionistico: pannello marrone su due pali.
func _info(xf: Transform3D) -> void:
	var n := _node(xf, "Bacheca")
	var wood := Color(0.40, 0.27, 0.15)
	for sx: float in [-0.55, 0.55]:
		_box(n, Vector3(0.1, 2.0, 0.1), Vector3(sx, 1.0, 0), wood)
	_box(n, Vector3(1.3, 0.9, 0.06), Vector3(0, 1.45, 0.04), Color(0.45, 0.28, 0.14))
	_box(n, Vector3(1.15, 0.75, 0.02), Vector3(0, 1.45, 0.08), Color(0.92, 0.90, 0.82))
	_label(n, "Sentieri CAI\nSan Benedetto", Vector3(0, 1.5, 0.1), Color(0.2, 0.15, 0.1), 40, 0.004)
	_collider(n, Vector3(1.3, 2.0, 0.2), Vector3(0, 1.0, 0))


# ------------------------------------------------------------------ cartelli stradali

## Cartello stradale su palo (+Z = faccia visibile). kind: stop, crossing, limit50, town.
func traffic_sign(kind: String, xf: Transform3D, text := "") -> void:
	if root == null:
		root = Node3D.new()
		root.name = "ArredoStradale"
		map.add_child(root)
	var n := _node(xf, "Cartello_" + kind)
	var top := 2.25
	_cyl(n, 0.035, 0.035, top + 0.3, Vector3(0, (top + 0.3) * 0.5, -0.04), POLE, 6)
	var face := Vector3(PI * 0.5, 0, 0)  # disco rivolto verso +Z
	match kind:
		"stop":
			_cyl(n, 0.42, 0.42, 0.03, Vector3(0, top, 0), Color(0.95, 0.95, 0.95), 8, face + Vector3(0, 0, PI / 8.0))
			_cyl(n, 0.38, 0.38, 0.035, Vector3(0, top, 0.003), Color(0.78, 0.08, 0.08), 8, face + Vector3(0, 0, PI / 8.0))
			_label(n, "STOP", Vector3(0, top, 0.025), Color(1, 1, 1), 64, 0.0028)
		"crossing":
			_box(n, Vector3(0.6, 0.6, 0.03), Vector3(0, top, 0), Color(0.10, 0.30, 0.70))
			_cyl(n, 0.27, 0.27, 0.02, Vector3(0, top - 0.04, 0.02), Color(0.97, 0.97, 0.97), 3, face + Vector3(0, 0, -PI * 0.5))
			_box(n, Vector3(0.05, 0.16, 0.01), Vector3(0, top - 0.08, 0.035), Color(0.1, 0.1, 0.1))
			_cyl(n, 0.03, 0.03, 0.01, Vector3(0, top + 0.03, 0.035), Color(0.1, 0.1, 0.1), 8, face)
			for dx: float in [-0.12, 0.0, 0.12]:
				_box(n, Vector3(0.06, 0.03, 0.01), Vector3(dx, top - 0.2, 0.035), Color(0.1, 0.1, 0.1))
		"limit50":
			_cyl(n, 0.32, 0.32, 0.03, Vector3(0, top, 0), Color(0.80, 0.08, 0.08), 16, face)
			_cyl(n, 0.25, 0.25, 0.035, Vector3(0, top, 0.003), Color(0.97, 0.97, 0.97), 16, face)
			_label(n, "50", Vector3(0, top, 0.025), Color(0.05, 0.05, 0.05), 96, 0.004)
		"town":
			var w := maxf(1.6, text.length() * 0.075 + 0.3)
			_box(n, Vector3(w + 0.08, 0.62, 0.03), Vector3(0, top, 0), Color(0.08, 0.08, 0.08))
			_box(n, Vector3(w, 0.54, 0.035), Vector3(0, top, 0.002), Color(0.97, 0.97, 0.95))
			_label(n, text, Vector3(0, top, 0.025), Color(0.05, 0.05, 0.05), 56, 0.0027)
			# secondo palo per i cartelli larghi
			_cyl(n, 0.035, 0.035, top + 0.3, Vector3(w * 0.4, (top + 0.3) * 0.5, -0.04), POLE, 6)
			n.get_child(0).position.x = -w * 0.4
