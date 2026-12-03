extends Node3D
## Carabinieri e livello di ricercato.
##
## Ricercato: ogni reato (pugni, investimenti, incidenti, esplosioni, aggressioni ai carabinieri,
## furto di una loro auto) aggiunge "calore"; il calore da' da 1 a 5 stelle. Se nessun carabiniere
## ti vede per un po' (10 s + 5 s per stella) le stelle si azzerano ("SEMINATI").
##
## Stazione: e' quella reale di Via Roma 45 (OpenStreetMap, data/pois.json tipo "carabinieri"):
## l'edificio ha l'insegna e il tricolore, davanti sono parcheggiate due auto di servizio (si possono
## rubare, ma e' un reato). La prima pattuglia parte da li'.
##
## Pattuglie: auto fisiche (car.gd) guidate da un'IA che segue le strade verso di te e, quando
## ti vede da vicino, punta dritta. Lampeggianti blu e sirena bitonale. Sono tante quante le stelle
## (massimo 4). Vicino a te scendono due carabinieri che ti inseguono a piedi: se ti raggiungono
## (a piedi o in auto ferma) sei "ARRESTATO" e ricompari davanti alla stazione.

const Car := preload("res://scripts/car.gd")
const CarModel := preload("res://scripts/car_model.gd")

const THRESH := [0.0, 30.0, 120.0, 300.0, 600.0, 1000.0]
const CRIME_HEAT := {
	"pugno": 35.0, "investimento": 70.0, "incidente": 25.0, "esplosione": 150.0,
	"aggressione_carabiniere": 130.0, "investimento_carabiniere": 180.0,
	"furto_auto_carabinieri": 40.0, "danni_carabinieri": 60.0,
}
const BLUE := Color(0.05, 0.08, 0.20)
const SIREN_RANGE := 140.0

var game: Node3D
var map: Node3D
var traffic: Node3D
var level := 0
var heat := 0.0
var unseen := 0.0  # secondi senza che nessun carabiniere ti veda
var engaged := false  # ti hanno gia' visto dopo l'ultimo reato (prima sanno dove sei: la chiamata al 112)
var _units: Array = []  # {car, cops: Array, out: bool, stuck, rev, wp, wp_t, siren}
var _station := Vector3.INF
var _station_road := {}  # {pos, dir}
var _spawn_t := 0.0
var _crime_cd := {}
var _cells := {}
var _rng := RandomNumberGenerator.new()
var _stolen := {}
# grafo stradale per l'inseguimento: nodi ogni ~8 m, archi lungo le vie e agli incroci
var _npos := PackedVector3Array()
var _adj: Array = []  # per nodo: Array di [vicino, peso]
var _ncells := {}
var _dist := PackedFloat64Array()  # distanza (lungo le strade) di ogni nodo dal giocatore
var _dist_t := 0.0


func setup(game_node: Node3D) -> void:
	name = "Carabinieri"
	game = game_node
	map = game.map
	traffic = game.traffic
	_rng.seed = 112
	traffic.crime.connect(_on_crime)
	for ri in traffic._roads.size():
		var pts: PackedVector3Array = traffic._roads[ri]["pts"]
		for k in pts.size():
			var c := Vector2i(floori(pts[k].x / 10.0), floori(pts[k].z / 10.0))
			if not _cells.has(c):
				_cells[c] = []
			_cells[c].append([ri, k])
	_build_graph()
	var sp: Vector2 = map.police_station
	if is_finite(sp.x):
		_station = Vector3(sp.x, map.height_at(sp.x, sp.y), sp.y)
		var nr := _nearest_road(_station)
		if not nr.is_empty():
			_station_road = nr
			_park_station_cars()
		print("Carabinieri: stazione a (%.0f, %.0f), strada a %.1f m" % [sp.x, sp.y,
				Vector2(nr.get("pos", _station).x - sp.x, nr.get("pos", _station).z - sp.y).length()])


# ---------------------------------------------------------------- reati e stelle

func _on_crime(kind: String, _pos: Vector3) -> void:
	var now := Time.get_ticks_msec() / 1000.0
	if _crime_cd.get(kind, -10.0) > now - 1.0:
		return  # la stessa botta non conta due volte
	_crime_cd[kind] = now
	heat += CRIME_HEAT.get(kind, 20.0)
	if kind.contains("carabinier"):
		heat = maxf(heat, THRESH[2])  # chi tocca un carabiniere ha almeno 2 stelle
	var old := level
	level = 0
	for i in range(5, 0, -1):
		if heat >= THRESH[i]:
			level = i
			break
	unseen = 0.0
	if level > old and old == 0:
		engaged = false
		_spawn_t = 0.0
	game.hud.set_wanted(level, false)


