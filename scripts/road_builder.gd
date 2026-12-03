extends RefCounted
## Strade dettagliate, sul modello di quelle viste su Street View a San Benedetto:
## - asfalto con "gonne" laterali che scendono nel terreno (niente bordi frastagliati)
## - in paese: marciapiedi rialzati con cordolo, strisce pedonali agli incroci, lampioni
## - strade principali: linea di mezzeria tratteggiata e linee laterali bianche
## - fuori paese, dove il pendio scende: guardrail
## - strade di campagna strette: asfalto piu' chiaro, niente segnaletica

const DRIVABLE := [
	"motorway", "trunk", "primary", "secondary", "tertiary", "motorway_link", "trunk_link",
	"primary_link", "secondary_link", "tertiary_link", "unclassified", "residential",
	"living_street", "service", "road",
]
const MARKED := ["motorway", "trunk", "primary", "secondary", "tertiary", "motorway_link",
	"trunk_link", "primary_link", "secondary_link", "tertiary_link", "unclassified"]

const ASPHALT := Color(0.27, 0.27, 0.29)
const ASPHALT_MAJOR := Color(0.23, 0.23, 0.25)
const ASPHALT_RURAL := Color(0.38, 0.37, 0.36)
const GRAVEL := Color(0.55, 0.47, 0.35)
const FOOTPATH := Color(0.60, 0.58, 0.54)
const BANK := Color(0.42, 0.47, 0.31)  # scarpata erbosa
# l'alfa del colore dice allo shader (surface_detail, modo 4) che trama disegnare
const CURB := Color(0.72, 0.71, 0.68, 0.6)
const SIDEWALK := Color(0.58, 0.55, 0.52, 0.8)
const SIDEWALK_PORFIDO := Color(0.50, 0.42, 0.38, 0.7)
const PAINT := Color(0.92, 0.92, 0.88, 0.5)
const RAIL := Color(0.68, 0.70, 0.72)
const LAMP := Color(0.22, 0.23, 0.25)

const SIDEWALK_W := 1.6
const CURB_H := 0.15

var map: Node3D
var _index := {}  # Vector2i cella -> Array di [road_idx, sample_idx]
const CELL := 8.0

var surface: SurfaceTool
var details: SurfaceTool
var rails: SurfaceTool
var rail_faces := PackedVector3Array()
var road_faces := PackedVector3Array()  # collisione di carreggiate e marciapiedi
var lamp_transforms: Array[Transform3D] = []
var _signs: Array = []  # [nome, posizione] per evitare doppioni
var furn: RefCounted  # street_furniture.gd: cartelli stradali
var walls_st: SurfaceTool  # muri di sostegno
var terrain_st: SurfaceTool  # scarpate di terreno a dettaglio fine dietro i muri
var _any_wall := false
var fillet_count := 0
var fillet_why := {}
var _tsigns: Array[Vector2] = []  # cartelli stradali gia' piazzati
var _town_signs: Array[Vector2] = []  # entrate del paese gia' segnalate


func _init(map_node: Node3D) -> void:
	map = map_node


func build(roads: Array) -> void:
	surface = map.new_st()
	details = map.new_st()
	# coordinate "lungo la strada" (UV = scostamento laterale, distanza; UV2.y = 1 se valide):
	# per tutto il resto restano a zero
	for st0 in [surface, details]:
		st0.set_uv(Vector2.ZERO)
		st0.set_uv2(Vector2.ZERO)
	rails = map.new_st()
	walls_st = map.new_st()
	terrain_st = map.new_st()
	furn = load("res://scripts/street_furniture.gd").new(map)
	_build_index(roads)
	for ri in roads.size():
		_build_road(roads, ri)
	map.commit_st(surface, false, "Strade")
	map.commit_st(details, false, "Segnaletica")
	map.commit_st(rails, true, "Guardrail")
	map.commit_st(walls_st, true, "MuriDiSostegno")
	if _any_wall:
		map.commit_terrain_st(terrain_st, "ScarpateDettaglio")
	if rail_faces.size() > 0:
		var body := StaticBody3D.new()
		body.name = "GuardrailCollisioni"
		var cs := CollisionShape3D.new()
		var shape := ConcavePolygonShape3D.new()
		shape.backface_collision = true
		shape.set_faces(rail_faces)
		cs.shape = shape
		body.add_child(cs)
		map.add_child(body)
	_build_lamps()
	print("RACCORDI curvi=%d scartati=%s" % [fillet_count, fillet_why])
	if road_faces.size() > 0:
		var rbody := StaticBody3D.new()
		rbody.name = "StradeCollisioni"
		var rcs := CollisionShape3D.new()
		var rshape := ConcavePolygonShape3D.new()
		rshape.backface_collision = true
		rshape.set_faces(road_faces)
		rcs.shape = rshape
		rbody.add_child(rcs)
		map.add_child(rbody)


# ---------------------------------------------------------------- indice spaziale

func _build_index(roads: Array) -> void:
	for ri in roads.size():
		var r: Dictionary = roads[ri]
		if r["w"] < 2.9:
			continue
		var dense: PackedVector2Array = r["dense"]
		for k in dense.size():
			var c := Vector2i(floori(dense[k].x / CELL), floori(dense[k].y / CELL))
			if not _index.has(c):
				_index[c] = []
			_index[c].append([ri, k])


## Vero se p cade sulla carreggiata di un'altra strada (con margine): serve per interrompere
## marciapiedi e segnaletica agli incroci.
func _near_other(roads: Array, ri: int, p: Vector2, margin: float) -> int:
	var c := Vector2i(floori(p.x / CELL), floori(p.y / CELL))
	var best := -1
	for dx in range(-2, 3):
		for dy in range(-2, 3):
			var key := c + Vector2i(dx, dy)
			if not _index.has(key):
				continue
			for e in _index[key]:
				if e[0] == ri:
					continue
				var other: Dictionary = roads[e[0]]
				var q: Vector2 = other["dense"][e[1]]
				var lim: float = other["w"] * 0.5 + margin
				if p.distance_squared_to(q) < lim * lim:
					best = maxi(best, int(other.get("rank", 0)))
	return best


# ---------------------------------------------------------------- singola strada

