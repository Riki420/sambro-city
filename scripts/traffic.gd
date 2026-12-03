extends Node3D
## Traffico e pedoni attorno al giocatore.
##
## Auto: corpi cinematici (AnimatableBody3D, il giocatore ci sbatte contro) che seguono le strade
## carrabili tenendo la destra. Alla fine di una via scelgono a caso una delle vie che partono
## da quell'incrocio (grafo costruito una volta sola). Rallentano in curva, si fermano dietro
## un'altra auto, davanti al giocatore o alla sua auto, e scartano a sinistra per superare le auto
## parcheggiate. Compaiono e spariscono lontano dal giocatore (fuori vista).
##
## Pedoni: camminano avanti e indietro sui marciapiedi (percorsi salvati da road_builder), con
## qualche sosta; vestiti, carnagione e andatura diversi; gli anziani piu' lenti.

const CarModel := preload("res://scripts/car_model.gd")
const Car := preload("res://scripts/car.gd")
const CarDamage := preload("res://scripts/car_damage.gd")
const Audio := preload("res://scripts/audio.gd")

const MAX_CARS := 12
const CAR_NEAR := 90.0  # non compaiono piu' vicino di cosi'
const CAR_FAR := 260.0
const CAR_DROP := 330.0
const MAX_PEDS := 26
const PED_NEAR := 25.0
const PED_FAR := 140.0
const PED_DROP := 190.0

signal crime(kind: String, pos: Vector3)  # reati del giocatore: li raccoglie police.gd

var game: Node3D
var map: Node3D
var _rng := RandomNumberGenerator.new()

var _roads: Array = []  # {pts: PackedVector3Array, along: PackedFloat32Array, len, lat, speed}
var _links := {}  # "ri:0" / "ri:1" -> Array di [rj, idx]
var _cars: Array = []
var _peds: Array = []
var _paths: Array = []  # {pts, along, len}
var _spawn_timer := 0.0
var _burn_t := 0.0
var _wrecks: Array = []  # auto del traffico tamponate: ora sono corpi fisici, spariscono lontano
const PED_LAYER := 16
var _first := true  # al primo giro riempie subito il paese (anche vicino al giocatore)


func setup(game_node: Node3D) -> void:
	name = "Traffico"
	game = game_node
	map = game.map
	_rng.seed = 2024
	_build_graph()
	for p: PackedVector3Array in map.sidewalk_paths:
		_paths.append({"pts": p, "along": _along(p), "len": _along(p)[p.size() - 1]})
	print("Traffico: %d strade nel grafo, %d percorsi pedonali" % [_roads.size(), _paths.size()])


# ---------------------------------------------------------------- grafo stradale

func _build_graph() -> void:
	for r in map.drive_roads:
		if r["type"] in ["service", "track"]:
			continue
		var pts: PackedVector3Array = r["points"]
		if pts.size() < 3:
			continue
		var along := _along(pts)
		var w: float = r["width"]
		var spd := 12.5
		if r["type"] in ["primary", "secondary", "trunk"]:
			spd = 15.0
		elif r["type"] in ["living_street"]:
			spd = 6.0
		_roads.append({"pts": pts, "along": along, "len": along[pts.size() - 1],
				"lat": clampf(w * 0.25, 0.9, 1.7), "speed": spd})
	# indice spaziale dei punti (celle da 6 m)
	var cells := {}
	for ri in _roads.size():
		var pts: PackedVector3Array = _roads[ri]["pts"]
		for k in pts.size():
			var c := Vector2i(floori(pts[k].x / 6.0), floori(pts[k].z / 6.0))
			if not cells.has(c):
				cells[c] = []
			cells[c].append([ri, k])
	for ri in _roads.size():
		var pts: PackedVector3Array = _roads[ri]["pts"]
		for e in 2:
			var p := pts[0] if e == 0 else pts[pts.size() - 1]
			var best := {}  # una sola entrata per strada: il punto piu' vicino
			var c0 := Vector2i(floori(p.x / 6.0), floori(p.z / 6.0))
			for dx in range(-1, 2):
				for dz in range(-1, 2):
					for it in cells.get(c0 + Vector2i(dx, dz), []):
						if it[0] == ri:
							continue
						var q: Vector3 = _roads[it[0]]["pts"][it[1]]
						var d := Vector2(q.x - p.x, q.z - p.z).length()
						if d < 4.0 and (not best.has(it[0]) or d < best[it[0]][1]):
							best[it[0]] = [it[1], d]
			var out: Array = []
			for rj in best:
				out.append([rj, best[rj][0]])
			_links["%d:%d" % [ri, e]] = out