func _clear_wanted(msg: String, col: Color) -> void:
	level = 0
	heat = 0.0
	unseen = 0.0
	engaged = false
	game.hud.set_wanted(0, false)
	if msg != "":
		game.hud.show_big(msg, col)
	for u in _units:
		for p in u["cops"]:
			traffic.remove_ped(p)
		u["cops"] = []
		var car: RigidBody3D = u["car"]
		if is_instance_valid(car):
			car.ai_throttle = 0.0
			car.ai_brake = true
			_set_siren(u, false)


# ---------------------------------------------------------------- ciclo

func _physics_process(delta: float) -> void:
	var focus := _focus()
	# furto di un'auto dei carabinieri
	var cc: Node3D = game.current_car
	if cc and cc.has_meta("carabinieri") and not _stolen.has(cc.get_instance_id()):
		_stolen[cc.get_instance_id()] = true
		for u in _units:
			if u["car"] == cc:
				cc.ai = false
				_units.erase(u)
				break
		_on_crime("furto_auto_carabinieri", cc.global_position)
	if level > 0:
		var seen := false
		for u in _units:
			var car: Node3D = u["car"]
			if is_instance_valid(car) and car.global_position.distance_to(focus) < 70.0 and _los(car.global_position, focus):
				seen = true
				break
			for p in u["cops"]:
				if is_instance_valid(p["node"]) and (p["node"] as Node3D).global_position.distance_to(focus) < 40.0:
					seen = true
		# le stelle lampeggiano solo quando le pattuglie sono in zona e ti hanno perso
		var near := false
		for u in _units:
			if is_instance_valid(u["car"]) and (u["car"] as Node3D).global_position.distance_to(focus) < 150.0:
				near = true
		if seen:
			unseen = 0.0
			engaged = true
		elif near and engaged:
			unseen += delta
		if unseen > 10.0 + level * 5.0:
			_clear_wanted("SEMINATI", Color(0.5, 1.0, 0.5))
		_dist_t -= delta
		if _dist_t <= 0.0:
			_dist_t = 1.0
			_update_distances(focus)
		_spawn_t -= delta
		var want := mini(level, 4)
		if _units.size() < want and _spawn_t <= 0.0:
			_spawn_t = 4.0
			_spawn_unit(focus)
	game.hud.set_wanted(level, unseen > 3.0)
	for i in range(_units.size() - 1, -1, -1):
		var u: Dictionary = _units[i]
		var car: RigidBody3D = u["car"]
		if not is_instance_valid(car):
			_units.remove_at(i)
			continue
		var far := car.global_position.distance_to(focus)
		if (level == 0 and far > 70.0) or far > 400.0:
			_remove_unit(i)
			continue
		# distrutta o incastrata (non si avvicina da 15 s e non ti vede): esce dall'inseguimento,
		# ne arrivera' un'altra; il rottame resta dov'e'
		if level > 0:
			if far < u.get("best", INF) - 3.0:
				u["best"] = far
				u["prog_t"] = 0.0
			else:
				u["prog_t"] = u.get("prog_t", 0.0) + delta
			var hidden: bool = not _los(car.global_position, focus)
			if car.damage.dead or (u["prog_t"] > 15.0 and far > 25.0 and hidden) or (u["prog_t"] > 7.0 and far > 90.0 and hidden):
				for p in u["cops"]:
					traffic.remove_ped(p)
				car.ai = false
				_set_siren(u, false)
				if not car.damage.dead and far > 60.0:
					game.cars.erase(car)
					car.queue_free()
				_units.remove_at(i)
				continue
		if level > 0:
			_drive(u, focus, delta)
		_lights(u, delta, far)


func _focus() -> Vector3:
	if game.current_car:
		return game.current_car.global_position
	return game.player.global_position


func _los(a: Vector3, b: Vector3) -> bool:
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(a + Vector3(0, 1.3, 0), b + Vector3(0, 1.3, 0), 1)
	var ex: Array[RID] = []
	for u in _units:
		if is_instance_valid(u["car"]):
			ex.append((u["car"] as RigidBody3D).get_rid())
	if game.current_car:
		ex.append((game.current_car as RigidBody3D).get_rid())
	q.exclude = ex
	return space.intersect_ray(q).is_empty()