func _build_road(roads: Array, ri: int) -> void:
	var r: Dictionary = roads[ri]
	var hw_type: String = r["type"]
	var w: float = r["w"]
	var hw := w * 0.5
	var dense: PackedVector2Array = r["dense"]
	var n := dense.size()
	if n < 2:
		return
	var drivable := hw_type in DRIVABLE
	var wide := w >= 2.9

	# quote: strade larghe sulla loro quota liscia, sentieri appoggiati al terreno
	var ys := PackedFloat32Array()
	ys.resize(n)
	for k in n:
		if wide:
			ys[k] = r["hs"][k] + 0.08 + 0.004 * int(r.get("rank", 0))  # la strada piu' importante sta sopra agli imbocchi
		else:
			ys[k] = map.height_at(dense[k].x, dense[k].y) + 0.1

	# perpendicolari per vertice (media dei segmenti adiacenti)
	var perps := PackedVector2Array()
	perps.resize(n)
	for k in n:
		var a := dense[maxi(k - 1, 0)]
		var b := dense[mini(k + 1, n - 1)]
		var d := (b - a)
		if d.length_squared() < 0.0001:
			d = Vector2(1, 0)
		d = d.normalized()
		perps[k] = Vector2(-d.y, d.x)

	# paese / incroci (strade vere) / passi carrai (strade di servizio)
	var town := PackedByteArray()
	var cut := PackedByteArray()
	var drive_in := PackedByteArray()
	town.resize(n)
	cut.resize(n)
	drive_in.resize(n)
	for k in n:
		town[k] = 1 if map.is_town(dense[k]) else 0
		var orank := _near_other(roads, ri, dense[k], 1.8) if drivable else -1
		cut[k] = 1 if orank >= 1 else 0
		drive_in[k] = 1 if orank == 0 else 0

	# larghezza per lato: la strada non entra mai dentro le case
	var free_l := PackedFloat32Array()
	var free_r := PackedFloat32Array()
	var hl := PackedFloat32Array()
	var hr := PackedFloat32Array()
	free_l.resize(n)
	free_r.resize(n)
	hl.resize(n)
	hr.resize(n)
	var reach := hw + SIDEWALK_W + 0.4
	for k in n:
		free_l[k] = _free_width(dense[k], -perps[k], reach) if wide else reach
		free_r[k] = _free_width(dense[k], perps[k], reach) if wide else reach
		var min_half := minf(1.6, hw)
		hl[k] = clampf(free_l[k] - 0.25, min_half, hw)
		hr[k] = clampf(free_r[k] - 0.25, min_half, hw)
	hl = _smooth_min(hl)
	hr = _smooth_min(hr)

	# colore del manto
	var col := ASPHALT
	if hw_type in ["motorway", "trunk", "primary", "secondary"]:
		col = ASPHALT_MAJOR
	elif hw_type in ["track", "path", "bridleway"]:
		col = GRAVEL
	elif hw_type in ["footway", "pedestrian", "steps", "cycleway"]:
		col = FOOTPATH
	elif hw_type in ["unclassified", "residential", "service"] and _mostly_rural(town):
		col = ASPHALT_RURAL

	var all := PackedByteArray()
	all.resize(n)
	all.fill(1)

	# quote dei due bordi: dove la strada entra nella carreggiata di una principale,
	# ogni bordo prende la quota della principale in quel punto (superfici coincidenti)
	var y_l := ys.duplicate()
	var y_r := ys.duplicate()
	if r.has("dom"):
		var dom: PackedInt32Array = r["dom"]
		var dom_j: PackedInt32Array = r["dom_j"]
		var lift := 0.08 + 0.004 * int(r.get("rank", 0))
		for k in n:
			if dom[k] < 0:
				continue
			var q: Dictionary = roads[dom[k]]
			y_l[k] = map.height_on_road_near(q, dom_j[k], dense[k] - perps[k] * hl[k]) + lift
			y_r[k] = map.height_on_road_near(q, dom_j[k], dense[k] + perps[k] * hr[k]) + lift

	var neg_hl := _scaled(hl, -1.0)
	# carreggiata + scarpate laterali
	_strip(surface, dense, perps, neg_hl, hr, y_l, y_r, all, col, wide)
	_bank_v(surface, dense, perps, hr, 1.0, y_r, all)
	_bank_v(surface, dense, perps, neg_hl, -1.0, y_l, all)
	if not drivable:
		return
	# raccordi curvi agli incroci: dove questa via si immette in un'altra, gli spigoli diventano curve
	if wide and hw_type != "service" and n > 3:
		for end_k: int in [0, n - 1]:
			_junction_fillets(roads, ri, dense, ys, perps, hl, hr, cut, end_k, col)

	# marciapiedi per lato: solo in paese, solo dove c'e' spazio fino alle case;
	# continuano (ribassati) davanti ai passi carrai, finiscono con una rampa agli incroci
	var has_walk := [false, false]
	var walks := []
	var pave := SIDEWALK_PORFIDO if _near_center(dense) else SIDEWALK
	for side_i in 2:
		var s := -1.0 if side_i == 0 else 1.0
		var half := hl if side_i == 0 else hr
		var free := free_l if side_i == 0 else free_r
		var ye := y_l if side_i == 0 else y_r
		var walk := PackedByteArray()
		walk.resize(n)
		var width := PackedFloat32Array()
		width.resize(n)
		var sp3: Vector3 = map.spawn_point
		for k in n:
			var room := free[k] - half[k] - 0.15
			width[k] = clampf(room, 0.0, SIDEWALK_W)
			# marciapiede solo dove ci sono case su quel lato (entro 20 m) o in centro paese
			var houses := _free_width(dense[k], perps[k] * s, 20.0) < 20.0 \
					or dense[k].distance_to(Vector2(sp3.x, sp3.z)) < 180.0
			walk[k] = 1 if (town[k] == 1 and cut[k] == 0 and w >= 4.5 and hw_type != "service" \
					and room >= 0.9 and houses) else 0
		walk = _clean_mask(walk, cut)
		width = _smooth_min(width)
		walks.append(walk)
		for k in n:
			has_walk[side_i] = has_walk[side_i] or walk[k] == 1
		if not has_walk[side_i]:
			continue
		var top := PackedFloat32Array()
		top.resize(n)
		for k in n:
			var low: bool = drive_in[k] == 1 or (k > 0 and walk[k - 1] == 0) or (k < n - 1 and walk[k + 1] == 0) or k == 0 or k == n - 1
			top[k] = ye[k] + (0.03 if low else CURB_H)
		var inner := PackedFloat32Array()
		var outer := PackedFloat32Array()
		var curb_o := PackedFloat32Array()
		inner.resize(n)
		outer.resize(n)
		curb_o.resize(n)
		for k in n:
			inner[k] = half[k] * s
			outer[k] = (half[k] + width[k]) * s
			curb_o[k] = (half[k] + 0.15) * s
		var a_off := inner if s < 0.0 else inner
		_strip(details, dense, perps, outer if s < 0.0 else inner, inner if s < 0.0 else outer, top, top, walk, pave, true)
		_strip(details, dense, perps, curb_o if s < 0.0 else a_off, inner if s < 0.0 else curb_o, _offset(top, 0.005), _offset(top, 0.005), walk, CURB, false)
		_vwall_v(details, dense, perps, inner, s, top, ye, walk, CURB)
		_bank_v(details, dense, perps, outer, s, top, walk)
		# percorso per i pedoni: tratti continui di marciapiede, a meta' larghezza
		var run := PackedVector3Array()
		for k in n:
			if walk[k] == 1 and width[k] > 0.7:
				var q := dense[k] + perps[k] * s * (half[k] + width[k] * 0.55)
				run.append(Vector3(q.x, top[k], q.y))
			else:
				if run.size() >= 6:
					map.sidewalk_paths.append(run)
				run = PackedVector3Array()
		if run.size() >= 6:
			map.sidewalk_paths.append(run)

	# segnaletica orizzontale: mezzeria tratteggiata e linee laterali (anche sulle comunali del paese)
	var marked := (hw_type in MARKED or hw_type in ["residential", "living_street"]) and w >= 5.5 and col != ASPHALT_RURAL
	if marked:
		var paint_mask := PackedByteArray()
		paint_mask.resize(n)
		var dash := PackedByteArray()
		dash.resize(n)
		var dist := 0.0
		var c_a := PackedFloat32Array()
		var c_b := PackedFloat32Array()
		var e_ra := PackedFloat32Array()
		var e_rb := PackedFloat32Array()
		var e_la := PackedFloat32Array()
		var e_lb := PackedFloat32Array()
		for arr in [c_a, c_b, e_ra, e_rb, e_la, e_lb]:
			arr.resize(n)
		for k in n:
			if k > 0:
				dist += dense[k].distance_to(dense[k - 1])
			var wide_enough := hl[k] + hr[k] >= 4.6
			paint_mask[k] = 1 if (cut[k] == 0 and wide_enough) else 0
			dash[k] = 1 if (paint_mask[k] == 1 and fmod(dist, 9.0) < 4.5) else 0
			var mid := (hr[k] - hl[k]) * 0.5
			c_a[k] = mid - 0.07
			c_b[k] = mid + 0.07
			e_ra[k] = hr[k] - 0.35
			e_rb[k] = hr[k] - 0.22
			e_la[k] = -hl[k] + 0.22
			e_lb[k] = -hl[k] + 0.35
		var yp_l := _offset(y_l, 0.012)
		var yp_r := _offset(y_r, 0.012)
		# mezzeria alla quota reale dell'asfalto in quel punto (media dei due bordi negli imbocchi inclinati)
		var yp_c := PackedFloat32Array()
		yp_c.resize(n)
		for k in n:
			var tc := clampf((c_a[k] + 0.07 + hl[k]) / maxf(hl[k] + hr[k], 0.01), 0.0, 1.0)
			yp_c[k] = lerpf(y_l[k], y_r[k], tc) + 0.012
		_strip(details, dense, perps, c_a, c_b, yp_c, yp_c, dash, PAINT, false)
		if not has_walk[1]:
			_strip(details, dense, perps, e_ra, e_rb, yp_r, yp_r, paint_mask, PAINT, false)
		if not has_walk[0]:
			_strip(details, dense, perps, e_la, e_lb, yp_l, yp_l, paint_mask, PAINT, false)

	# strisce pedonali dove il marciapiede riprende dopo un incrocio
	var zebra_ks: Array[Vector2i] = []  # (campione, verso)
	if has_walk[0] or has_walk[1]:
		for k in range(1, n - 1):
			var zdir := 0
			if cut[k - 1] == 1 and cut[k] == 0 and town[k] == 1:
				zdir = 1
			elif cut[k + 1] == 1 and cut[k] == 0 and town[k] == 1:
				zdir = -1
			if zdir != 0 and _zebra_fits(roads, ri, dense, perps, k, zdir, minf(hl[k], hr[k])):
				_zebra(dense, ys, perps, k, zdir, minf(hl[k], hr[k]))
				zebra_ks.append(Vector2i(k, zdir))

	# lampioni ogni ~30 m in paese, alternati sui due lati, sul marciapiede se c'e'
	var acc := 15.0
	var side := 1.0
	for k in range(1, n):
		acc += dense[k].distance_to(dense[k - 1])
		if acc < 30.0 or town[k] == 0 or cut[k] == 1:
			continue
		var si := 0 if side < 0.0 else 1
		var half_k: float = hl[k] if si == 0 else hr[k]
		var free_k: float = free_l[k] if si == 0 else free_r[k]
		var on_walk: bool = walks[si][k] == 1
		var off := (half_k + (minf(SIDEWALK_W, free_k - half_k) - 0.35 if on_walk else 0.6)) * side
		if not on_walk and free_k < half_k + 1.0:
			side = -side
			continue  # niente spazio: una casa sul bordo della strada
		acc = 0.0
		var p := dense[k] + perps[k] * off
		var base_y: float = ys[k] + (CURB_H if on_walk else 0.0)
		var toward := Vector3(-perps[k].x * side, 0, -perps[k].y * side)
		lamp_transforms.append(Transform3D(Basis.looking_at(-toward, Vector3.UP), Vector3(p.x, base_y, p.y)))
		side = -side

	# targhe con il nome della via agli incroci in paese
	var nm: String = r.get("name", "")
	if nm != "" and n > 4:
		for end_k: int in [0, n - 1]:
			if town[end_k] == 1 and map.near_junction(dense[end_k]):
				var k := 2 if end_k == 0 else n - 3
				if free_r[k] > hr[k] + 0.9:
					_add_sign(nm, dense[k], ys[k], perps[k], hr[k] + minf(SIDEWALK_W - 0.3, free_r[k] - hr[k] - 0.4))

	# muri di sostegno dove la strada taglia la collina (lato a monte)
	var wall_masks: Array = [PackedByteArray(), PackedByteArray()]
	if drivable and wide and hw_type != "service" and n > 5:
		for side_i in 2:
			var s := -1.0 if side_i == 0 else 1.0
			var half := hl if side_i == 0 else hr
			var free := free_l if side_i == 0 else free_r
			var walk: PackedByteArray = walks[side_i]
			wall_masks[side_i] = _retaining_wall(roads, ri, dense, ys, perps, half, free, walk, cut, drive_in, s)

	# segnaletica verticale
	if drivable and wide and hw_type != "service" and n > 6:
		var own_rank := int(r.get("rank", 0))
		# STOP (con linea d'arresto) dove la via sbuca su una strada piu' importante
		for end_k: int in [0, n - 1]:
			if _near_other(roads, ri, dense[end_k], 1.8) <= own_rank:
				continue
			var k := 3 if end_k == 0 else n - 4
			var fwd := 1.0 if end_k == n - 1 else -1.0  # verso di marcia di chi arriva all'incrocio
			var right := perps[k] * fwd
			var half_k: float = hr[k] if fwd > 0 else hl[k]
			var free_k: float = free_r[k] if fwd > 0 else free_l[k]
			if free_k > half_k + 0.8:
				var tdir := (dense[mini(k + 1, n - 1)] - dense[maxi(k - 1, 0)]).normalized() * fwd
				_traffic_sign("stop", dense[k] + right * minf(free_k - 0.4, half_k + 0.9), ys[k], tdir, town[k] == 1)
			var ks := 2 if end_k == 0 else n - 3
			_stop_line(dense[ks], ys[ks], perps[ks] * fwd, (hr[ks] if fwd > 0 else hl[ks]))
		# cartelli di attraversamento pedonale accanto alle strisce
		for zk in zebra_ks:
			var k := zk.x
			if k >= 1 and k <= n - 2:
				# un cartello solo, per chi arriva verso le strisce dall'interno della via
				for fwd: float in [float(-zk.y)]:
					var half_k: float = hr[k] if fwd > 0 else hl[k]
					var free_k: float = free_r[k] if fwd > 0 else free_l[k]
					if free_k > half_k + 0.8:
						var tdir := (dense[k + 1] - dense[k - 1]).normalized() * fwd
						_traffic_sign("crossing", dense[k] + perps[k] * fwd * minf(free_k - 0.4, half_k + 0.9), ys[k], tdir, true)
		# inizio paese e limite 50 sulle strade principali
		if hw_type in ["primary", "secondary", "tertiary"]:
			for k in range(20, n - 21):
				# entrata vera: almeno 40 m di campagna prima e 80 m di paese dopo
				var enter_f := town[k] == 1 and town.slice(k - 10, k).count(1) == 0 and town.slice(k, k + 20).count(0) == 0
				var enter_b := town[k] == 1 and town.slice(k + 1, k + 11).count(1) == 0 and town.slice(k - 19, k + 1).count(0) == 0
				if not (enter_f or enter_b):
					continue
				var far := true
				for q in _town_signs:
					if q.distance_to(dense[k]) < 300.0:
						far = false
				if not far:
					continue
				_town_signs.append(dense[k])
				var fwd := 1.0 if enter_f else -1.0
				var half_k: float = hr[k] if fwd > 0 else hl[k]
				var free_k: float = free_r[k] if fwd > 0 else free_l[k]
				if free_k < half_k + 1.5 or cut[k] == 1:
					continue
				var tdir := (dense[k + 1] - dense[k - 1]).normalized() * fwd
				var pos := dense[k] + perps[k] * fwd * (half_k + 1.3)
				_traffic_sign("town", pos, ys[k], tdir, false, "San Benedetto Val di Sambro")
				var k2 := clampi(k + int(fwd) * 2, 1, n - 2)
				_traffic_sign("limit50", dense[k2] + perps[k2] * fwd * (half_k + 1.1), ys[k2], tdir, false)

	# recinzioni dei giardini: in paese, dove tra strada e casa c'e' un giardino (> 2.5 m liberi),
	# muretto in pietra con cancellata oppure siepe, con un cancello ogni ~25 m
	if town.count(1) > 0 and hw_type in ["residential", "unclassified", "living_street", "tertiary", "secondary"]:
		for side_i in 2:
			var s := -1.0 if side_i == 0 else 1.0
			var half := hl if side_i == 0 else hr
			var free := free_l if side_i == 0 else free_r
			var walk: PackedByteArray = walks[side_i]
			var mask := PackedByteArray()
			mask.resize(n)
			var offs := PackedFloat32Array()
			offs.resize(n)
			for k in n:
				var edge: float = half[k] + (minf(SIDEWALK_W, free[k] - half[k] - 0.15) if walk[k] == 1 else 0.3)
				offs[k] = (edge + 0.25) * s
				mask[k] = 0
				var wm: PackedByteArray = wall_masks[side_i]
				if wm.size() == n and wm[k] == 1:
					continue  # c'e' gia' il muro di sostegno
				if town[k] == 0 or cut[k] == 1 or drive_in[k] == 1 or k % 9 == 4 or free[k] < edge + 2.0:
					continue
				# giardino solo se dietro c'e' davvero una casa (entro 20 m) e la recinzione non tocca altre strade
				var house := _free_width(dense[k], perps[k] * s, 20.0)
				var fp := dense[k] + perps[k] * offs[k]
				if house < 20.0 and house > edge + 2.0 and _near_other(roads, ri, fp, 0.8) < 0:
					mask[k] = 1
			var hedge := (ri + side_i) % 3 == 0
			_garden_fence(dense, ys, perps, offs, mask, hedge, s)

	# guardrail sul lato a valle delle strade extraurbane
	if hw_type in MARKED or hw_type == "residential":
		for s: float in [-1.0, 1.0]:
			var mask := PackedByteArray()
			mask.resize(n)
			var any := false
			for k in n:
				var half_k: float = hl[k] if s < 0.0 else hr[k]
				var probe := dense[k] + perps[k] * (half_k + 7.0) * s
				var drop: float = ys[k] - map.raw_height_at(probe.x, probe.y)
				mask[k] = 1 if (town[k] == 0 and cut[k] == 0 and drop > 2.0) else 0
				any = any or mask[k] == 1
			if any:
				_guardrail(dense, ys, perps, (hw + 0.45) * s, mask)


