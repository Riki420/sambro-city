extends Node3D
## Scena principale: crea mondo, giocatore, auto, telecamera e HUD.

const MapBuilder := preload("res://scripts/map_builder.gd")
const Player := preload("res://scripts/player.gd")
const Car := preload("res://scripts/car.gd")
const CameraRig := preload("res://scripts/camera_rig.gd")
const Hud := preload("res://scripts/hud.gd")

const MAP_DATA := "res://data/osm_raw.json"
const PARKED_CARS := 40
const ENTER_DISTANCE := 3.5

var map: Node3D
var player: CharacterBody3D
var cam: Node3D
var hud: CanvasLayer
var cars: Array = []
var current_car: VehicleBody3D = null
var _rng := RandomNumberGenerator.new()
var _street_timer := 0.0
var traffic: Node3D
var police: Node3D
var audio: Node3D
var radio: Node


## Avanzamento del caricamento (0..1, descrizione) e fine: li ascolta il menu (scripts/menu.gd).
signal loading(frac: float, label: String)
signal world_ready

## false = rigenera sempre il mondo senza usare (ne' scrivere) la cache.
var use_cache := true
var playing := false
var sun: DirectionalLight3D
var _stats_t := 0.0
var _flags := ""


func _ready() -> void:
	_rng.seed = 42
	_setup_input()
	_setup_environment()
	await _load_world()

	await _phase(0.92, "Arriva il protagonista")
	hud = Hud.new()  # subito: traffico e Carabinieri lo usano gia' mentre il resto si prepara
	add_child(hud)
	player = Player.new()
	player.name = "Giocatore"
	add_child(player)
	player.global_position = map.spawn_point + Vector3(0, 0.5, 0)

	cam = CameraRig.new()
	cam.name = "Telecamera"
	add_child(cam)
	cam.height_func = map.height_at
	cam.set_target(player, false)
	player.reset_physics_interpolation()
	player.camera_rig = cam
	player.hurt_taken.connect(func(a: float) -> void: hud.hurt_flash(a))
	player.died.connect(_on_player_died)
	# primo fotogramma con la telecamera: il browser compila gli shader (sul web anche 15-20 s)
	await _phase(0.93, "Preparo la grafica, solo un attimo")

	await _phase(0.94, "Parcheggio le auto")
	_spawn_cars()
	# traffico e pedoni attorno al giocatore (scripts/traffic.gd)
	await _phase(0.96, "Traffico, pedoni e Carabinieri")
	traffic = load("res://scripts/traffic.gd").new()
	add_child(traffic)
	traffic.setup(self)
	# Carabinieri e ricercato (scripts/police.gd); la stazione e' quella reale di Via Roma
	police = load("res://scripts/police.gd").new()
	add_child(police)
	police.setup(self)
	# suoni d'ambiente, motori ed effetti (scripts/audio.gd, sintetizzati da sound_bank.gd)
	await _phase(0.98, "Accendo la radio")
	audio = load("res://scripts/audio.gd").new()
	add_child(audio)
	audio.setup(self)
	# autoradio: brani MP3/OGG/WAV dalla cartella "radio" (scripts/radio.gd)
	radio = load("res://scripts/radio.gd").new()
	add_child(radio)
	radio.setup(self)

	await _phase(0.99, "Ultimi ritocchi")
	await _phase(1.0, "")
	print("Mappa: %d edifici, %d strade carrabili, %d auto" % [map.building_count, map.drive_roads.size(), cars.size()])
	loading.emit(1.0, "")
	playing = true
	_apply_debug_flags()
	world_ready.emit()
	if get_parent() == get_tree().root and get_tree().current_scene == self:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED  # avviato senza menu (F6 sulla scena)


var _t_phase := 0
var _phase_label := ""