# ---------------------------------------------------------------- strade

func _build_graph() -> void:
	var node_of := {}  # "ri:k" -> id
	var roads: Array = traffic._roads
	for ri in roads.size():
		var pts: PackedVector3Array = roads[ri]["pts"]
		var along: PackedFloat32Array = roads[ri]["along"]
		var last_id := -1
		var last_s := -100.0
		for k in pts.size():
			if k != 0 and k != pts.size() - 1 and along[k] - last_s < 8.0:
				continue
			var id := _npos.size()
			_npos.append(pts[k])
			_adj.append([])
			node_of["%d:%d" % [ri, k]] = id
			var c := Vector2i(floori(pts[k].x / 10.0), floori(pts[k].z / 10.0))
			if not _ncells.has(c):
				_ncells[c] = []
			_ncells[c].append(id)
			if last_id >= 0:
				var w := along[k] - last_s
				_adj[id].append([last_id, w])
				_adj[last_id].append([id, w])
			last_id = id
			last_s = along[k]
	# incroci: nodi di vie diverse a meno di 5 m (copre anche le vie che si attraversano senza finire)
	for id in _npos.size():
		var p := _npos[id]
		var c0 := Vector2i(floori(p.x / 10.0), floori(p.z / 10.0))
		for dx in range(-1, 2):
			for dz in range(-1, 2):
				for j in _ncells.get(c0 + Vector2i(dx, dz), []):
					if j <= id:
						continue
					var d := p.distance_to(_npos[j])
					if d < 5.0:
						var already := false
						for e in _adj[id]:
							if e[0] == j:
								already = true
						if not already:
							_adj[id].append([j, d])
							_adj[j].append([id, d])
	_dist.resize(_npos.size())
	print("Carabinieri: grafo di %d nodi" % _npos.size())


func _nearest_node(p: Vector3) -> int:
	var c0 := Vector2i(floori(p.x / 10.0), floori(p.z / 10.0))
	var best := -1
	var bd := INF
	for ring in [1, 3, 8]:
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				for id in _ncells.get(c0 + Vector2i(dx, dz), []):
					var d := Vector2(_npos[id].x - p.x, _npos[id].z - p.z).length()
					if d < bd:
						bd = d
						best = id
		if best >= 0:
			break
	return best


## Distanze lungo le strade di tutti i nodi dal giocatore (Dijkstra con un heap binario).
func _update_distances(target: Vector3) -> void:
	_dist.fill(INF)
	var src := _nearest_node(target)
	if src < 0:
		return
	_dist[src] = 0.0
	var heap: Array = [[0.0, src]]
	while not heap.is_empty():
		var top: Array = heap[0]
		var last: Array = heap.pop_back()
		if not heap.is_empty():
			heap[0] = last
			var i := 0
			while true:
				var l := i * 2 + 1
				var r := l + 1
				var m := i
				if l < heap.size() and heap[l][0] < heap[m][0]:
					m = l
				if r < heap.size() and heap[r][0] < heap[m][0]:
					m = r
				if m == i:
					break
				var tmp: Array = heap[i]
				heap[i] = heap[m]
				heap[m] = tmp
				i = m
		var du: float = top[0]
		var u: int = top[1]
		if du > _dist[u]:
			continue
		for e in _adj[u]:
			var v: int = e[0]
			var nd: float = du + e[1]
			if nd < _dist[v]:
				_dist[v] = nd
				heap.append([nd, v])
				var i2 := heap.size() - 1
				while i2 > 0:
					var pa := (i2 - 1) / 2
					if heap[pa][0] <= heap[i2][0]:
						break
					var tmp2: Array = heap[pa]
					heap[pa] = heap[i2]
					heap[i2] = tmp2
					i2 = pa


## Prossimo punto lungo il percorso piu' breve: due nodi piu' avanti verso il giocatore.
func _graph_wp(pos: Vector3, target: Vector3) -> Vector3:
	var n := _nearest_node(pos)
	if n < 0 or not is_finite(_dist[n]):
		return _road_wp(pos, target)
	var cur := n
	var prev := -1
	for hop in 2:
		var best := -1
		var bv: float = _dist[cur] + 0.01  # anche a pari distanza (nodi doppi agli incroci)
		for e in _adj[cur]:
			if e[0] != prev and _dist[e[0]] < bv:
				bv = _dist[e[0]]
				best = e[0]
		if best < 0:
			break
		prev = cur
		cur = best
	if cur == n:
		return target  # gia' sul nodo piu' vicino al giocatore
	return _npos[cur]