## Distanza libera (fino a max_d) dal punto p nella direzione dir prima di entrare in un edificio.
func _free_width(p: Vector2, dir: Vector2, max_d: float) -> float:
	var t := 0.5
	while t < max_d:
		if map.building_at(p + dir * t):
			return t
		t += 0.35
	return max_d


## Minimo locale (per non entrare nelle case fra un campione e l'altro) e poi media leggera.
func _smooth_min(v: PackedFloat32Array) -> PackedFloat32Array:
	var n := v.size()
	var m := v.duplicate()
	for k in n:
		m[k] = minf(v[maxi(k - 1, 0)], minf(v[k], v[mini(k + 1, n - 1)]))
	var out := m.duplicate()
	for k in range(1, n - 1):
		out[k] = minf(m[k], (m[k - 1] + m[k] * 2.0 + m[k + 1]) * 0.25)
	return out


func _scaled(v: PackedFloat32Array, f: float) -> PackedFloat32Array:
	var out := v.duplicate()
	for k in out.size():
		out[k] *= f
	return out


func _offset(v: PackedFloat32Array, d: float) -> PackedFloat32Array:
	var out := v.duplicate()
	for k in out.size():
		out[k] += d
	return out


## Nastro orizzontale con offset laterali e quote per vertice; con collide aggiunge la collisione.
func _strip(st: SurfaceTool, pts: PackedVector2Array, perps: PackedVector2Array, oa: PackedFloat32Array,
		ob: PackedFloat32Array, ya: PackedFloat32Array, yb: PackedFloat32Array, mask: PackedByteArray,
		col: Color, collide: bool) -> void:
	st.set_color(col)
	st.set_normal(Vector3.UP)
	var along := _along(pts)
	var carriage := col.a > 0.99  # carreggiata: lo shader disegna tracce delle ruote, tombini, caditoie
	for k in pts.size() - 1:
		if mask[k] == 0 or mask[k + 1] == 0:
			continue
		var a0 := pts[k] + perps[k] * oa[k]
		var a1 := pts[k] + perps[k] * ob[k]
		var b0 := pts[k + 1] + perps[k + 1] * oa[k + 1]
		var b1 := pts[k + 1] + perps[k + 1] * ob[k + 1]
		var va0 := Vector3(a0.x, ya[k], a0.y)
		var va1 := Vector3(a1.x, yb[k], a1.y)
		var vb0 := Vector3(b0.x, ya[k + 1], b0.y)
		var vb1 := Vector3(b1.x, yb[k + 1], b1.y)
		var hk := (ob[k] - oa[k]) * 0.5 if carriage else 0.0
		var hk1 := (ob[k + 1] - oa[k + 1]) * 0.5 if carriage else 0.0
		# centro della carreggiata (le due meta' possono essere diverse)
		var ck := (ob[k] + oa[k]) * 0.5 if carriage else 0.0
		var ck1 := (ob[k + 1] + oa[k + 1]) * 0.5 if carriage else 0.0
		var uvs := {
			va0: [Vector2(oa[k] - ck, along[k]), Vector2(hk, 1)],
			va1: [Vector2(ob[k] - ck, along[k]), Vector2(hk, 1)],
			vb0: [Vector2(oa[k + 1] - ck1, along[k + 1]), Vector2(hk1, 1)],
			vb1: [Vector2(ob[k + 1] - ck1, along[k + 1]), Vector2(hk1, 1)],
		}
		_tri_uv(st, va0, va1, vb1, uvs)
		_tri_uv(st, va0, vb1, vb0, uvs)
		if collide:
			road_faces.append_array([va0, va1, vb1, va0, vb1, vb0])
	st.set_uv(Vector2.ZERO)
	st.set_uv2(Vector2.ZERO)