## Prove di prestazioni nel browser: index.html?stats, poi a gioco avviato si cambia
## location.hash (es. #noshadow,notrees,nograss,nosmall,nofar,nonear,noterrain,nobuild,lowres,nofog).
func _apply_debug_flags() -> void:
	if not OS.has_feature("web"):
		return
	var f := str(JavaScriptBridge.eval("location.search + location.hash"))
	if f == _flags:
		return
	_flags = f
	print("Prove: ", _flags)
	var on := func(k: String) -> bool: return k in _flags
	sun.shadow_enabled = not on.call("noshadow")
	get_viewport().scaling_3d_scale = 0.5 if on.call("lowres") else 1.0
	(get_node("WorldEnvironment") as WorldEnvironment).environment.fog_enabled = not on.call("nofog")
	for c in map.get_children():
		var n := String(c.name)
		if not c is Node3D:
			continue
		var hide := false
		if n.begins_with("AlberiLontani"):
			hide = on.call("notrees") or on.call("nofar")
		elif n.begins_with("Alberi"):
			hide = on.call("notrees") or on.call("nonear")
		elif n == "Erba":
			hide = on.call("nograss")
		elif n.begins_with("Terreno_") or n == "MontagneLontane":
			hide = on.call("noterrain")
		elif n.begins_with("Edifici") or n.begins_with("Case") or n.begins_with("Muri") or n.begins_with("Tetti"):
			hide = on.call("nobuild")
		c.visible = not hide
	_show_small(map, not on.call("nosmall"))
	for sys in [traffic, police]:
		if sys:
			sys.process_mode = Node.PROCESS_MODE_DISABLED if on.call("noai") else Node.PROCESS_MODE_INHERIT
	for c in cars:
		if is_instance_valid(c) and c != current_car:
			c.process_mode = Node.PROCESS_MODE_DISABLED if on.call("nocars") else Node.PROCESS_MODE_INHERIT


func _show_small(n: Node, vis: bool) -> void:
	for c in n.get_children():
		if c is GeometryInstance3D and c.visibility_range_end > 0.0 and c.visibility_range_end <= 300.0 and not c is MultiMeshInstance3D:
			c.visible = vis
		_show_small(c, vis)


func _phase(frac: float, label: String) -> void:
	var now := Time.get_ticks_msec()
	if _phase_label != "":
		print("  %-34s %6d ms" % [_phase_label, now - _t_phase])
	_t_phase = now
	_phase_label = label
	loading.emit(frac, label)
	await get_tree().process_frame
	if label != "":
		print("    (fotogramma: %d ms)" % (Time.get_ticks_msec() - now))
	_t_phase = Time.get_ticks_msec()


## Mondo: dalla cache se c'e' (pochi secondi), altrimenti generato da capo e poi salvato.
func _load_world() -> void:
	var key := ""
	if use_cache:
		await _phase(0.0, "Cerco la mappa salvata")
		key = MapBuilder.cache_key(MAP_DATA)
		if MapBuilder.has_cache(key):
			await _phase(0.05, "Carico la mappa salvata")
			map = MapBuilder.load_cache(key)
	if map:
		map.name = "Mappa"
		add_child(map)
		await _phase(0.85, "Faccio crescere l'erba")
		map.add_grass()
		return
	map = MapBuilder.new()
	map.name = "Mappa"
	add_child(map)
	map.progress.connect(func(f: float, l: String) -> void: loading.emit(f * 0.85, l))
	await map.build(MAP_DATA)
	if use_cache:
		await _phase(0.86, "Salvo la mappa per la prossima volta")
		map.save_cache(key)


# ------------------------------------------------------------------ input

func _setup_input() -> void:
	var binds := {
		"move_forward": [KEY_W, KEY_UP],
		"move_back": [KEY_S, KEY_DOWN],
		"move_left": [KEY_A, KEY_LEFT],
		"move_right": [KEY_D, KEY_RIGHT],
		"jump": [KEY_SPACE],
		"sprint": [KEY_SHIFT],
		"interact": [KEY_E, KEY_F],
		"reset_car": [KEY_R],
		"attack": [KEY_Q],
	}
	for action in binds:
		if not InputMap.has_action(action):
			InputMap.add_action(action)
		for key in binds[action]:
			var ev := InputEventKey.new()
			ev.physical_keycode = key
			InputMap.action_add_event(action, ev)
	var mb := InputEventMouseButton.new()
	mb.button_index = MOUSE_BUTTON_LEFT
	InputMap.action_add_event("attack", mb)