func _nearest_road(p: Vector3) -> Dictionary:
	var c0 := Vector2i(floori(p.x / 10.0), floori(p.z / 10.0))
	var best := {}
	var bd := INF
	for ring in [1, 3, 8]:
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				for it in _cells.get(c0 + Vector2i(dx, dz), []):
					var q: Vector3 = traffic._roads[it[0]]["pts"][it[1]]
					var d := Vector2(q.x - p.x, q.z - p.z).length()
					if d < bd:
						bd = d
						best = {"ri": it[0], "k": it[1], "pos": q}
		if not best.is_empty():
			break
	if best.is_empty():
		return best
	var pts: PackedVector3Array = traffic._roads[best["ri"]]["pts"]
	var k: int = best["k"]
	best["dir"] = (pts[mini(k + 1, pts.size() - 1)] - pts[maxi(k - 1, 0)]).normalized()
	return best


## Prossimo punto da raggiungere seguendo le strade: avanti di ~14 m nella direzione (o nella via
## collegata, all'incrocio) che avvicina di piu' al bersaglio.
func _road_wp(pos: Vector3, target: Vector3) -> Vector3:
	var nr := _nearest_road(pos)
	if nr.is_empty():
		return target
	var r: Dictionary = traffic._roads[nr["ri"]]
	var s: float = r["along"][nr["k"]]
	var best := target
	var bd := INF
	for dir in [1, -1]:
		var s2: float = s + dir * 14.0
		var cands: Array = []
		if s2 >= 0.0 and s2 <= r["len"]:
			cands.append(traffic._sample(r["pts"], r["along"], s2)[0])
		else:
			var end := 1 if dir > 0 else 0
			cands.append(r["pts"][r["pts"].size() - 1 if end == 1 else 0])
			for link in traffic._links.get("%d:%d" % [nr["ri"], end], []):
				var r2: Dictionary = traffic._roads[link[0]]
				var sa: float = r2["along"][link[1]]
				for d2 in [10.0, -10.0]:
					cands.append(traffic._sample(r2["pts"], r2["along"], clampf(sa + d2, 0.0, r2["len"]))[0])
		for cnd: Vector3 in cands:
			var sc := cnd.distance_to(target)
			if sc < bd:
				bd = sc
				best = cnd
	return best


# ---------------------------------------------------------------- pattuglie

func _make_car(model: String) -> RigidBody3D:
	var car := Car.new()
	car.model = model
	car.paint = BLUE
	car.metallic = true
	car.set_meta("carabinieri", true)
	return car


## Livrea: banda rossa sulle fiancate, scritta CARABINIERI, barra con i lampeggianti blu.
func _livery(car: RigidBody3D) -> Dictionary:
	var lay: Dictionary = CarModel.layout(car.model)
	var hw: float = lay["W"] * 0.5
	var red := StandardMaterial3D.new()
	red.albedo_color = Color(0.72, 0.06, 0.06)
	red.metallic = 0.4
	red.roughness = 0.35
	for sx in [-1.0, 1.0]:
		var stripe := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.01, 0.07, lay["L"] * 0.78)
		bm.material = red
		stripe.mesh = bm
		stripe.position = Vector3(sx * (hw + 0.012), 0.47, -0.05)
		car.add_child(stripe)
		var lb := Label3D.new()
		lb.text = "CARABINIERI"
		lb.font_size = 64
		lb.pixel_size = 0.0042
		lb.modulate = Color(0.97, 0.97, 0.97)
		lb.outline_size = 0
		lb.position = Vector3(sx * (hw + 0.02), 0.66, -0.15)
		lb.rotation.y = PI * 0.5 * sx
		car.add_child(lb)
	# barra luci sul tetto
	var roof: float = lay["roof"]
	var cz: float = (lay["cab_from"] + lay["cab_to"]) * 0.5
	var bar := MeshInstance3D.new()
	var bb := BoxMesh.new()
	bb.size = Vector3(1.05, 0.08, 0.24)
	var bmat := StandardMaterial3D.new()
	bmat.albedo_color = Color(0.12, 0.12, 0.13)
	bb.material = bmat
	bar.mesh = bb
	bar.position = Vector3(0, roof + 0.05, cz)
	car.add_child(bar)
	var lamps: Array = []
	for sx in [-1.0, 1.0]:
		var lamp := MeshInstance3D.new()
		var lbm := BoxMesh.new()
		lbm.size = Vector3(0.42, 0.10, 0.20)
		var lm := StandardMaterial3D.new()
		lm.albedo_color = Color(0.15, 0.3, 0.95)
		lm.emission_enabled = true
		lm.emission = Color(0.2, 0.4, 1.0)
		lm.emission_energy_multiplier = 0.0
		lbm.material = lm
		lamp.mesh = lbm
		lamp.position = Vector3(sx * 0.26, roof + 0.12, cz)
		car.add_child(lamp)
		lamps.append(lm)
	var light := OmniLight3D.new()
	light.light_color = Color(0.25, 0.45, 1.0)
	light.omni_range = 9.0
	light.light_energy = 0.0
	light.position = Vector3(0, roof + 0.5, cz)
	car.add_child(light)
	return {"lamps": lamps, "light": light}