## Triangolo rivolto in su con le coordinate stradali per vertice.
func _tri_uv(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, uvs: Dictionary) -> void:
	var order := [a, c, b] if (b - a).cross(c - a).dot(Vector3.UP) > 0.0 else [a, b, c]
	for v: Vector3 in order:
		st.set_uv(uvs[v][0])
		st.set_uv2(uvs[v][1])
		st.add_vertex(v)


## Distanza progressiva lungo la polilinea.
func _along(pts: PackedVector2Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(pts.size())
	var acc := 0.0
	for k in pts.size():
		if k > 0:
			acc += pts[k].distance_to(pts[k - 1])
		out[k] = acc
	return out


## Cordolo verticale lungo offset per vertice, da y_top a y_bot.
func _vwall_v(st: SurfaceTool, pts: PackedVector2Array, perps: PackedVector2Array, off: PackedFloat32Array,
		side: float, y_top: PackedFloat32Array, y_bot: PackedFloat32Array, mask: PackedByteArray, col: Color) -> void:
	st.set_color(col)
	var along := _along(pts)
	for k in pts.size() - 1:
		if mask[k] == 0 or mask[k + 1] == 0:
			continue
		var a := pts[k] + perps[k] * off[k]
		var b := pts[k + 1] + perps[k + 1] * off[k + 1]
		var n3 := Vector3(-perps[k].x * side, 0, -perps[k].y * side)  # verso la strada
		st.set_normal(n3)
		var at := Vector3(a.x, y_top[k], a.y)
		var ab := Vector3(a.x, y_bot[k] - 0.05, a.y)
		var bt := Vector3(b.x, y_top[k + 1], b.y)
		var bb := Vector3(b.x, y_bot[k + 1] - 0.05, b.y)
		var uvs := {
			at: [Vector2(0, along[k]), Vector2(0, 1)], ab: [Vector2(0, along[k]), Vector2(0, 1)],
			bt: [Vector2(0, along[k + 1]), Vector2(0, 1)], bb: [Vector2(0, along[k + 1]), Vector2(0, 1)],
		}
		var order := [at, bb, ab] if (ab - at).cross(bb - at).dot(n3) > 0.0 else [at, ab, bb]
		var order2 := [at, bt, bb] if (bb - at).cross(bt - at).dot(n3) > 0.0 else [at, bb, bt]
		for v: Vector3 in order + order2:
			st.set_uv(uvs[v][0])
			st.set_uv2(uvs[v][1])
			st.add_vertex(v)
	st.set_uv(Vector2.ZERO)
	st.set_uv2(Vector2.ZERO)


## Scarpata dal bordo (offset per vertice) verso l'esterno e in basso.
func _bank_v(st: SurfaceTool, pts: PackedVector2Array, perps: PackedVector2Array, off: PackedFloat32Array,
		side: float, y_top: PackedFloat32Array, mask: PackedByteArray) -> void:
	st.set_color(BANK)
	for k in pts.size() - 1:
		if mask[k] == 0 or mask[k + 1] == 0:
			continue
		var a := pts[k] + perps[k] * off[k]
		var b := pts[k + 1] + perps[k + 1] * off[k + 1]
		var a2 := pts[k] + perps[k] * (off[k] + side * 1.8)
		var b2 := pts[k + 1] + perps[k + 1] * (off[k + 1] + side * 1.8)
		var at := Vector3(a.x, y_top[k], a.y)
		var bt := Vector3(b.x, y_top[k + 1], b.y)
		var ab := Vector3(a2.x, y_top[k] - 1.6, a2.y)
		var bb := Vector3(b2.x, y_top[k + 1] - 1.6, b2.y)
		var n3 := Vector3(perps[k].x * side, 1.1, perps[k].y * side).normalized()
		st.set_normal(n3)
		_tri_n(st, at, ab, bb, n3)
		_tri_n(st, at, bb, bt, n3)
		# calpestabile: dal prato si risale sulla strada camminando
		road_faces.append_array([at, ab, bb, at, bb, bt])


func _mostly_rural(town: PackedByteArray) -> bool:
	var t := 0
	for v in town:
		t += v
	return t < town.size() * 0.3


func _near_center(dense: PackedVector2Array) -> bool:
	var sp: Vector3 = map.spawn_point
	for k in range(0, dense.size(), 4):
		if dense[k].distance_to(Vector2(sp.x, sp.z)) < 120.0:
			return true
	return false


# ---------------------------------------------------------------- primitive

## Nastro orizzontale tra due offset laterali (con dislivello opzionale), solo dove mask=1.
func _ribbon(st: SurfaceTool, pts: PackedVector2Array, ys: PackedFloat32Array, perps: PackedVector2Array,
		off_a: float, off_b: float, dy_a: float, dy_b: float, mask: PackedByteArray, col: Color) -> void:
	st.set_color(col)
	st.set_normal(Vector3.UP)
	for k in pts.size() - 1:
		if mask[k] == 0 or mask[k + 1] == 0:
			continue
		var a0 := pts[k] + perps[k] * off_a
		var a1 := pts[k] + perps[k] * off_b
		var b0 := pts[k + 1] + perps[k + 1] * off_a
		var b1 := pts[k + 1] + perps[k + 1] * off_b
		var va0 := Vector3(a0.x, ys[k] + dy_a, a0.y)
		var va1 := Vector3(a1.x, ys[k] + dy_b, a1.y)
		var vb0 := Vector3(b0.x, ys[k + 1] + dy_a, b0.y)
		var vb1 := Vector3(b1.x, ys[k + 1] + dy_b, b1.y)
		_tri_n(st, va0, va1, vb1, Vector3.UP)
		_tri_n(st, va0, vb1, vb0, Vector3.UP)


## Parete verticale lungo un offset laterale, da dy_top a dy_bot rispetto alla quota strada.
func _vwall(st: SurfaceTool, pts: PackedVector2Array, ys: PackedFloat32Array, perps: PackedVector2Array,
		off: float, dy_top: float, dy_bot: float, mask: PackedByteArray, col: Color) -> void:
	st.set_color(col)
	for k in pts.size() - 1:
		if mask[k] == 0 or mask[k + 1] == 0:
			continue
		var a := pts[k] + perps[k] * off
		var b := pts[k + 1] + perps[k + 1] * off
		var nrm := perps[k] * signf(off) if off != 0.0 else perps[k]
		var n3 := Vector3(nrm.x, 0, nrm.y)
		st.set_normal(n3)
		var at := Vector3(a.x, ys[k] + dy_top, a.y)
		var ab := Vector3(a.x, ys[k] + dy_bot, a.y)
		var bt := Vector3(b.x, ys[k + 1] + dy_top, b.y)
		var bb := Vector3(b.x, ys[k + 1] + dy_bot, b.y)
		_tri_n(st, at, ab, bb, n3)
		_tri_n(st, at, bb, bt, n3)


func _zebra(pts: PackedVector2Array, ys: PackedFloat32Array, perps: PackedVector2Array, k: int, dir_sign: int, hw: float) -> void:
	var k2 := clampi(k + dir_sign, 0, pts.size() - 1)
	var along := (pts[k2] - pts[k])
	if along.length_squared() < 0.0001:
		return
	along = along.normalized()
	var perp := perps[k]
	var start := pts[k] + along * 0.5
	# pendenza della strada tra i due campioni: le strisce restano appoggiate all'asfalto
	var seg_len := maxf(pts[k].distance_to(pts[k2]), 0.01)
	var slope: float = (ys[k2] - ys[k]) / seg_len
	var y0: float = ys[k] + 0.014 + slope * 0.5
	var y1: float = y0 + slope * 2.5
	details.set_color(PAINT)
	details.set_normal(Vector3.UP)
	var stripes := int((hw * 2.0 - 0.6) / 1.0)
	for i in stripes:
		var o := -hw + 0.5 + i * 1.0
		var p0 := start + perp * o
		var p1 := start + perp * (o + 0.5)
		var p2 := p1 + along * 2.5
		var p3 := p0 + along * 2.5
		_tri_n(details, Vector3(p0.x, y0, p0.y), Vector3(p1.x, y0, p1.y), Vector3(p2.x, y1, p2.y), Vector3.UP)
		_tri_n(details, Vector3(p0.x, y0, p0.y), Vector3(p2.x, y1, p2.y), Vector3(p3.x, y1, p3.y), Vector3.UP)


func _guardrail(pts: PackedVector2Array, ys: PackedFloat32Array, perps: PackedVector2Array, off: float, mask: PackedByteArray) -> void:
	rails.set_color(RAIL)
	for k in pts.size() - 1:
		if mask[k] == 0 or mask[k + 1] == 0:
			continue
		var a := pts[k] + perps[k] * off
		var b := pts[k + 1] + perps[k + 1] * off
		var nrm := perps[k] * signf(off)
		var n3 := Vector3(nrm.x, 0, nrm.y)
		rails.set_normal(n3)
		var a0 := Vector3(a.x, ys[k] + 0.45, a.y)
		var a1 := Vector3(a.x, ys[k] + 0.78, a.y)
		var b0 := Vector3(b.x, ys[k + 1] + 0.45, b.y)
		var b1 := Vector3(b.x, ys[k + 1] + 0.78, b.y)
		_tri_n(rails, a0, b0, b1, n3)
		_tri_n(rails, a0, b1, a1, n3)
		# paletto ogni due campioni (~8 m)
		if k % 2 == 0:
			var t := Vector2(-perps[k].y, perps[k].x) * 0.06
			var pl := Vector3(a.x - t.x, ys[k] - 0.3, a.y - t.y)
			var pr := Vector3(a.x + t.x, ys[k] - 0.3, a.y + t.y)
			var plt := Vector3(pl.x, ys[k] + 0.8, pl.z)
			var prt := Vector3(pr.x, ys[k] + 0.8, pr.z)
			_tri_n(rails, pl, pr, prt, n3)
			_tri_n(rails, pl, prt, plt, n3)
		# collisione: pannello pieno da terra a 0.85 m
		var ca := Vector3(a.x, ys[k] - 0.2, a.y)
		var cb := Vector3(b.x, ys[k + 1] - 0.2, b.y)
		var cat := Vector3(a.x, ys[k] + 0.85, a.y)
		var cbt := Vector3(b.x, ys[k + 1] + 0.85, b.y)
		rail_faces.append_array([ca, cb, cbt, ca, cbt, cat])


func _build_lamps() -> void:
	if lamp_transforms.is_empty():
		return
	# lampione: palo alto con braccio verso la strada e corpo illuminante
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var pole := CylinderMesh.new()
	pole.top_radius = 0.06
	pole.bottom_radius = 0.1
	pole.height = 7.0
	pole.radial_segments = 6
	pole.rings = 1
	st.append_from(pole, 0, Transform3D(Basis(), Vector3(0, 3.5, 0)))
	var arm := BoxMesh.new()
	arm.size = Vector3(0.08, 0.08, 1.5)
	st.append_from(arm, 0, Transform3D(Basis(Vector3.RIGHT, -0.15), Vector3(0, 7.0, 0.7)))
	var head := BoxMesh.new()
	head.size = Vector3(0.32, 0.14, 0.7)
	st.append_from(head, 0, Transform3D(Basis(), Vector3(0, 6.85, 1.45)))
	var mesh := st.commit()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = LAMP
	mat.metallic = 0.5
	mat.roughness = 0.5
	mesh.surface_set_material(0, mat)

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = lamp_transforms.size()
	var body := StaticBody3D.new()
	body.name = "LampioniCollisioni"
	var shape := CylinderShape3D.new()
	shape.radius = 0.15
	shape.height = 7.0
	for i in lamp_transforms.size():
		mm.set_instance_transform(i, lamp_transforms[i])
		var cs := CollisionShape3D.new()
		cs.shape = shape
		cs.position = lamp_transforms[i].origin + Vector3(0, 3.5, 0)
		body.add_child(cs)
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "Lampioni"
	mmi.multimesh = mm
	map.add_child(mmi)
	map.add_child(body)


func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3) -> void:
	st.add_vertex(a)
	st.add_vertex(b)
	st.add_vertex(c)