func _unhandled_input(event: InputEvent) -> void:
	if not playing:
		return
	if event.is_action_pressed("interact"):
		if current_car:
			_exit_car()
		else:
			_try_enter_car()
	elif current_car and event is InputEventKey and event.is_action_pressed("attack"):
		radio.step(1)  # in auto Q cambia stazione
	elif current_car and event is InputEventMouseButton and event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		radio.step(-1 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1)
	elif event.is_action_pressed("attack") and current_car == null and (event is InputEventKey or Input.mouse_mode == Input.MOUSE_MODE_CAPTURED):
		if player.punch():
			traffic.punch(player.global_position, player.facing())
	elif event.is_action_pressed("reset_car") and current_car:
		current_car.reset_upright()
	elif event.is_action_pressed("ui_cancel"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event is InputEventMouseButton and event.pressed:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


# ------------------------------------------------------------------ ambiente

func _setup_environment() -> void:
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.26, 0.46, 0.78)
	sky_mat.sky_horizon_color = Color(0.70, 0.78, 0.86)
	sky_mat.ground_horizon_color = Color(0.70, 0.78, 0.86)
	sky_mat.ground_bottom_color = Color(0.30, 0.35, 0.30)
	var sky := Sky.new()
	sky.sky_material = sky_mat

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.9
	env.ambient_light_color = Color(0.80, 0.80, 0.76)
	env.ambient_light_sky_contribution = 0.55
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.fog_enabled = true
	env.fog_light_color = Color(0.66, 0.74, 0.84)
	env.fog_density = 0.00035
	env.ssao_enabled = true

	var we := WorldEnvironment.new()
	we.name = "WorldEnvironment"
	we.environment = env
	add_child(we)

	sun = DirectionalLight3D.new()
	sun.name = "Sole"
	sun.rotation_degrees = Vector3(-48, -35, 0)
	sun.light_energy = 1.1
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 220.0
	sun.directional_shadow_blend_splits = true
	sun.shadow_normal_bias = 1.5
	if OS.has_feature("web"):
		# nel browser (WebGL) ogni fascia d'ombra ridisegna la scena: due fasce e distanza piu' corta
		sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
		sun.directional_shadow_max_distance = 120.0
	add_child(sun)


# ------------------------------------------------------------------ auto

func _spawn_cars() -> void:
	var roads: Array = map.drive_roads.filter(func(r): return r["type"] != "service")
	if roads.is_empty():
		roads = map.drive_roads
	if roads.is_empty():
		return

	# Una macchina subito vicino al giocatore.
	var near := _nearest_road_point(map.spawn_point, roads)
	if not near.is_empty():
		_place_car(near["pts"], near["i"], near["w"], true)

	var tries := 0
	while cars.size() < PARKED_CARS and tries < PARKED_CARS * 20:
		tries += 1
		var r: Dictionary = roads[_rng.randi() % roads.size()]
		var pts: PackedVector3Array = r["points"]
		if pts.size() < 5:
			continue
		_place_car(pts, 2 + _rng.randi() % (pts.size() - 4), r["width"], false)


## Parcheggia un'auto sul lato destro della strada, nel punto i della polilinea (fitta, con quota).
func _place_car(pts: PackedVector3Array, i: int, width: float, force: bool) -> void:
	var dir := pts[i + 1] - pts[i - 1]
	if Vector2(dir.x, dir.z).length() < 0.5:
		return
	dir = dir.normalized()
	if _rng.randf() < 0.5:
		dir = -dir
	var right := dir.cross(Vector3.UP).normalized()
	var offset := maxf(0.0, width * 0.5 - 1.2)
	var pos := pts[i] + right * offset + Vector3(0, 0.5, 0)
	# niente auto dentro (o attaccate a) una casa: controlla l'ingombro dell'auto
	for probe in [Vector3.ZERO, dir * 2.2, -dir * 2.2, right * 1.1, -right * 1.1]:
		var q: Vector3 = pos + probe
		if map.building_at(Vector2(q.x, q.z)):
			return
	if not force:
		for c in cars:
			if c.global_position.distance_to(pos) < 10.0:
				return
		if pos.distance_to(map.spawn_point) < 6.0 or map.near_junction(Vector2(pos.x, pos.z)):
			return
	var car := Car.new()
	car.randomize_look(_rng)
	add_child(car)
	_hook_damage(car)
	car.global_transform = Transform3D(Basis.looking_at(-dir, Vector3.UP), pos)
	car.reset_physics_interpolation()
	cars.append(car)


## Collega i danni di un'auto: esplosione -> pedoni e auto vicine; il giocatore viene sbalzato fuori.
func _hook_damage(car: RigidBody3D) -> void:
	var dmg = car.get("damage")
	if dmg == null:
		return
	dmg.on_explode = func(pos: Vector3) -> void:
		if traffic:
			traffic.explosion(pos, car)
	dmg.exploded.connect(_on_car_exploded)
	# chi e' al volante prende una parte delle botte
	dmg.hurt.connect(func(a: float) -> void:
		if car == current_car:
			player.hurt(a * 0.05)
			if player.dead:
				_exit_car())