func _park_station_cars() -> void:
	var p: Vector3 = _station_road["pos"]
	var d: Vector3 = _station_road["dir"]
	d.y = 0.0
	d = d.normalized()
	var right := Vector3(-d.z, 0, d.x)
	# lato della strada verso la stazione
	if right.dot(_station - p) < 0.0:
		right = -right
	var w := 2.0
	for i in 2:
		var car := _make_car("berlina" if i == 0 else "utilitaria")
		game.add_child(car)
		var pos := p + right * w + d * (i * 6.0 - 3.0) + Vector3(0, 0.5, 0)
		car.global_transform = Transform3D(Basis.looking_at(-d, Vector3.UP), pos)
		car.reset_physics_interpolation()
		_livery(car)
		game.cars.append(car)
		game._hook_damage(car)


func _spawn_unit(focus: Vector3) -> void:
	var at := {}
	# la prima pattuglia esce dalla stazione (se non e' troppo lontana)
	if _units.is_empty() and not _station_road.is_empty() and _station.distance_to(focus) < 900.0:
		at = _station_road
	else:
		for tries in 40:
			var ri: int = _rng.randi() % traffic._roads.size()
			var r: Dictionary = traffic._roads[ri]
			var smp: Array = traffic._sample(r["pts"], r["along"], _rng.randf() * r["len"])
			var q: Vector3 = smp[0]
			var dd := q.distance_to(focus)
			if dd > 90.0 and dd < 190.0 and not _los(q, focus):
				at = {"pos": q, "dir": smp[1]}
				break
	if at.is_empty():
		return
	var d: Vector3 = at["dir"]
	d.y = 0.0
	d = d.normalized()
	var to_f: Vector3 = focus - at["pos"]
	if d.dot(to_f) < 0.0:
		d = -d
	var car := _make_car("berlina" if _rng.randf() < 0.7 else "station")
	car.ai = true
	game.add_child(car)
	car.global_transform = Transform3D(Basis.looking_at(-d, Vector3.UP), at["pos"] + Vector3(0, 0.6, 0))
	car.reset_physics_interpolation()
	car.damage.skip()
	var lv := _livery(car)
	game.cars.append(car)
	game._hook_damage(car)
	var u := {"car": car, "cops": [], "out": false, "stuck": 0.0, "rev": 0.0, "wp": at["pos"], "wp_t": 0.0,
		"lamps": lv["lamps"], "light": lv["light"], "blink": 0.0, "siren": null, "siren_on": false}
	car.damage.hurt.connect(func(_a: float) -> void:
		if game.current_car and game.current_car != car and (game.current_car as Node3D).global_position.distance_to(car.global_position) < 8.0:
			_on_crime("danni_carabinieri", car.global_position))
	_units.append(u)
	_set_siren(u, true)


func _remove_unit(i: int) -> void:
	var u: Dictionary = _units[i]
	for p in u["cops"]:
		traffic.remove_ped(p)
	var car: RigidBody3D = u["car"]
	if is_instance_valid(car) and car != game.current_car:
		game.cars.erase(car)
		car.queue_free()
	_units.remove_at(i)