## Triangolo con la faccia anteriore rivolta verso n (Godot: fronte = senso orario visto da davanti).
func _tri_n(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, n: Vector3) -> void:
	if (b - a).cross(c - a).dot(n) > 0.0:
		_tri(st, a, c, b)
	else:
		_tri(st, a, b, c)

## Scarpata inclinata dal bordo verso l'esterno e in basso: raccorda la strada al terreno
## (dove il terreno e' piu' basso si vede come un argine erboso, altrimenti resta sotto terra).
func _bank(st: SurfaceTool, pts: PackedVector2Array, ys: PackedFloat32Array, perps: PackedVector2Array,
		off: float, dy_top: float, mask: PackedByteArray) -> void:
	var s := signf(off)
	var off2 := off + s * 1.8
	st.set_color(BANK)
	for k in pts.size() - 1:
		if mask[k] == 0 or mask[k + 1] == 0:
			continue
		var a := pts[k] + perps[k] * off
		var b := pts[k + 1] + perps[k + 1] * off
		var a2 := pts[k] + perps[k] * off2
		var b2 := pts[k + 1] + perps[k + 1] * off2
		var at := Vector3(a.x, ys[k] + dy_top, a.y)
		var bt := Vector3(b.x, ys[k + 1] + dy_top, b.y)
		var ab := Vector3(a2.x, ys[k] + dy_top - 1.6, a2.y)
		var bb := Vector3(b2.x, ys[k + 1] + dy_top - 1.6, b2.y)
		var n3 := Vector3(perps[k].x * s, 1.1, perps[k].y * s).normalized()
		st.set_normal(n3)
		_tri_n(st, at, ab, bb, n3)
		_tri_n(st, at, bb, bt, n3)


## Cartello stradale rivolto a chi viaggia in direzione tdir (niente doppioni entro 6 m).
func _traffic_sign(kind: String, p: Vector2, road_y: float, tdir: Vector2, raised: bool, text := "") -> void:
	for q in _tsigns:
		if q.distance_to(p) < 6.0:
			return
	for o: Vector2 in [Vector2.ZERO, Vector2(0.7, 0), Vector2(-0.7, 0), Vector2(0, 0.7), Vector2(0, -0.7)]:
		if map.building_at(p + o):
			return  # il cartello (largo ~0.8 m) non deve entrare nei muri
	_tsigns.append(p)
	var y := maxf(road_y + (CURB_H if raised else 0.0), map.height_at(p.x, p.y))
	var basis := Basis.looking_at(Vector3(tdir.x, 0, tdir.y), Vector3.UP)  # +Z verso chi arriva
	furn.traffic_sign(kind, Transform3D(basis, Vector3(p.x, y, p.y)), text)


const WALL_ROWS := [0.0, 0.4, 1.2, 2.5, 4.0, 6.0, 8.5, 11.5, 15.0, 19.0]
const WALL_STONE := Color(0.55, 0.51, 0.44)
const WALL_CONCRETE := Color(0.60, 0.59, 0.56)
const WALL_GRASS := Color(0.45, 0.57, 0.30)