## Ricovero: il personaggio cade, la scritta, poi ricompare al Poliambulatorio di Via Resistenza
## (stelle azzerate, salute piena).
func _on_player_died() -> void:
	if current_car:
		_exit_car()
	hud.show_big("RICOVERATO", Color(1.0, 0.35, 0.3))
	if police:
		police._clear_wanted("", Color.WHITE)
	await get_tree().create_timer(3.5).timeout
	var mp: Vector2 = map.medical_point
	var spot: Vector3 = map.spawn_point
	if is_finite(mp.x):
		spot = Vector3(mp.x, map.height_at(mp.x, mp.y), mp.y)
		# davanti all'ingresso: verso la strada piu' vicina
		var nr: Dictionary = police._nearest_road(spot) if police else {}
		if not nr.is_empty():
			spot = spot.lerp(nr["pos"], 0.6)
			spot.y = maxf(map.height_at(spot.x, spot.z), (nr["pos"] as Vector3).y)
	player.revive()
	player.global_position = spot + Vector3(0, 0.6, 0)
	player.velocity = Vector3.ZERO
	player.reset_physics_interpolation()


func _on_car_exploded(car: RigidBody3D) -> void:
	if car == current_car:
		_exit_car()
		player.velocity = (player.global_position - car.global_position).normalized() * 8.0 + Vector3(0, 6, 0)


func _nearest_road_point(p: Vector3, roads: Array) -> Dictionary:
	var best := INF
	var out := {}
	for r in roads:
		var pts: PackedVector3Array = r["points"]
		for i in range(1, pts.size() - 1):
			var d := pts[i].distance_to(p)
			if d < best and d > 7.0:
				best = d
				out = {"pts": pts, "i": i, "w": r["width"]}
	return out

func _closest_car() -> VehicleBody3D:
	var best: VehicleBody3D = null
	var best_d := ENTER_DISTANCE
	for c in cars:
		var d: float = c.global_position.distance_to(player.global_position)
		if d < best_d:
			best_d = d
			best = c
	return best


func _try_enter_car() -> void:
	if player.dead:
		return
	var car := _closest_car()
	if car == null:
		return
	current_car = car
	car.driven = true
	player.visible = false
	player.process_mode = Node.PROCESS_MODE_DISABLED
	player.collision_layer = 0
	player.collision_mask = 0
	cam.set_target(car, true)
	radio.enter_car()
	audio.set_in_car(true)


func _exit_car() -> void:
	var car := current_car
	radio.exit_car()
	audio.set_in_car(false)
	current_car = null
	car.driven = false
	# esce dal lato del guidatore (sinistra), o dall'altro lato se bloccato
	var exit_pos := car.global_position + car.global_basis.x * 1.8
	exit_pos.y = maxf(car.global_position.y, 0.0) + 0.3
	player.global_position = exit_pos
	player.velocity = Vector3.ZERO
	player.reset_physics_interpolation()
	player.collision_layer = 1
	player.collision_mask = 1 | player.PED_LAYER
	player.process_mode = Node.PROCESS_MODE_INHERIT
	player.visible = true
	cam.set_target(player, false)


func _process(delta: float) -> void:
	if not playing:
		return
	if "stats" in _flags:
		_stats_t -= delta
		if _stats_t <= 0.0:
			_stats_t = 2.0
			_apply_debug_flags()
			print("script %.1f ms  fisica %.1f ms  nav %.1f ms" % [Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
				Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0,
				Performance.get_monitor(Performance.TIME_NAVIGATION_PROCESS) * 1000.0])
			print("FPS %d  draw %d  primitivi %d  oggetti %d" % [Engine.get_frames_per_second(),
				RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
				RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME),
				RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME)])
	_street_timer -= delta
	if _street_timer <= 0.0:
		_street_timer = 0.25
		var who: Node3D = current_car if current_car else player
		hud.set_street(map.street_name_at(who.global_position))
	hud.set_health(player.health / player.MAX_HEALTH)
	if current_car:
		hud.set_speed(absf(current_car.forward_speed()) * 3.6)
		var dmg = current_car.damage
		hud.set_damage(dmg.damage_ratio() if dmg else -1.0)
		if dmg and dmg.health < 200.0 and not dmg.dead:
			hud.set_hint("L'auto va a fuoco! Scendi (E)")
		else:
			hud.set_hint("")
	else:
		hud.set_speed(-1.0)
		hud.set_damage(-1.0)
		hud.set_hint("Premi E per salire in auto" if _closest_car() else "")