func _along(pts: PackedVector3Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(pts.size())
	var acc := 0.0
	for k in pts.size():
		if k > 0:
			acc += Vector2(pts[k].x - pts[k - 1].x, pts[k].z - pts[k - 1].z).length()
		out[k] = acc
	return out


## Punto e direzione sulla polilinea alla distanza s.
func _sample(pts: PackedVector3Array, along: PackedFloat32Array, s: float) -> Array:
	var n := pts.size()
	s = clampf(s, 0.0, along[n - 1])
	var lo := 0
	var hi := n - 1
	while hi - lo > 1:
		var mid := (lo + hi) / 2
		if along[mid] <= s:
			lo = mid
		else:
			hi = mid
	var seg := maxf(along[hi] - along[lo], 0.0001)
	var t := (s - along[lo]) / seg
	var p := pts[lo].lerp(pts[hi], t)
	var d := (pts[hi] - pts[lo]).normalized()
	return [p, d]


func _focus() -> Vector3:
	if game.current_car:
		return game.current_car.global_position
	return game.player.global_position


# ---------------------------------------------------------------- ciclo

func _physics_process(delta: float) -> void:
	if _roads.is_empty():
		return
	var f := _focus()
	_spawn_timer -= delta
	if _spawn_timer <= 0.0:
		_spawn_timer = 0.5
		_manage_cars(f)
		_manage_peds(f)
		_first = false
	for c in _cars:
		_drive(c, delta)
	for p in _peds:
		_update_ped(p, delta)
	_check_impacts()
	for i in range(_wrecks.size() - 1, -1, -1):
		var w: Node3D = _wrecks[i]
		if w.global_position.distance_to(f) > CAR_DROP:
			w.queue_free()
			_wrecks.remove_at(i)


func _manage_cars(f: Vector3) -> void:
	for i in range(_cars.size() - 1, -1, -1):
		var c: Dictionary = _cars[i]
		if (c["node"] as Node3D).global_position.distance_to(f) > CAR_DROP:
			c["node"].queue_free()
			_cars.remove_at(i)
	var tries := 0
	while _cars.size() < MAX_CARS and tries < (300 if _first else 12):
		tries += 1
		var ri := _rng.randi() % _roads.size()
		var r: Dictionary = _roads[ri]
		var s: float = _rng.randf() * r["len"]
		var smp := _sample(r["pts"], r["along"], s)
		var p: Vector3 = smp[0]
		var d := Vector2(p.x - f.x, p.z - f.z).length()
		if d < (25.0 if _first else CAR_NEAR) or d > CAR_FAR:
			continue
		var crowded := false
		for o in _cars:
			if (o["node"] as Node3D).global_position.distance_to(p) < 15.0:
				crowded = true
				break
		if crowded:
			continue
		_cars.append(_new_car(ri, s, 1 if _rng.randf() < 0.5 else -1))


func _new_car(ri: int, s: float, dir: int) -> Dictionary:
	var dummy := Car.new()  # solo per scegliere modello e vernice con gli stessi pesi
	dummy.randomize_look(_rng)
	var model: String = dummy.model
	var paint: Color = dummy.paint
	var metallic: bool = dummy.metallic
	dummy.free()
	# corpo rigido "congelato" (si muove a comando); se viene tamponato si scongela e diventa fisico
	var body := RigidBody3D.new()
	body.name = "AutoTraffico"
	body.freeze = true
	body.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	body.mass = 1100.0
	body.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	body.center_of_mass = Vector3(0, 0.45, 0)
	var lay: Dictionary = CarModel.layout(model)
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(lay["W"], 1.15, lay["L"])
	cs.shape = box
	cs.position = Vector3(0, 0.66, 0)
	body.add_child(cs)
	var mi := MeshInstance3D.new()
	mi.mesh = CarModel.body_mesh(model)
	mi.set_surface_override_material(0, CarModel.paint_material(paint, metallic))
	body.add_child(mi)
	var wheels: Array = []
	var tx: float = lay["track"] * 0.5
	for w in [[-tx, lay["front_z"]], [tx, lay["front_z"]], [-tx, lay["rear_z"]], [tx, lay["rear_z"]]]:
		var wm := MeshInstance3D.new()
		wm.mesh = CarModel.wheel_mesh(CarModel.MODELS[model]["hubcap"])
		wm.position = Vector3(w[0], CarModel.WHEEL_Y, w[1])
		body.add_child(wm)
		wheels.append(wm)
	add_child(body)
	var c := {"node": body, "ri": ri, "s": s, "dir": dir, "speed": 0.0, "shift": 0.0, "wheels": wheels,
			"spin": 0.0, "len": lay["L"], "W": lay["W"]}
	_place_car(c, 1.0)
	body.reset_physics_interpolation()
	return c


func _drive(c: Dictionary, delta: float) -> void:
	var r: Dictionary = _roads[c["ri"]]
	var body: Node3D = c["node"]
	var pos := body.global_position
	var fwd := body.global_basis.z
	var fwd2 := Vector2(fwd.x, fwd.z).normalized()
	var right2 := Vector2(-fwd2.y, fwd2.x)  # destra in pianta (guardando lungo fwd, y in su)
	var target: float = r["speed"]
	# curva davanti: rallenta
	var ahead := _sample(r["pts"], r["along"], c["s"] + c["dir"] * 12.0)
	var now := _sample(r["pts"], r["along"], c["s"])
	var d0: Vector3 = now[1] * c["dir"]
	var d1: Vector3 = ahead[1] * c["dir"]
	var bend := acos(clampf(Vector2(d0.x, d0.z).normalized().dot(Vector2(d1.x, d1.z).normalized()), -1.0, 1.0))
	target = minf(target, lerpf(target, 4.5, clampf(bend / 0.9, 0.0, 1.0)))
	# ostacoli: auto del traffico, auto parcheggiate, giocatore e la sua auto
	var want_shift := 0.0
	var obstacles: Array = []
	for o in _cars:
		if not is_same(o, c):
			obstacles.append([(o["node"] as Node3D).global_position, false])
	for pc in game.cars:
		obstacles.append([(pc as Node3D).global_position, pc != game.current_car])
	if game.current_car == null:
		obstacles.append([game.player.global_position, false])
	for pd in _peds:
		if pd["state"] != "walk":
			obstacles.append([(pd["node"] as Node3D).global_position, false])
	for ob in obstacles:
		var op: Vector3 = ob[0]
		var rel := Vector2(op.x - pos.x, op.z - pos.z)
		var fa := rel.dot(fwd2)
		var la := rel.dot(right2)  # positivo = a destra
		if fa < 0.5 or fa > 16.0 or absf(op.y - pos.y) > 4.0:
			continue
		# dopo qualche secondo di attesa si aggira anche un ostacolo fermo (giocatore, auto bloccata)
		var parked: bool = ob[1] or c.get("wait", 0.0) > 4.0
		if parked and la > -0.6 and la < 3.0:
			# auto in sosta sul nostro lato: la superiamo spostandoci a sinistra
			var need := 2.0 - la
			if need < 2.6:
				want_shift = maxf(want_shift, need)
				continue
		if absf(la) < 1.8:
			target = minf(target, maxf(0.0, (fa - 6.5) * 1.2))
	# pattuglia a sirene spiegate in arrivo: accosta a destra e rallenta
	if game.police and game.police.level > 0:
		for u in game.police._units:
			var pcar = u["car"]
			if is_instance_valid(pcar) and (pcar as Node3D).global_position.distance_to(pos) < 35.0:
				want_shift = minf(want_shift, -0.9)
				target = minf(target, 2.0)
				break
	c["shift"] = move_toward(c["shift"], want_shift, delta * 1.2)
	c["wait"] = c.get("wait", 0.0) + delta if c["speed"] < 0.3 else 0.0
	# bloccata da un po': ogni tanto suona il clacson
	if c["wait"] > 1.5 and _rng.randf() < delta * 0.4:
		Audio.play_at("clacson", body.global_position + Vector3(0, 0.8, 0), -2.0, _rng.randf_range(0.9, 1.1), 8.0)
	if c["wait"] > 12.0:
		# ultima risorsa: inversione a U
		c["dir"] = -c["dir"]
		c["wait"] = 0.0
	var acc := 3.0 if target > c["speed"] else 7.0
	c["speed"] = move_toward(c["speed"], target, acc * delta)
	c["s"] += c["dir"] * c["speed"] * delta
	if c["s"] < 0.0 or c["s"] > r["len"]:
		_next_road(c)
	_place_car(c, delta)
	# ruote che girano
	c["spin"] += c["speed"] * delta / CarModel.WHEEL_R
	for wm: Node3D in c["wheels"]:
		wm.rotation.x = c["spin"]


func _next_road(c: Dictionary) -> void:
	var end := 0 if c["s"] < 0.0 else 1
	var opts: Array = _links.get("%d:%d" % [c["ri"], end], [])
	if opts.is_empty():
		# vicolo cieco: inversione
		c["dir"] = -c["dir"]
		c["s"] = clampf(c["s"], 0.0, _roads[c["ri"]]["len"])
		return
	var pick: Array = opts[_rng.randi() % opts.size()]
	var rj: int = pick[0]
	var idx: int = pick[1]
	var r2: Dictionary = _roads[rj]
	# incrocio occupato da un'altra auto: aspetta all'imbocco (riprova al prossimo passo)
	var entry: Vector3 = r2["pts"][idx]
	for o in _cars:
		if not is_same(o, c) and c.get("wait", 0.0) < 2.5 and (o["node"] as Node3D).global_position.distance_to(entry) < 7.0:
			c["s"] = clampf(c["s"], 0.0, _roads[c["ri"]]["len"])
			c["speed"] = 0.0
			return
	var n2: int = r2["pts"].size()
	var dir := 1 if _rng.randf() < 0.5 else -1
	if idx <= 1:
		dir = 1
	elif idx >= n2 - 2:
		dir = -1
	c["ri"] = rj
	c["s"] = r2["along"][idx] + dir * 1.0
	c["dir"] = dir


func _place_car(c: Dictionary, delta: float) -> void:
	var r: Dictionary = _roads[c["ri"]]
	var smp := _sample(r["pts"], r["along"], c["s"])
	var p: Vector3 = smp[0]
	var d: Vector3 = smp[1] * c["dir"]
	var right := Vector3(-d.z, 0, d.x).normalized()  # a destra guardando avanti (in Italia si tiene la destra)
	var lat: float = r["lat"] - c["shift"]
	var pos := p + right * lat
	var body: Node3D = c["node"]
	# muso verso +Z del modello; il volante segue la strada con un po' di ritardo
	# solo imbardata (smussata) e beccheggio: niente rollio nelle svolte
	var yaw_t := atan2(d.x, d.z)
	var pitch := -atan2(d.y, Vector2(d.x, d.z).length())
	var yaw: float = c.get("yaw", yaw_t)
	if delta < 1.0:
		yaw = lerp_angle(yaw, yaw_t, clampf(delta * 6.0, 0.0, 1.0))
	else:
		yaw = yaw_t
	c["yaw"] = yaw
	body.global_transform = Transform3D(Basis.from_euler(Vector3(pitch, yaw, 0.0)), pos)


# ---------------------------------------------------------------- pedoni

func _manage_peds(f: Vector3) -> void:
	if _paths.is_empty():
		return
	for i in range(_peds.size() - 1, -1, -1):
		var p: Dictionary = _peds[i]
		if p.has("cop"):
			continue
		if (p["node"] as Node3D).global_position.distance_to(f) > PED_DROP:
			p["node"].queue_free()
			_peds.remove_at(i)
	var tries := 0
	while _peds.size() < MAX_PEDS and tries < (400 if _first else 15):
		tries += 1
		var pi := _rng.randi() % _paths.size()
		var path: Dictionary = _paths[pi]
		var s: float = _rng.randf() * path["len"]
		var smp := _sample(path["pts"], path["along"], s)
		var q: Vector3 = smp[0]
		var d := Vector2(q.x - f.x, q.z - f.z).length()
		if d < (6.0 if _first else PED_NEAR) or d > PED_FAR:
			continue
		_peds.append(_new_ped(pi, s))


func _new_ped(pi: int, s: float, cop := false) -> Dictionary:
	# corpo cinematico: il giocatore a piedi ci sbatte contro (le auto no: gli urti li calcola lo script)
	var root := AnimatableBody3D.new()
	root.name = "Pedone"
	root.sync_to_physics = false
	root.collision_layer = PED_LAYER
	root.collision_mask = 0
	var pcs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.28
	cap.height = 1.75
	pcs.shape = cap
	pcs.position = Vector3(0, 0.88, 0)
	root.add_child(pcs)
	var old := _rng.randf() < 0.3
	var skins := [Color(0.93, 0.78, 0.65), Color(0.87, 0.70, 0.56), Color(0.72, 0.53, 0.39), Color(0.45, 0.31, 0.22)]
	var tops := [Color(0.15, 0.20, 0.35), Color(0.55, 0.12, 0.12), Color(0.85, 0.85, 0.82), Color(0.25, 0.38, 0.25),
		Color(0.45, 0.42, 0.40), Color(0.75, 0.55, 0.20), Color(0.10, 0.10, 0.10), Color(0.55, 0.65, 0.80)]
	var bottoms := [Color(0.18, 0.24, 0.42), Color(0.15, 0.15, 0.16), Color(0.40, 0.36, 0.30), Color(0.30, 0.30, 0.32)]
	var hairs := [Color(0.12, 0.08, 0.05), Color(0.30, 0.20, 0.10), Color(0.55, 0.40, 0.20), Color(0.08, 0.08, 0.08)]
	var skin: Color = skins[_rng.randi() % skins.size()]
	var top: Color = tops[_rng.randi() % tops.size()]
	var bottom: Color = bottoms[_rng.randi() % bottoms.size()]
	var hair: Color = Color(0.75, 0.75, 0.73) if old else hairs[_rng.randi() % hairs.size()]
	if cop:
		# divisa da carabiniere: giacca e pantaloni blu scuro, banda rossa, bandoliera bianca, berretto
		old = false
		top = Color(0.07, 0.09, 0.18)
		bottom = Color(0.06, 0.07, 0.14)
		hair = Color(0.12, 0.08, 0.05)
	var h := _rng.randf_range(0.92, 1.05) * (0.96 if old else 1.0)
	var model := Node3D.new()
	model.scale = Vector3(h, h, h)
	root.add_child(model)
	var legs: Array = []
	var arms: Array = []
	for side in [-1, 1]:
		var leg := Node3D.new()
		leg.position = Vector3(0.11 * side, 0.9, 0)
		model.add_child(leg)
		_pbox(leg, Vector3(0.17, 0.86, 0.19), Vector3(0, -0.43, 0), bottom)
		_pbox(leg, Vector3(0.18, 0.09, 0.28), Vector3(0, -0.86, 0.04), Color(0.12, 0.10, 0.09))
		legs.append(leg)
		var arm := Node3D.new()
		arm.position = Vector3(0.29 * side, 1.48, 0)
		model.add_child(arm)
		_pbox(arm, Vector3(0.12, 0.6, 0.14), Vector3(0, -0.29, 0), top)
		_pbox(arm, Vector3(0.10, 0.11, 0.11), Vector3(0, -0.64, 0), skin)
		arms.append(arm)
	_pbox(model, Vector3(0.46, 0.62, 0.25), Vector3(0, 1.22, 0), top)
	_pbox(model, Vector3(0.40, 0.14, 0.23), Vector3(0, 0.88, 0), bottom)
	_pbox(model, Vector3(0.24, 0.27, 0.25), Vector3(0, 1.69, 0), skin)
	_pbox(model, Vector3(0.26, 0.09, 0.27), Vector3(0, 1.85, -0.01), hair)
	_pbox(model, Vector3(0.26, 0.16, 0.06), Vector3(0, 1.75, -0.12), hair)
	if cop:
		for leg: Node3D in legs:
			for sx in [-1.0, 1.0]:
				_pbox(leg, Vector3(0.012, 0.8, 0.05), Vector3(sx * 0.088, -0.42, 0), Color(0.75, 0.08, 0.08))
		_pbox(model, Vector3(0.48, 0.06, 0.27), Vector3(0, 0.96, 0), Color(0.95, 0.95, 0.93))  # cinturone
		var sash := MeshInstance3D.new()  # bandoliera in diagonale
		var sb := BoxMesh.new()
		sb.size = Vector3(0.07, 0.75, 0.27)
		var sm := StandardMaterial3D.new()
		sm.albedo_color = Color(0.95, 0.95, 0.93)
		sb.material = sm
		sash.mesh = sb
		sash.position = Vector3(0, 1.22, 0.003)
		sash.rotation.z = 0.6
		model.add_child(sash)
		_pbox(model, Vector3(0.29, 0.10, 0.31), Vector3(0, 1.88, 0), top)  # berretto
		_pbox(model, Vector3(0.30, 0.04, 0.32), Vector3(0, 1.84, 0), Color(0.70, 0.07, 0.07))  # fascia rossa
		_pbox(model, Vector3(0.26, 0.02, 0.12), Vector3(0, 1.82, 0.19), Color(0.03, 0.03, 0.03))  # visiera
	elif _rng.randf() < 0.3:
		# borsa della spesa
		_pbox(arms[1], Vector3(0.12, 0.30, 0.28), Vector3(0.04, -0.85, 0), Color(0.85, 0.82, 0.72))
	add_child(root)
	var path: Dictionary = _paths[pi]
	var p := {"node": root, "model": model, "legs": legs, "arms": arms, "pi": pi, "s": s,
		"dir": 1 if _rng.randf() < 0.5 else -1, "speed": _rng.randf_range(0.9, 1.1) * (0.8 if old else 1.35),
		"phase": _rng.randf() * TAU, "pause": 0.0, "off": _rng.randf_range(-0.25, 0.25),
		"state": "walk", "t": 0.0, "vel": Vector3.ZERO, "flee_dir": Vector3.ZERO, "yaw": 0.0, "old": old}
	_place_ped(p)
	root.reset_physics_interpolation()
	return p


func _pbox(parent: Node3D, size: Vector3, pos: Vector3, col: Color) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	var mat := StandardMaterial3D.new()
	mat.albedo_color = col
	mat.roughness = 0.9
	bm.material = mat
	mi.mesh = bm
	mi.position = pos
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	parent.add_child(mi)


func _update_ped(p: Dictionary, delta: float) -> void:
	match p["state"]:
		"walk":
			_walk(p, delta)
		"down":
			_fallen(p, delta)
		"getup":
			_getting_up(p, delta)
		"flee":
			_flee(p, delta)
		"cop":
			(p["cop"] as Callable).call(p, delta)


func _walk(p: Dictionary, delta: float) -> void:
	var path: Dictionary = _paths[p["pi"]]
	var moving := true
	if p["pause"] > 0.0:
		p["pause"] -= delta
		moving = false
	else:
		# si scansa se arriva un'auto guidata dal giocatore
		if game.current_car and (game.current_car as Node3D).global_position.distance_to((p["node"] as Node3D).global_position) < 4.0:
			p["pause"] = 1.0
		p["s"] += p["dir"] * p["speed"] * delta
		if p["s"] < 0.0 or p["s"] > path["len"]:
			p["dir"] = -p["dir"]
			p["s"] = clampf(p["s"], 0.0, path["len"])
			p["pause"] = _rng.randf_range(0.5, 3.0)
		elif _rng.randf() < delta * 0.02:
			p["pause"] = _rng.randf_range(2.0, 6.0)  # due chiacchiere, una vetrina...
			if _rng.randf() < 0.3:
				p["dir"] = -p["dir"]
	# si scansano: chi incrocia un altro pedone si sposta verso il proprio lato
	var me: Vector3 = (p["node"] as Node3D).global_position
	for o in _peds:
		if is_same(o, p):
			continue
		var op: Vector3 = (o["node"] as Node3D).global_position
		if me.distance_to(op) < 0.9:
			var away: float = 0.35 if p["off"] >= o["off"] else -0.35
			p["off"] = move_toward(p["off"], away, delta * 0.8)
			if p["dir"] == o["dir"] and p["speed"] > o["speed"]:
				p["pause"] = maxf(p["pause"], 0.4)  # non lo sorpassa attraversandolo
	_place_ped(p)
	# passo: gambe e braccia oscillano, ferme quando sosta
	if moving and p["pause"] <= 0.0:
		p["phase"] += delta * p["speed"] * 5.5
	var sw: float = sin(p["phase"]) * (0.55 if moving and p["pause"] <= 0.0 else 0.0)
	(p["legs"][0] as Node3D).rotation.x = sw
	(p["legs"][1] as Node3D).rotation.x = -sw
	(p["arms"][0] as Node3D).rotation.x = -sw * 0.8
	(p["arms"][1] as Node3D).rotation.x = sw * 0.8
	(p["model"] as Node3D).position.y = absf(sin(p["phase"])) * 0.04


func _place_ped(p: Dictionary) -> void:
	var path: Dictionary = _paths[p["pi"]]
	var smp := _sample(path["pts"], path["along"], p["s"])
	var q: Vector3 = smp[0]
	var d: Vector3 = smp[1] * p["dir"]
	d.y = 0.0
	if d.length() < 0.01:
		return
	d = d.normalized()
	var side := Vector3(-d.z, 0, d.x)
	var root: Node3D = p["node"]
	root.global_transform = Transform3D(Basis.looking_at(-d, Vector3.UP), q + side * p["off"])
	p["yaw"] = atan2(d.x, d.z)


# ---------------------------------------------------------------- pugni, investimenti, fuga

## Pugno del giocatore: colpisce il pedone piu' vicino davanti (entro ~1.4 m).
func punch(origin: Vector3, fwd: Vector3) -> bool:
	var best = null
	var bd := 1.5
	for p in _peds:
		if p["state"] == "down" or p["state"] == "getup":
			continue
		var rel: Vector3 = (p["node"] as Node3D).global_position - origin
		rel.y = 0.0
		var d := rel.length()
		if d < bd and (d < 0.4 or rel.normalized().dot(fwd) > 0.45):
			bd = d
			best = p
	if best == null:
		return false
	_knock(best, fwd * 4.5 + Vector3(0, 2.2, 0), origin)
	Audio.play_at("pugno", (best["node"] as Node3D).global_position + Vector3(0, 1.3, 0), 0.0, 1.0, 4.0)
	crime.emit("aggressione_carabiniere" if best.has("cop") else "pugno", origin)
	return true


## Butta a terra il pedone con una spinta; i passanti vicini si spaventano e scappano da "threat".
func _knock(p: Dictionary, impulse: Vector3, threat: Vector3) -> void:
	var root: AnimatableBody3D = p["node"]
	p["state"] = "down"
	p["t"] = 0.0
	p["vel"] = impulse
	p["fall"] = 0.0
	root.collision_layer = 0  # a terra non fa da muro
	var hd := Vector3(impulse.x, 0, impulse.z)
	if hd.length() > 0.1:
		# guarda verso chi l'ha colpito e cade all'indietro
		var dn := hd.normalized()
		p["yaw"] = atan2(-dn.x, -dn.z)
	else:
		p["yaw"] = root.global_rotation.y
	for o in _peds:
		if is_same(o, p) or o["state"] == "down" or o["state"] == "getup" or o.has("cop"):
			continue
		if (o["node"] as Node3D).global_position.distance_to(root.global_position) < 28.0:
			_start_flee(o, threat)


func _start_flee(p: Dictionary, threat: Vector3) -> void:
	var pos: Vector3 = (p["node"] as Node3D).global_position
	var away := Vector3(pos.x - threat.x, 0, pos.z - threat.z)
	if away.length() < 0.1:
		away = Vector3(_rng.randf_range(-1, 1), 0, _rng.randf_range(-1, 1))
	p["flee_dir"] = away.normalized()
	p["state"] = "flee"
	p["t"] = 0.0
	p["pause"] = 0.0


## Quota del suolo sotto il punto (terreno, strade, tetti delle auto...), escludendo i pedoni.
func _ground(pos: Vector3) -> float:
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(pos + Vector3(0, 1.2, 0), pos + Vector3(0, -30, 0), 1)
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return map.height_at(pos.x, pos.z)
	return hit["position"].y


func _fallen(p: Dictionary, delta: float) -> void:
	var root: Node3D = p["node"]
	var model: Node3D = p["model"]
	p["t"] += delta
	var v: Vector3 = p["vel"]
	var pos := root.global_position + v * delta
	var g := _ground(pos)
	if pos.y <= g + 0.02:
		pos.y = g
		v.y = maxf(v.y, 0.0)
		v.x = move_toward(v.x, 0.0, 9.0 * delta)
		v.z = move_toward(v.z, 0.0, 9.0 * delta)
		if absf(v.y) < 0.01 and Vector2(v.x, v.z).length() > 4.0:
			v.y = 1.5  # rimbalzo se arriva forte
	else:
		v.y -= 20.0 * delta
	p["vel"] = v
	# caduta all'indietro in ~0.35 s, braccia e gambe scomposte
	p["fall"] = minf(p["fall"] + delta / 0.35, 1.0)
	model.rotation.x = -PI * 0.5 * ease(p["fall"], 0.6)
	model.position.y = 0.12 * p["fall"]
	(p["legs"][0] as Node3D).rotation.x = 0.3 * p["fall"]
	(p["legs"][1] as Node3D).rotation.x = -0.2 * p["fall"]
	(p["arms"][0] as Node3D).rotation.x = -2.6 * p["fall"]
	(p["arms"][1] as Node3D).rotation.x = -2.2 * p["fall"]
	root.global_transform = Transform3D(Basis(Vector3.UP, p["yaw"]), pos)
	if p["t"] > 5.0 and Vector2(v.x, v.z).length() < 0.1:
		p["state"] = "getup"
		p["t"] = 0.0


func _getting_up(p: Dictionary, delta: float) -> void:
	var model: Node3D = p["model"]
	p["t"] += delta
	var k := 1.0 - clampf(p["t"] / 0.8, 0.0, 1.0)
	model.rotation.x = -PI * 0.5 * k
	model.position.y = 0.12 * k
	if k <= 0.0:
		var root: AnimatableBody3D = p["node"]
		root.collision_layer = PED_LAYER
		if p.has("cop"):
			p["state"] = "cop"
			return
		_start_flee(p, game.player.global_position if game.current_car == null else (game.current_car as Node3D).global_position)


## Fuga: corre lontano dalla minaccia, gira attorno ai muri, poi rallenta e cammina.
func _flee(p: Dictionary, delta: float) -> void:
	var root: Node3D = p["node"]
	p["t"] += delta
	var dir: Vector3 = p["flee_dir"]
	var speed: float = (2.6 if p["old"] else 4.6) if p["t"] < 10.0 else 1.2
	var pos := root.global_position
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(pos + Vector3(0, 0.9, 0), pos + Vector3(0, 0.9, 0) + dir * 1.2, 1)
	if not space.intersect_ray(q).is_empty():
		dir = dir.rotated(Vector3.UP, PI * 0.5 * (1.0 if _rng.randf() < 0.5 else -1.0))
		p["flee_dir"] = dir
	elif _rng.randf() < delta * 0.3:
		p["flee_dir"] = dir.rotated(Vector3.UP, _rng.randf_range(-0.5, 0.5))
	pos += dir * speed * delta
	pos.y = _ground(pos)
	var yaw: float = lerp_angle(p["yaw"], atan2(dir.x, dir.z), clampf(delta * 8.0, 0.0, 1.0))
	p["yaw"] = yaw
	root.global_transform = Transform3D(Basis(Vector3.UP, yaw), pos)
	p["phase"] += delta * speed * 4.0
	var sw: float = sin(p["phase"]) * (0.9 if speed > 2.0 else 0.5)
	(p["legs"][0] as Node3D).rotation.x = sw
	(p["legs"][1] as Node3D).rotation.x = -sw
	(p["arms"][0] as Node3D).rotation.x = -sw
	(p["arms"][1] as Node3D).rotation.x = sw
	(p["model"] as Node3D).rotation.x = 0.0
	(p["model"] as Node3D).position.y = absf(sin(p["phase"])) * 0.06


## Urti: l'auto del giocatore e quelle del traffico investono i pedoni; l'auto del giocatore
## che tampona un'auto del traffico la "sveglia" (diventa un corpo fisico e viene spinta via).
func _check_impacts() -> void:
	var movers: Array = []  # [Transform3D, velocita', meta' larghezza, meta' lunghezza]
	var pc: RigidBody3D = game.current_car
	if pc:
		var lay: Dictionary = CarModel.layout(pc.model)
		movers.append([pc.global_transform, pc.linear_velocity, lay["W"] * 0.5, lay["L"] * 0.5])
	for c in _cars:
		var b: Node3D = c["node"]
		movers.append([b.global_transform, b.global_basis.z * c["speed"], c["W"] * 0.5, c["len"] * 0.5])
	for w: RigidBody3D in _wrecks:
		movers.append([w.global_transform, w.linear_velocity, 0.9, 2.1])
	# il giocatore a piedi investito da qualunque auto che non sia la sua
	if pc == null and not game.player.dead:
		var others: Array = []
		for c in _cars:
			others.append([c["node"], (c["node"] as Node3D).global_basis.z * c["speed"], c["W"] * 0.5, c["len"] * 0.5])
		for oc: RigidBody3D in game.cars:
			others.append([oc, oc.linear_velocity, 0.9, 2.2])
		for w: RigidBody3D in _wrecks:
			others.append([w, w.linear_velocity, 0.9, 2.1])
		var me: Vector3 = game.player.global_position
		for o in others:
			var ov: Vector3 = o[1]
			if ov.length() < 3.0:
				continue
			var lp: Vector3 = (o[0] as Node3D).global_transform.affine_inverse() * me
			if game.player._since_hurt > 0.6 and absf(lp.x) < o[2] + 0.35 and absf(lp.z) < o[3] + 0.35 and lp.y > -1.5 and lp.y < 2.0:
				game.player.hurt(ov.length() * 4.5, ov * 0.8 + Vector3(0, 4.0, 0))
				break
	# vicino a un'auto in fiamme ci si scotta
	_burn_t -= get_physics_process_delta_time()
	if _burn_t <= 0.0 and not game.player.dead:
		_burn_t = 0.25
		var me2: Vector3 = (pc as Node3D).global_position if pc else game.player.global_position
		var cars_all: Array = []
		cars_all.append_array(game.cars)
		cars_all.append_array(_wrecks)
		for b: RigidBody3D in cars_all:
			if not is_instance_valid(b):
				continue
			var dmg = b.get("damage") if b.get("damage") != null else (b.get_meta("damage") if b.has_meta("damage") else null)
			if dmg and dmg._fire != null and b.global_position.distance_to(me2) < 2.8 and b != pc:
				game.player.hurt(4.0)
	for m in movers:
		var vel: Vector3 = m[1]
		var sp := vel.length()
		if sp < 2.5:
			continue
		var inv: Transform3D = (m[0] as Transform3D).affine_inverse()
		for p in _peds:
			if p["state"] == "down" or p["state"] == "getup":
				continue
			var lp: Vector3 = inv * (p["node"] as Node3D).global_position
			if absf(lp.x) < m[2] + 0.3 and absf(lp.z) < m[3] + 0.3 and lp.y > -1.5 and lp.y < 2.0:
				_knock(p, vel * 0.85 + Vector3(0, 2.0 + sp * 0.25, 0), (m[0] as Transform3D).origin)
				Audio.play_at("pugno", (p["node"] as Node3D).global_position + Vector3(0, 1.0, 0), 4.0, 0.7, 6.0)
				if pc and (m[0] as Transform3D).origin == pc.global_transform.origin:
					crime.emit("investimento_carabiniere" if p.has("cop") else "investimento", (m[0] as Transform3D).origin)
	# tamponamenti contro le auto del traffico: l'auto del giocatore, le pattuglie, quelle spinte via
	for hc in game.cars:
		if not is_instance_valid(hc) or (hc as RigidBody3D).linear_velocity.length() < 2.0:
			continue
		var hb: RigidBody3D = hc
		var ppos := hb.global_position
		var plen: float = CarModel.layout(hb.model)["L"] * 0.5
		for i in range(_cars.size() - 1, -1, -1):
			var c: Dictionary = _cars[i]
			var body: RigidBody3D = c["node"]
			var lp := body.global_transform.affine_inverse() * ppos
			if absf(lp.x) < c["W"] * 0.5 + 1.2 and absf(lp.z) < c["len"] * 0.5 + plen + 0.4 and absf(lp.y) < 2.0:
				var rel: Vector3 = hb.linear_velocity - body.global_basis.z * c["speed"]
				_wreck(i, rel)
				if hb == pc and rel.length() > 8.0:
					crime.emit("incidente", ppos)


func _wreck(i: int, rel: Vector3 = Vector3.ZERO) -> void:
	var c: Dictionary = _cars[i]
	var body: RigidBody3D = c["node"]
	_cars.remove_at(i)
	var v: Vector3 = body.global_basis.z * c["speed"]
	body.freeze = false
	body.linear_velocity = v
	body.angular_damp = 1.0
	_wrecks.append(body)
	# da qui in poi prende danni come le altre auto; la prima botta e' quella del tamponamento
	var mi: MeshInstance3D = null
	for ch in body.get_children():
		if ch is MeshInstance3D and (ch as MeshInstance3D).get_surface_override_material(0) != null:
			mi = ch
			break
	if mi:
		var dmg := CarDamage.new()
		body.add_child(dmg)
		dmg.setup(body, mi, Vector3(c["W"], 1.1, c["len"]))
		dmg.on_explode = func(pos: Vector3) -> void: explosion(pos, body)
		body.set_meta("damage", dmg)
		if rel.length() > CarDamage.MIN_HIT:
			dmg.hit(rel.length(), -rel.normalized())


## Esplosione: pedoni a terra, auto vicine spinte e danneggiate.
func explosion(pos: Vector3, source: Node3D) -> void:
	var who: Node3D = game.current_car if game.current_car else game.player
	if source == game.current_car or who.global_position.distance_to(pos) < 25.0:
		crime.emit("esplosione", pos)
	var pd: float = game.player.global_position.distance_to(pos)
	if pd < 10.0:
		var away: Vector3 = (game.player.global_position - pos).normalized()
		game.player.hurt((10.0 - pd) * 14.0, away * (10.0 - pd) * 1.2 + Vector3(0, 5, 0))
	for p in _peds:
		var pp: Vector3 = (p["node"] as Node3D).global_position
		var d := pp.distance_to(pos)
		if d < 10.0 and p["state"] != "down":
			var out := (pp - pos)
			out.y = 0.0
			_knock(p, out.normalized() * (12.0 - d) + Vector3(0, 6.0 - d * 0.4, 0), pos)
	var bodies: Array = []
	bodies.append_array(game.cars)
	bodies.append_array(_wrecks)
	for b: RigidBody3D in bodies:
		if b == source or not is_instance_valid(b):
			continue
		var d := b.global_position.distance_to(pos)
		if d > 9.0:
			continue
		var out := (b.global_position - pos).normalized() + Vector3(0, 0.6, 0)
		b.apply_central_impulse(out * b.mass * (9.0 - d) * 0.9)
		var dmg = b.get("damage") if b.get("damage") != null else (b.get_meta("damage") if b.has_meta("damage") else null)
		if dmg:
			dmg.skip()
			dmg.hit(4.0 + (9.0 - d) * 2.2, -out.normalized())
	# le auto del traffico vicine si fermano di colpo e vengono sbalzate
	for i in range(_cars.size() - 1, -1, -1):
		var c: Dictionary = _cars[i]
		var b: RigidBody3D = c["node"]
		var d := b.global_position.distance_to(pos)
		if d < 7.0:
			_wreck(i, (b.global_position - pos).normalized() * (14.0 - d))
			b.apply_central_impulse(((b.global_position - pos).normalized() + Vector3(0, 0.7, 0)) * b.mass * (7.0 - d))


## Carabiniere a piedi in "pos": usa lo stesso corpo dei pedoni (cade, si rialza, viene investito),
## ma lo guida police.gd tramite brain(p, delta).
func spawn_cop(pos: Vector3, brain: Callable) -> Dictionary:
	if _paths.is_empty():
		_paths.append({"pts": PackedVector3Array([pos, pos + Vector3(1, 0, 0)]), "along": PackedFloat32Array([0, 1]), "len": 1.0})
	var p := _new_ped(0, 0.0, true)
	p["cop"] = brain
	p["state"] = "cop"
	p["speed"] = 1.0
	(p["node"] as Node3D).global_position = pos
	(p["node"] as Node3D).reset_physics_interpolation()
	_peds.append(p)
	return p


func remove_ped(p: Dictionary) -> void:
	var i := _peds.find(p)
	if i >= 0:
		_peds.remove_at(i)
	if is_instance_valid(p["node"]):
		p["node"].queue_free()


## Corsa verso un punto (per i carabinieri a piedi): animazione come la fuga.
func run_ped(p: Dictionary, target: Vector3, speed: float, delta: float) -> void:
	var root: Node3D = p["node"]
	var pos := root.global_position
	var dir := Vector3(target.x - pos.x, 0, target.z - pos.z)
	var dist := dir.length()
	if dist > 0.05:
		dir /= dist
		var step := minf(speed * delta, maxf(dist - 0.6, 0.0))
		pos += dir * step
		pos.y = _ground(pos)
		p["yaw"] = lerp_angle(p["yaw"], atan2(dir.x, dir.z), clampf(delta * 10.0, 0.0, 1.0))
	root.global_transform = Transform3D(Basis(Vector3.UP, p["yaw"]), pos)
	var moving := dist > 0.7
	p["phase"] += delta * speed * 4.0 * (1.0 if moving else 0.0)
	var sw: float = sin(p["phase"]) * (0.8 if moving else 0.0)
	(p["legs"][0] as Node3D).rotation.x = sw
	(p["legs"][1] as Node3D).rotation.x = -sw
	(p["arms"][0] as Node3D).rotation.x = -sw
	(p["arms"][1] as Node3D).rotation.x = sw
	(p["model"] as Node3D).rotation.x = 0.0
	(p["model"] as Node3D).position.y = absf(sin(p["phase"])) * 0.05 if moving else 0.0