## Muro di sostegno sul lato s della strada dove questa taglia la collina, con dietro una scarpata
## di terreno a dettaglio fine (righe a 0.4-4 m) che parte dalla cima del muro e si raccorda al
## terreno vero. Il terreno a griglia da 4 m resta spianato e sta sotto: niente buchi nei marciapiedi.
## Ritorna la maschera dei campioni con muro.
func _retaining_wall(roads: Array, ri: int, dense: PackedVector2Array, ys: PackedFloat32Array,
		perps: PackedVector2Array, half: PackedFloat32Array, free: PackedFloat32Array,
		walk: PackedByteArray, cut: PackedByteArray, drive_in: PackedByteArray, s: float) -> PackedByteArray:
	var n := dense.size()
	var mask := PackedByteArray()
	mask.resize(n)
	var e := PackedFloat32Array()
	e.resize(n)
	for k in n:
		e[k] = half[k] + (SIDEWALK_W + 0.05 if walk[k] == 1 else 1.2)
		mask[k] = 0
		if cut[k] == 1 or drive_in[k] == 1 or map.near_junction(dense[k]):
			continue
		var out := perps[k] * s
		var p3 := dense[k] + out * (e[k] + 3.0)
		if map.raw_height_at(p3.x, p3.y) - ys[k] < 1.3:
			continue  # non c'e' un taglio nella collina
		if _free_width(dense[k], out, e[k] + 12.0) < e[k] + 12.0:
			continue  # case a monte vicine: la facciata fa gia' da muro
		if _near_other(roads, ri, dense[k] + out * (e[k] + 2.0), 1.5) >= 0:
			continue
		if not _front_clear(dense[k], out, e[k], ys[k]):
			continue  # davanti al muro il terreno sale verso un'altra strada: niente cuneo d'erba
		mask[k] = 1
	for k in range(1, n - 1):
		if mask[k] == 0 and mask[k - 1] == 1 and mask[k + 1] == 1 and cut[k] == 0 \
				and _front_clear(dense[k], perps[k] * s, e[k], ys[k]):
			mask[k] = 1
	var k0 := 0
	while k0 < n:
		if mask[k0] == 0:
			k0 += 1
			continue
		var k1 := k0
		while k1 < n and mask[k1] == 1:
			k1 += 1
		if k1 - k0 < 4:
			for q in range(k0, k1):
				mask[q] = 0
		k0 = k1
	if mask.count(1) == 0:
		return mask
	_any_wall = true

	# per campione: fattore di altezza (0 agli estremi del tratto), cima del muro, righe della scarpata
	var nr := WALL_ROWS.size()
	var f := PackedFloat32Array()
	f.resize(n)
	var top := PackedFloat32Array()
	top.resize(n)
	var jmax := PackedInt32Array()
	jmax.resize(n)
	var rows: Array = []  # per campione: Array di Vector3 (righe 0..jmax)
	rows.resize(n)
	for k in n:
		if mask[k] == 0:
			continue
		var q := 1
		while q < 4:
			if k - q < 0 or mask[k - q] == 0 or k + q >= n or mask[k + q] == 0:
				break
			q += 1
		f[k] = clampf(float(q - 1) / 3.0, 0.0, 1.0)
		var out := perps[k] * s
		var pe := dense[k] + out * e[k]
		var base: float = map.mesh_height_at(pe.x, pe.y) + 0.02
		var full := clampf(map.raw_height_at(pe.x, pe.y) + 0.15, ys[k] + 0.6, ys[k] + 4.5)
		top[k] = lerpf(base, maxf(full, base), f[k])
		# fin dove arriva la scarpata: non oltre case, altre strade o 19 m
		var j := 1
		while j < nr:
			var pt := dense[k] + out * (e[k] + float(WALL_ROWS[j]))
			if map.building_at(pt) or map.building_at(pt + out) or _near_other(roads, ri, pt, 1.0) >= 0:
				break
			j += 1
		jmax[k] = maxi(j - 1, 1)
	# niente salti bruschi di lunghezza tra campioni vicini
	for _pass in 2:
		for k in n:
			if mask[k] == 0:
				continue
			if k > 0 and mask[k - 1] == 1:
				jmax[k] = mini(jmax[k], jmax[k - 1] + 1)
			if k < n - 1 and mask[k + 1] == 1:
				jmax[k] = mini(jmax[k], jmax[k + 1] + 1)
	for k in n:
		if mask[k] == 0:
			continue
		var out := perps[k] * s
		var tend: float = WALL_ROWS[jmax[k]]
		var pend := dense[k] + out * (e[k] + tend)
		var yend: float = map.mesh_height_at(pend.x, pend.y) + 0.04
		var rk: Array = []
		for j in jmax[k] + 1:
			var t: float = WALL_ROWS[j]
			var p := dense[k] + out * (e[k] + t)
			var coarse: float = map.mesh_height_at(p.x, p.y) + 0.04
			var y := maxf(lerpf(top[k], yend, t / tend), coarse)
			if j == jmax[k]:
				y = coarse
			rk.append(Vector3(p.x, y, p.y))
			if y > coarse + 0.3:
				map.mark_overlay(p)
		rows[k] = rk
		if f[k] >= 1.0:
			var pw := dense[k] + out * e[k]
			map.wall_spots.append([Vector3(pw.x, top[k], pw.y), Vector3(-out.x, 0, -out.y), top[k] - ys[k]])

	# geometria
	var stone := _wall_is_stone(ri, dense)
	var wcol := WALL_STONE if stone else WALL_CONCRETE
	terrain_st.set_color(Color(WALL_GRASS.r, WALL_GRASS.g, WALL_GRASS.b, 1.0))
	terrain_st.set_uv(Vector2(1.0, 0.0))
	for k in n - 1:
		if mask[k] == 0 or mask[k + 1] == 0:
			continue
		var out := perps[k] * s
		var a := dense[k] + out * e[k]
		var b := dense[k + 1] + perps[k + 1] * s * e[k + 1]
		var toward := Vector3(-out.x, 0, -out.y)
		# paramento del muro (verso la strada), con leggere variazioni di tono per tratto
		var shade := 0.9 + 0.2 * fmod(absf(sin(float(k) * 12.9898 + float(ri) * 78.233)) * 43758.5, 1.0)
		if stone:
			shade *= 0.62  # sotto i blocchi resta visibile la malta, piu' scura
		walls_st.set_color(Color(wcol.r * shade, wcol.g * shade, wcol.b * shade))
		walls_st.set_normal(toward)
		var a0 := Vector3(a.x, ys[k] - 0.35, a.y)
		var b0 := Vector3(b.x, ys[k + 1] - 0.35, b.y)
		var a1 := Vector3(a.x, top[k], a.y)
		var b1 := Vector3(b.x, top[k + 1], b.y)
		_tri_n(walls_st, a0, b0, b1, toward)
		_tri_n(walls_st, a0, b1, a1, toward)
		road_faces.append_array([a0, b0, b1, a0, b1, a1])
		if stone:
			# corsi di pietra: file alte ~0.4 m di blocchi sfalsati, ognuno con il suo tono
			var off3s := Vector3(-out.x, 0, -out.y) * 0.012
			var ylo := minf(ys[k], ys[k + 1]) - 0.1
			var yhi := minf(top[k], top[k + 1]) - 0.05
			var row := 0
			var yb := ylo
			while yb < yhi - 0.15:
				var yt := minf(yb + 0.4, yhi)
				var nb := 3
				var shift := 0.5 if row % 2 == 1 else 0.0
				for bi in nb + 1:
					var u0 := clampf((float(bi) - shift) / nb, 0.0, 1.0)
					var u1 := clampf((float(bi) + 1.0 - shift) / nb, 0.0, 1.0)
					if u1 - u0 < 0.02:
						continue
					var hsh := fmod(absf(sin(float(k * 31 + row * 7 + bi) * 12.9898 + float(ri) * 4.1)) * 43758.5, 1.0)
					var tone := 0.82 + 0.3 * hsh
					walls_st.set_color(Color(wcol.r * tone, wcol.g * tone * 0.98, wcol.b * tone * 0.95))
					var p0 := a.lerp(b, u0 + 0.01)
					var p1 := a.lerp(b, u1 - 0.01)
					var v0 := Vector3(p0.x, yb + 0.03, p0.y) + off3s
					var v1 := Vector3(p1.x, yb + 0.03, p1.y) + off3s
					var v2 := Vector3(p1.x, yt - 0.03, p1.y) + off3s
					var v3 := Vector3(p0.x, yt - 0.03, p0.y) + off3s
					_tri_n(walls_st, v0, v1, v2, toward)
					_tri_n(walls_st, v0, v2, v3, toward)
				yb = yt
				row += 1
		if not stone:
			# giunti verticali dei pannelli in cemento
			var jc := Color(wcol.r * 0.8, wcol.g * 0.8, wcol.b * 0.8)
			walls_st.set_color(jc)
			var m := (a + b) * 0.5
			var dd := (b - a).normalized() * 0.04
			var off3 := Vector3(-out.x, 0, -out.y) * 0.01
			var ym := (top[k] + top[k + 1]) * 0.5
			var ybm := (ys[k] + ys[k + 1]) * 0.5
			_tri_n(walls_st, Vector3(m.x - dd.x, ybm, m.y - dd.y) + off3, Vector3(m.x + dd.x, ybm, m.y + dd.y) + off3,
					Vector3(m.x + dd.x, ym, m.y + dd.y) + off3, toward)
			_tri_n(walls_st, Vector3(m.x - dd.x, ybm, m.y - dd.y) + off3, Vector3(m.x + dd.x, ym, m.y + dd.y) + off3,
					Vector3(m.x - dd.x, ym, m.y - dd.y) + off3, toward)
		# copertina in cima (lastra chiara sporgente)
		if f[k] > 0.0 or f[k + 1] > 0.0:
			var cap := Color(0.74, 0.72, 0.68)
			walls_st.set_color(cap)
			var ca := a - out * 0.06
			var cb := b - perps[k + 1] * s * 0.06
			var cA := a + out * 0.4
			var cB := b + perps[k + 1] * s * 0.4
			walls_st.set_normal(Vector3.UP)
			_tri_n(walls_st, Vector3(ca.x, top[k] + 0.08, ca.y), Vector3(cb.x, top[k + 1] + 0.08, cb.y),
					Vector3(cB.x, top[k + 1] + 0.08, cB.y), Vector3.UP)
			_tri_n(walls_st, Vector3(ca.x, top[k] + 0.08, ca.y), Vector3(cB.x, top[k + 1] + 0.08, cB.y),
					Vector3(cA.x, top[k] + 0.08, cA.y), Vector3.UP)
			walls_st.set_normal(toward)
			_tri_n(walls_st, Vector3(ca.x, top[k], ca.y), Vector3(cb.x, top[k + 1], cb.y),
					Vector3(cb.x, top[k + 1] + 0.08, cb.y), toward)
			_tri_n(walls_st, Vector3(ca.x, top[k], ca.y), Vector3(cb.x, top[k + 1] + 0.08, cb.y),
					Vector3(ca.x, top[k] + 0.08, ca.y), toward)
		# scarpata di dettaglio dietro il muro (righe comuni ai due campioni, senza pieghe nelle curve)
		var ra: Array = rows[k]
		var rb: Array = rows[k + 1]
		var jp := mini(ra.size(), rb.size()) - 1
		var tang := (dense[k + 1] - dense[k]).normalized()
		while jp > 1:
			var va: Vector3 = ra[jp]
			var vb: Vector3 = rb[jp]
			if Vector2(vb.x - va.x, vb.z - va.z).dot(tang) > 0.3:
				break
			jp -= 1
		for j in jp:
			var p00: Vector3 = ra[j]
			var p10: Vector3 = rb[j]
			var p01: Vector3 = ra[j + 1]
			var p11: Vector3 = rb[j + 1]
			_tri_n(terrain_st, p00, p10, p11, Vector3.UP)
			_tri_n(terrain_st, p00, p11, p01, Vector3.UP)
			road_faces.append_array([p00, p10, p11, p00, p11, p01])
	return mask