func _drive(u: Dictionary, target: Vector3, delta: float) -> void:
	var car: RigidBody3D = u["car"]
	if car.damage.dead or car == game.current_car:
		car.ai_throttle = 0.0
		return
	car.ai_brake = false
	var pos := car.global_position
	var dist := pos.distance_to(target)
	u["wp_t"] -= delta
	if u["wp_t"] <= 0.0:
		u["wp_t"] = 0.25
		var n := _nearest_node(pos)
		u["left"] = _dist[n] if n >= 0 and is_finite(_dist[n]) else INF  # strada che resta da fare
		if dist < 45.0 and _los(pos, target):
			u["wp"] = target
		else:
			u["wp"] = _graph_wp(pos, target)
	var wp: Vector3 = u["wp"]
	var local := car.global_transform.affine_inverse() * wp
	var ang := atan2(local.x, local.z)
	var spd: float = car.forward_speed()
	var throttle := 1.0
	var steer := clampf(ang * 1.8, -1.0, 1.0)
	if absf(ang) > 1.9:
		# bersaglio alle spalle: manovra in retromarcia, piano, sterzando al contrario
		throttle = -1.0 if spd > -3.5 else 0.0
		steer = -signf(ang)
	else:
		# velocita' massima che dipende dalla curva: ~60 km/h in rettilineo, a passo d'uomo nelle svolte
		var cap := lerpf(17.0 + level * 1.5, 5.0, clampf(absf(ang) / 0.9, 0.0, 1.0))
		if spd > cap + 2.0:
			throttle = -0.7
		elif spd > cap:
			throttle = 0.0
	# ostacoli davanti (traffico, auto ferme, altre pattuglie): scarta di lato e frena
	var obst: Array = []
	for tc in traffic._cars:
		obst.append(tc["node"])
	for oc in game.cars:
		if oc != car and oc != game.current_car:
			obst.append(oc)
	for ob: Node3D in obst:
		if not is_instance_valid(ob):
			continue
		var lo := car.global_transform.affine_inverse() * ob.global_position
		if lo.z > 1.0 and lo.z < 22.0 and absf(lo.x) < 2.4 and absf(lo.y) < 3.0:
			var k := 1.0 - lo.z / 22.0
			steer = clampf(steer - signf(lo.x if absf(lo.x) > 0.05 else 1.0) * 0.8 * k, -1.0, 1.0)
			if absf(lo.x) < 1.6:
				var safe := maxf((lo.z - 6.0) * 1.1, 0.0)
				if spd > safe + 1.0:
					throttle = -1.0 if spd > 1.0 else throttle
	var player_slow: bool = game.current_car == null or absf(game.current_car.forward_speed()) < 3.0
	# a fine strada (il giocatore e' tra le case, nei cortili...): si ferma e si prosegue a piedi
	var road_end: bool = u.get("left", INF) < 12.0 and dist < 70.0 and not _los(pos, target)
	if (dist < 9.0 or road_end) and player_slow:
		throttle = -1.0 if spd > 1.0 else 0.0
		car.ai_brake = spd < 1.0
	# incastrata: un po' di retromarcia
	if throttle > 0.5 and absf(spd) < 0.8:
		u["stuck"] += delta
	else:
		u["stuck"] = 0.0
	if u["stuck"] > 1.6:
		u["rev"] = 1.4
		u["stuck"] = 0.0
	if u["rev"] > 0.0:
		u["rev"] -= delta
		throttle = -1.0 if spd > -3.5 else 0.0
		steer = -steer
	car.ai_throttle = throttle
	car.ai_steer = steer
	# scendono a piedi quando sono vicini e fermi
	if not u["out"] and (dist < 15.0 or road_end) and absf(spd) < 2.5 and player_slow:
		u["out"] = true
		var right := car.global_basis.x
		for sx in [-1.0, 1.0]:
			var cop: Dictionary = traffic.spawn_cop(pos + right * sx * 1.6 + Vector3(0, 0.2, 0), _cop_brain)
			u["cops"].append(cop)
	# se ti allontani risalgono (spariscono) e la pattuglia riparte
	if u["out"] and dist > 80.0:
		for p in u["cops"]:
			traffic.remove_ped(p)
		u["cops"] = []
		u["out"] = false