## Vero se tra il bordo strada e il muro il terreno a 4 m resta sotto la strada (altrimenti
## spunterebbe un cuneo d'erba davanti al muro, tipico vicino a incroci e tornanti).
func _front_clear(c: Vector2, out: Vector2, e: float, road_y: float) -> bool:
	for d: float in [0.3, 0.8, 1.2, 2.0]:
		if d >= e:
			break
		var p := c + out * (e - d)
		if map.mesh_height_at(p.x, p.y) > road_y + 0.12:
			return false
	return true


## Muri in pietra nel paese vecchio (entro ~300 m dal centro) e su parte delle altre vie; altrove cemento.
func _wall_is_stone(ri: int, dense: PackedVector2Array) -> bool:
	var sp: Vector3 = map.spawn_point
	var c := dense[dense.size() / 2]
	if c.distance_to(Vector2(sp.x, sp.z)) < 300.0:
		return true
	return ri % 3 != 0


## Raccordi d'asfalto a curva (Bezier quadratica tangente ai due bordi) tra il bordo di questa via
## e il bordo della strada in cui si immette, sui due lati. Solo se l'altra strada passa oltre
## (incrocio a T o a croce), non se le due vie si continuano l'una nell'altra.
func _junction_fillets(roads: Array, ri: int, dense: PackedVector2Array, ys: PackedFloat32Array,
		perps: PackedVector2Array, hl: PackedFloat32Array, hr: PackedFloat32Array, cut: PackedByteArray,
		end_k: int, col: Color) -> void:
	var n := dense.size()
	var e := dense[end_k]
	# campione dell'altra strada piu' vicino alla fine di questa
	var c := Vector2i(floori(e.x / CELL), floori(e.y / CELL))
	var best := INF
	var oth := -1
	var oj := -1
	for dx in range(-1, 2):
		for dy in range(-1, 2):
			var key := c + Vector2i(dx, dy)
			if not _index.has(key):
				continue
			for it in _index[key]:
				if it[0] == ri:
					continue
				var q: Vector2 = roads[it[0]]["dense"][it[1]]
				var d := q.distance_squared_to(e)
				if d < best:
					best = d
					oth = it[0]
					oj = it[1]
	if oth < 0:
		return
	var o: Dictionary = roads[oth]
	if not o["type"] in DRIVABLE:
		return
	var od: PackedVector2Array = o["dense"]
	var ow: float = o["w"] * 0.5
	if sqrt(best) > ow + 1.0 or od.size() < 3:
		fillet_why["lontano"] = fillet_why.get("lontano", 0) + 1
		return
	if int(roads[ri].get("rank", 0)) > int(o.get("rank", 0)):
		fillet_why["rango"] = fillet_why.get("rango", 0) + 1
		return  # i raccordi li fa la via secondaria  # non finisce sull'altra strada, oppure l'altra finisce li' (continuazione)
	# primo campione di questa via fuori dall'incrocio
	var step := 1 if end_k == 0 else -1
	var kc := end_k
	var guard := 0
	while guard < 10 and kc + step >= 0 and kc + step < n and cut[kc] == 1:
		kc += step
		guard += 1
	var din := (dense[end_k] - dense[kc])
	if din.length() < 0.5:
		din = dense[end_k] - dense[clampi(end_k - step * 2, 0, n - 1)]
	din = din.normalized()  # direzione verso l'incrocio
	var tm := (od[mini(oj + 1, od.size() - 1)] - od[maxi(oj - 1, 0)]).normalized()
	var nm := Vector2(-tm.y, tm.x)
	var sgn := signf((dense[kc] - od[oj]).dot(nm))
	if sgn == 0.0:
		return
	var edge_pt := od[oj] + nm * sgn * ow  # punto sul bordo della principale, dal lato di questa via
	if absf(din.dot(nm)) < 0.35:
		fillet_why["radente"] = fillet_why.get("radente", 0) + 1
		return  # immissione troppo radente o continuazione: niente raccordo
	var y_main: float = float(o["hs"][oj]) + 0.08 + 0.004 * int(o.get("rank", 0))
	var y_side: float = ys[kc]
	var y := minf(y_main, y_side) - 0.004  # appena sotto le carreggiate: niente sfarfallio
	# centro della via sul bordo della principale
	var c0 := _line_hit(dense[kc], din, edge_pt, tm)
	for side: float in [-1.0, 1.0]:
		var h: float = hr[kc] if side > 0 else hl[kc]
		var s0 := dense[kc] + perps[kc] * side * h
		var corner := _line_hit(s0, din, edge_pt, tm)
		var away := (corner - c0).normalized()
		if away.length() < 0.5:
			continue
		var cosang := absf(din.dot(tm))
		var rad := clampf(3.5 + 4.0 * cosang, 3.0, 7.0)  # angolo acuto: raccordo piu' ampio
		var p := corner - din * rad
		var q := corner + away * rad
		if map.building_at(corner + away * 0.8 - din * 0.8):
			continue  # c'e' una casa sull'angolo
		fillet_count += 1
		surface.set_color(col)
		surface.set_normal(Vector3.UP)
		var ci := Vector3(corner.x, y, corner.y)
		var prev := Vector3(p.x, y, p.y)
		for i in range(1, 9):
			var t := float(i) / 8.0
			var b := p * (1.0 - t) * (1.0 - t) + corner * 2.0 * t * (1.0 - t) + q * t * t
			var cur := Vector3(b.x, y, b.y)
			_tri_n(surface, ci, prev, cur, Vector3.UP)
			road_faces.append_array([ci, prev, cur])
			prev = cur


## Intersezione della retta (p, d) con la retta (q, t).
func _line_hit(p: Vector2, d: Vector2, q: Vector2, t: Vector2) -> Vector2:
	var den := d.x * t.y - d.y * t.x
	if absf(den) < 0.0001:
		return q
	var s := ((q.x - p.x) * t.y - (q.y - p.y) * t.x) / den
	return p + d * s


## Linea d'arresto bianca sulla corsia di destra (da poco oltre la mezzeria al bordo).
func _stop_line(c: Vector2, y: float, right: Vector2, half: float) -> void:
	var along := Vector2(right.y, -right.x) * 0.25
	var a := c + right * 0.15
	var b := c + right * maxf(half - 0.3, 0.5)
	var yy := y + 0.014
	details.set_color(PAINT)
	details.set_normal(Vector3.UP)
	var v0 := Vector3(a.x - along.x, yy, a.y - along.y)
	var v1 := Vector3(b.x - along.x, yy, b.y - along.y)
	var v2 := Vector3(b.x + along.x, yy, b.y + along.y)
	var v3 := Vector3(a.x + along.x, yy, a.y + along.y)
	_tri_n(details, v0, v1, v2, Vector3.UP)
	_tri_n(details, v0, v2, v3, Vector3.UP)


## Targa con il nome della via: palo grigio e cartello bianco con scritta nera su entrambi i lati.
func _add_sign(name: String, p: Vector2, y: float, perp: Vector2, off: float) -> void:
	var pos := p + perp * off
	for s in _signs:
		if s[0] == name and pos.distance_to(s[1]) < 30.0:
			return
	_signs.append([name, pos])
	var root := Node3D.new()
	root.name = "Targa_%d" % _signs.size()
	root.position = Vector3(pos.x, y, pos.y)
	# il cartello e' parallelo alla via: la normale e' la perpendicolare alla strada
	root.basis = Basis.looking_at(Vector3(perp.x, 0, perp.y), Vector3.UP)
	var pole := MeshInstance3D.new()
	var pm := CylinderMesh.new()
	pm.top_radius = 0.04
	pm.bottom_radius = 0.04
	pm.height = 2.25
	pm.radial_segments = 6
	pm.rings = 1
	var mat := StandardMaterial3D.new()
	mat.albedo_color = LAMP
	pm.material = mat
	pole.mesh = pm
	pole.position = Vector3(0, 1.125, 0)
	root.add_child(pole)
	var width := name.length() * 0.115 + 0.35
	var border := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(width + 0.06, 0.42, 0.03)
	var bmat := StandardMaterial3D.new()
	bmat.albedo_color = Color(0.15, 0.15, 0.15)
	bm.material = bmat
	border.mesh = bm
	border.position = Vector3(0, 2.45, 0)
	root.add_child(border)
	var plate := MeshInstance3D.new()
	var plm := BoxMesh.new()
	plm.size = Vector3(width, 0.36, 0.05)
	var pmat := StandardMaterial3D.new()
	pmat.albedo_color = Color(0.95, 0.95, 0.93)
	plm.material = pmat
	plate.mesh = plm
	plate.position = Vector3(0, 2.45, 0)
	root.add_child(plate)
	for side: float in [1.0, -1.0]:
		var lbl := Label3D.new()
		lbl.text = name
		lbl.font_size = 56
		lbl.pixel_size = 0.0035
		lbl.modulate = Color(0.08, 0.08, 0.08)
		lbl.outline_size = 0
		lbl.double_sided = false
		lbl.shaded = true
		lbl.position = Vector3(0, 2.45, 0.03 * side)
		lbl.rotation.y = 0.0 if side > 0 else PI
		root.add_child(lbl)
	map.add_child(root)

func _ribbon_faces(pts: PackedVector2Array, ys: PackedFloat32Array, perps: PackedVector2Array,
		off_a: float, off_b: float, dy: float, mask: PackedByteArray) -> void:
	for k in pts.size() - 1:
		if mask[k] == 0 or mask[k + 1] == 0:
			continue
		var a0 := pts[k] + perps[k] * off_a
		var a1 := pts[k] + perps[k] * off_b
		var b0 := pts[k + 1] + perps[k + 1] * off_a
		var b1 := pts[k + 1] + perps[k + 1] * off_b
		var va0 := Vector3(a0.x, ys[k] + dy, a0.y)
		var va1 := Vector3(a1.x, ys[k] + dy, a1.y)
		var vb0 := Vector3(b0.x, ys[k + 1] + dy, b0.y)
		var vb1 := Vector3(b1.x, ys[k + 1] + dy, b1.y)
		road_faces.append_array([va0, va1, vb1, va0, vb1, vb0])

## Nastro con quota indipendente sui due bordi (off_a usa ya, off_b usa yb).
func _ribbon2(st: SurfaceTool, pts: PackedVector2Array, ya: PackedFloat32Array, yb: PackedFloat32Array,
		perps: PackedVector2Array, off_a: float, off_b: float, mask: PackedByteArray, col: Color) -> void:
	st.set_color(col)
	st.set_normal(Vector3.UP)
	for k in pts.size() - 1:
		if mask[k] == 0 or mask[k + 1] == 0:
			continue
		var a0 := pts[k] + perps[k] * off_a
		var a1 := pts[k] + perps[k] * off_b
		var b0 := pts[k + 1] + perps[k + 1] * off_a
		var b1 := pts[k + 1] + perps[k + 1] * off_b
		var va0 := Vector3(a0.x, ya[k], a0.y)
		var va1 := Vector3(a1.x, yb[k], a1.y)
		var vb0 := Vector3(b0.x, ya[k + 1], b0.y)
		var vb1 := Vector3(b1.x, yb[k + 1], b1.y)
		_tri_n(st, va0, va1, vb1, Vector3.UP)
		_tri_n(st, va0, vb1, vb0, Vector3.UP)


func _ribbon2_faces(pts: PackedVector2Array, ya: PackedFloat32Array, yb: PackedFloat32Array,
		perps: PackedVector2Array, off_a: float, off_b: float, mask: PackedByteArray) -> void:
	for k in pts.size() - 1:
		if mask[k] == 0 or mask[k + 1] == 0:
			continue
		var a0 := pts[k] + perps[k] * off_a
		var a1 := pts[k] + perps[k] * off_b
		var b0 := pts[k + 1] + perps[k + 1] * off_a
		var b1 := pts[k + 1] + perps[k + 1] * off_b
		road_faces.append_array([Vector3(a0.x, ya[k], a0.y), Vector3(a1.x, yb[k], a1.y), Vector3(b1.x, yb[k + 1], b1.y),
				Vector3(a0.x, ya[k], a0.y), Vector3(b1.x, yb[k + 1], b1.y), Vector3(b0.x, ya[k + 1], b0.y)])

const FENCE_STONE := Color(0.62, 0.59, 0.54)
const FENCE_IRON := Color(0.16, 0.17, 0.18)
const HEDGE := Color(0.20, 0.36, 0.17)

## Muretto con cancellata (o siepe) lungo un offset per vertice; i buchi nella maschera sono i cancelli.
func _garden_fence(pts: PackedVector2Array, ys: PackedFloat32Array, perps: PackedVector2Array,
		offs: PackedFloat32Array, mask: PackedByteArray, hedge: bool, side: float) -> void:
	for k in pts.size() - 1:
		if mask[k] == 0 or mask[k + 1] == 0:
			continue
		var a := pts[k] + perps[k] * offs[k]
		var b := pts[k + 1] + perps[k + 1] * offs[k + 1]
		var ya: float = maxf(ys[k], map.height_at(a.x, a.y))
		var yb: float = maxf(ys[k + 1], map.height_at(b.x, b.y))
		var n3 := Vector3(-perps[k].x * side, 0, -perps[k].y * side)
		var d := b - a
		if d.length() < 0.2:
			continue
		var t3 := Vector3(d.x, 0, d.y).normalized()
		if hedge:
			_slab(rails, a, b, ya - 0.2, yb - 0.2, 1.3, 0.45, HEDGE, n3)
		else:
			_slab(rails, a, b, ya - 0.2, yb - 0.2, 0.7, 0.28, FENCE_STONE, n3)
			# sbarre verticali e corrimano della cancellata
			var bars := int(d.length() / 0.18)
			rails.set_color(FENCE_IRON)
			for i in bars:
				var p := a.lerp(b, (i + 0.5) / bars)
				var y0 := lerpf(ya, yb, (i + 0.5) / bars) + 0.5
				var c := Vector3(p.x, y0 + 0.5, p.y)
				_bar(c, t3 * 0.015, n3 * 0.015, 0.5)
			var ym := (ya + yb) * 0.5
			_slab(rails, a, b, ya + 1.45, yb + 1.45, 0.05, 0.05, FENCE_IRON, n3)
		# collisione
		var ca := Vector3(a.x, ya - 0.2, a.y)
		var cb := Vector3(b.x, yb - 0.2, b.y)
		var h := 1.5 if not hedge else 1.1
		rail_faces.append_array([ca, cb, cb + Vector3.UP * h, ca, cb + Vector3.UP * h, ca + Vector3.UP * h])


## Blocco allungato da a a b (alto h sopra la base, spesso th), con le facce principali e il colmo.
func _slab(st: SurfaceTool, a: Vector2, b: Vector2, ya: float, yb: float, h: float, th: float, col: Color, n3: Vector3) -> void:
	var o := Vector2(n3.x, n3.z) * th * 0.5
	st.set_color(col)
	for s in [1.0, -1.0]:
		var oo: Vector2 = o * s
		var nn: Vector3 = n3 * s
		st.set_normal(nn)
		var v0 := Vector3(a.x + oo.x, ya, a.y + oo.y)
		var v1 := Vector3(b.x + oo.x, yb, b.y + oo.y)
		_tri_n(st, v0, v1, v1 + Vector3.UP * h, nn)
		_tri_n(st, v0, v1 + Vector3.UP * h, v0 + Vector3.UP * h, nn)
	st.set_normal(Vector3.UP)
	var t0 := Vector3(a.x + o.x, ya + h, a.y + o.y)
	var t1 := Vector3(b.x + o.x, yb + h, b.y + o.y)
	var t2 := Vector3(b.x - o.x, yb + h, b.y - o.y)
	var t3 := Vector3(a.x - o.x, ya + h, a.y - o.y)
	_tri_n(st, t0, t1, t2, Vector3.UP)
	_tri_n(st, t0, t2, t3, Vector3.UP)


func _bar(c: Vector3, ax: Vector3, az: Vector3, hy: float) -> void:
	var up := Vector3.UP * hy
	for f in [[ax, az], [-ax, az], [az, ax], [-az, ax]]:
		var nrm: Vector3 = f[0]
		var u: Vector3 = f[1]
		var cc := c + nrm
		var nn := nrm.normalized()
		rails.set_normal(nn)
		_tri_n(rails, cc - u - up, cc + u - up, cc + u + up, nn)
		_tri_n(rails, cc - u - up, cc + u + up, cc - u + up, nn)

## Le strisce stanno tutte sulla propria carreggiata (non sconfinano nell'incrocio ne' in curva)?
func _zebra_fits(roads: Array, ri: int, pts: PackedVector2Array, perps: PackedVector2Array, k: int, dir_sign: int, hw: float) -> bool:
	var k2 := clampi(k + dir_sign, 0, pts.size() - 1)
	var along := pts[k2] - pts[k]
	if along.length_squared() < 0.0001:
		return false
	along = along.normalized()
	# la strada deve essere quasi dritta per tutta la lunghezza delle strisce
	var k3 := clampi(k + dir_sign * 2, 0, pts.size() - 1)
	var along2 := (pts[k3] - pts[k2]).normalized() if pts[k3] != pts[k2] else along
	if along.dot(along2) < 0.97:
		return false
	for o in [-hw + 0.3, hw - 0.3]:
		for t in [0.5, 3.0]:
			var p: Vector2 = pts[k] + along * t + perps[k] * o
			if _near_other(roads, ri, p, 0.0) >= 0:
				return false
	return true

## Maschera dei marciapiedi senza "pezzetti": chiude i buchi brevi (non agli incroci) e toglie i
## tratti piu' corti di 4 campioni (~16 m).
func _clean_mask(m: PackedByteArray, cut: PackedByteArray) -> PackedByteArray:
	var n := m.size()
	var out := m.duplicate()
	var k := 0
	while k < n:
		if out[k] == 0:
			var j := k
			while j < n and out[j] == 0:
				j += 1
			var gap_has_cut := false
			for q in range(k, j):
				gap_has_cut = gap_has_cut or cut[q] == 1
			# buchi brevi (fino a ~16 m) senza incroci: il marciapiede continua
			if k > 0 and j < n and j - k <= 4 and not gap_has_cut:
				for q in range(k, j):
					out[q] = 1
			k = j
		else:
			k += 1
	k = 0
	while k < n:
		if out[k] == 1:
			var j := k
			while j < n and out[j] == 1:
				j += 1
			if j - k < 7:  # niente spezzoni sotto i ~28 m: sembrano strisce isolate
				for q in range(k, j):
					out[q] = 0
			k = j
		else:
			k += 1
	return out