## Carabiniere a piedi: corre verso di te; se ti tiene per 1.2 s sei arrestato.
func _cop_brain(p: Dictionary, delta: float) -> void:
	if level == 0:
		traffic.run_ped(p, (p["node"] as Node3D).global_position, 0.0, delta)
		return
	var target := _focus()
	var in_car: bool = game.current_car != null
	traffic.run_ped(p, target, 5.4, delta)
	var d := (p["node"] as Node3D).global_position.distance_to(target)
	var reach := 2.8 if in_car else 1.5
	var slow: bool = not in_car or absf(game.current_car.forward_speed()) < 1.5
	if d < reach and slow:
		p["arrest"] = p.get("arrest", 0.0) + delta
		# da 3 stelle in su prima ti colpiscono col manganello, poi ti ammanettano
		if level >= 3 and not in_car:
			p["beat"] = p.get("beat", 0.0) - delta
			if p["beat"] <= 0.0:
				p["beat"] = 0.8
				(p["arms"][0] as Node3D).rotation.x = -2.4
				var away: Vector3 = (game.player.global_position - (p["node"] as Node3D).global_position).normalized()
				game.player.hurt(9.0, away * 2.5)
		var need := 1.2 if level < 3 else 2.6
		if p["arrest"] > (1.6 if in_car else need) and not game.player.dead:
			_bust()
	else:
		p["arrest"] = maxf(0.0, p.get("arrest", 0.0) - delta)


func _bust() -> void:
	if game.current_car:
		game._exit_car()
	_clear_wanted("ARRESTATO", Color(1.0, 0.3, 0.25))
	# ricompari davanti alla stazione
	var spot: Vector3 = _station_road.get("pos", map.spawn_point) if not _station_road.is_empty() else map.spawn_point
	if is_finite(_station.x):
		spot = spot.lerp(_station, 0.35)
		spot.y = map.height_at(spot.x, spot.z)
	game.player.global_position = spot + Vector3(0, 0.6, 0)
	game.player.velocity = Vector3.ZERO
	game.player.reset_physics_interpolation()
	for i in range(_units.size() - 1, -1, -1):
		_remove_unit(i)


# ---------------------------------------------------------------- lampeggianti e sirena

func _lights(u: Dictionary, delta: float, dist: float) -> void:
	var on: bool = level > 0 and not (u["car"] as Node3D).get("damage").dead
	u["blink"] += delta
	var phase := fmod(u["blink"], 0.5) < 0.25
	var lamps: Array = u["lamps"]
	(lamps[0] as StandardMaterial3D).emission_energy_multiplier = 4.0 if on and phase else 0.0
	(lamps[1] as StandardMaterial3D).emission_energy_multiplier = 4.0 if on and not phase else 0.0
	(u["light"] as OmniLight3D).light_energy = (2.5 if on and fmod(u["blink"], 0.25) < 0.12 else 0.0)
	_set_siren(u, on and dist < SIREN_RANGE)
	if u["siren_on"] and u["siren"]:
		_fill_siren(u)


func _set_siren(u: Dictionary, on: bool) -> void:
	if on == u["siren_on"]:
		return
	u["siren_on"] = on
	if on and u["siren"] == null:
		var gen := AudioStreamGenerator.new()
		gen.mix_rate = 22050.0
		gen.buffer_length = 0.25
		var ap := AudioStreamPlayer3D.new()
		ap.stream = gen
		ap.unit_size = 14.0
		ap.max_db = 2.0
		(u["car"] as Node3D).add_child(ap)
		ap.play()
		u["siren"] = ap
		u["siren_t"] = 0.0
		u["siren_ph"] = 0.0
	if u["siren"]:
		var ap2: AudioStreamPlayer3D = u["siren"]
		if on and not ap2.playing:
			ap2.play()
		elif not on:
			ap2.stop()


## Sirena bitonale all'italiana (due note alternate ogni 0.6 s), generata al volo.
func _fill_siren(u: Dictionary) -> void:
	var ap: AudioStreamPlayer3D = u["siren"]
	var pb = ap.get_stream_playback()
	if pb == null:
		return
	var n: int = pb.get_frames_available()
	if n <= 0:
		return
	var buf := PackedVector2Array()
	buf.resize(n)
	var t: float = u["siren_t"]
	var ph: float = u["siren_ph"]
	var dt := 1.0 / 22050.0
	for i in n:
		var f := 590.0 if fmod(t, 1.2) < 0.6 else 440.0
		ph = fmod(ph + f * dt, 1.0)
		var s := sin(ph * TAU) * 0.55 + sin(ph * TAU * 3.0) * 0.15
		buf[i] = Vector2(s, s) * 0.35
		t += dt
	u["siren_t"] = fmod(t, 1.2)
	u["siren_ph"] = ph
	pb.push_buffer(buf)
