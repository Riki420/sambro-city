extends Node3D
## Audio del gioco: suoni sintetizzati da sound_bank.gd, ascoltati dalla telecamera.
##
## Canali (bus): Ambiente, Effetti, Motori, Radio (pronto per la radio in auto, ancora vuoto).
##
## - Fondo d'ambiente: due tappeti non posizionali che si mescolano secondo dove sei: "vento" (foglie e
##   vento, forte nei boschi e nei prati) e "paese" (brusio lontano, forte in centro).
## - Uccelli: cinguettii 3D che partono da alberi/arbusti attorno alla telecamera, piu' frequenti in
##   campagna che in paese.
## - Campane: dal campanile vero della chiesa, ogni ~2 minuti (e poco dopo l'avvio).
## - Motori: ogni auto in moto vicina ha il suo motore 3D; il tono sale con la velocita'.
## - Effetti 3D: pugni, investimenti, urti tra auto (piu' forti se la botta e' forte), esplosioni,
##   clacson del traffico bloccato, passi del giocatore.
## Tutti i suoni 3D si attenuano con la distanza: piu' sei vicino alla fonte, piu' li senti.

const Bank := preload("res://scripts/sound_bank.gd")

static var instance: Node3D

const POOL := 14
const MAX_ENGINES := 8

var game: Node3D
var map: Node3D
var _beds := {}
var _pool: Array = []
var _pool_i := 0
var _bird_t := 2.0
var _bell_t := 12.0
var _bell_strokes := 0
var _bell_gap := 0.0
var _bell: AudioStreamPlayer3D
var _env_t := 0.0
var _town_mix := 0.0
var _engines := {}  # instance_id -> AudioStreamPlayer3D
var _step_acc := 0.0
var _rng := RandomNumberGenerator.new()


func setup(game_node: Node3D) -> void:
	name = "Audio"
	instance = self
	game = game_node
	map = game.map
	_rng.seed = 77
	_make_buses()
	Bank.names()  # sintetizza tutto adesso (non al primo suono)
	for bed in ["vento", "paese"]:
		var ap := AudioStreamPlayer.new()
		ap.stream = Bank.get_sound(bed)
		ap.bus = "Ambiente"
		ap.volume_db = -60.0
		add_child(ap)
		ap.play()
		_beds[bed] = ap
	for i in POOL:
		var p := AudioStreamPlayer3D.new()
		p.bus = "Effetti"
		p.unit_size = 6.0
		p.max_distance = 220.0
		p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		add_child(p)
		_pool.append(p)
	if is_finite(map.bell_tower.x):
		_bell = AudioStreamPlayer3D.new()
		_bell.stream = Bank.get_sound("campana")
		_bell.bus = "Ambiente"
		_bell.unit_size = 40.0
		_bell.max_db = 4.0
		_bell.max_distance = 1500.0
		add_child(_bell)
		_bell.global_position = map.bell_tower


## Dentro l'auto i suoni esterni arrivano attutiti (filtro passa-basso su ambiente ed effetti).
func set_in_car(inside: bool) -> void:
	for b in ["Ambiente", "Effetti"]:
		var idx := AudioServer.get_bus_index(b)
		if idx >= 0 and AudioServer.get_bus_effect_count(idx) > 0:
			AudioServer.set_bus_effect_enabled(idx, 0, inside)


func _make_buses() -> void:
	for b in ["Ambiente", "Effetti", "Motori", "Radio"]:
		if AudioServer.get_bus_index(b) == -1:
			AudioServer.add_bus()
			var idx := AudioServer.bus_count - 1
			AudioServer.set_bus_name(idx, b)
			AudioServer.set_bus_send(idx, "Master")
	for b in ["Ambiente", "Effetti"]:
		var idx := AudioServer.get_bus_index(b)
		if AudioServer.get_bus_effect_count(idx) == 0:
			var lp := AudioEffectLowPassFilter.new()
			lp.cutoff_hz = 1400.0
			AudioServer.add_bus_effect(idx, lp)
			AudioServer.set_bus_effect_enabled(idx, 0, false)
	AudioServer.set_bus_volume_db(AudioServer.get_bus_index("Ambiente"), -4.0)
	AudioServer.set_bus_volume_db(AudioServer.get_bus_index("Radio"), -3.0)
	AudioServer.set_bus_volume_db(AudioServer.get_bus_index("Motori"), -6.0)


# ---------------------------------------------------------------- effetti 3D

## Suona "name" nel punto pos. volume in dB, pitch con un po' di variazione casuale.
static func play_at(sound: String, pos: Vector3, volume_db := 0.0, pitch := 1.0, unit := 6.0) -> void:
	if instance == null:
		return
	instance._play(sound, pos, volume_db, pitch, unit)


func _play(sound: String, pos: Vector3, volume_db: float, pitch: float, unit: float) -> void:
	var stream := Bank.get_sound(sound)
	if stream == null:
		return
	# il primo libero, altrimenti si ruba il piu' vecchio
	var p: AudioStreamPlayer3D = null
	for k in POOL:
		var q: AudioStreamPlayer3D = _pool[(_pool_i + k) % POOL]
		if not q.playing:
			p = q
			break
	if p == null:
		p = _pool[_pool_i]
	_pool_i = (_pool_i + 1) % POOL
	p.stream = stream
	p.volume_db = volume_db
	p.unit_size = unit
	p.pitch_scale = pitch * _rng.randf_range(0.93, 1.07)
	p.global_position = pos
	p.play()


# ---------------------------------------------------------------- ciclo

func _process(delta: float) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var lp := cam.global_position
	_update_beds(lp, delta)
	_update_birds(lp, delta)
	_update_bell(delta)
	_update_engines(lp)
	_update_steps(delta)


## Quanto paese c'e' attorno (0 = campagna, 1 = centro), mescolato piano.
func _update_beds(lp: Vector3, delta: float) -> void:
	_env_t -= delta
	if _env_t <= 0.0:
		_env_t = 0.5
		var town := 0
		var total := 0
		for dx in range(-2, 3):
			for dz in range(-2, 3):
				total += 1
				if map.is_town(Vector2(lp.x + dx * 20.0, lp.z + dz * 20.0)):
					town += 1
		_town_mix = float(town) / total
	var tm := _town_mix
	# in quota (telecamera alta sul terreno) il vento si sente di piu'
	var high := clampf((lp.y - map.height_at(lp.x, lp.z) - 10.0) / 60.0, 0.0, 1.0)
	var wind_lin := lerpf(0.85, 0.3, tm) + high * 0.3
	var town_lin := tm * 0.8
	_fade(_beds["vento"], wind_lin, delta)
	_fade(_beds["paese"], town_lin, delta)


func _fade(ap: AudioStreamPlayer, lin: float, delta: float) -> void:
	var target := linear_to_db(maxf(lin, 0.0005))
	ap.volume_db = move_toward(ap.volume_db, target, delta * 20.0)


func _update_birds(lp: Vector3, delta: float) -> void:
	_bird_t -= delta
	if _bird_t > 0.0:
		return
	# in campagna un cinguettio ogni 1-4 s, in centro ogni 5-12 s
	_bird_t = lerpf(_rng.randf_range(1.0, 4.0), _rng.randf_range(5.0, 12.0), _town_mix)
	var a := _rng.randf() * TAU
	var d := _rng.randf_range(8.0, 40.0)
	var p := Vector3(lp.x + cos(a) * d, 0.0, lp.z + sin(a) * d)
	p.y = map.height_at(p.x, p.z) + _rng.randf_range(3.0, 8.0)  # tra i rami
	play_at("uccello_%d" % (_rng.randi() % 6), p, _rng.randf_range(-8.0, -2.0), _rng.randf_range(0.9, 1.15), 5.0)


func _update_bell(delta: float) -> void:
	if _bell == null:
		return
	if _bell_strokes > 0:
		_bell_gap -= delta
		if _bell_gap <= 0.0:
			_bell_strokes -= 1
			_bell_gap = 2.2
			_bell.play()
		return
	_bell_t -= delta
	if _bell_t <= 0.0:
		_bell_t = _rng.randf_range(100.0, 140.0)
		_bell_strokes = _rng.randi_range(3, 6)
		_bell_gap = 0.0


## Motori: le auto in moto piu' vicine (al massimo 8) hanno un motore 3D che segue la velocita'.
func _update_engines(lp: Vector3) -> void:
	var list: Array = []  # [distanza, corpo, velocita', e' del giocatore]
	for c in game.cars:
		if not is_instance_valid(c):
			continue
		var running: bool = c == game.current_car or c.get("ai")
		if c.get("damage") and c.damage.dead:
			running = false
		if running:
			list.append([c.global_position.distance_to(lp), c, absf(c.forward_speed()), c == game.current_car])
	if game.traffic:
		for tc in game.traffic._cars:
			var b: Node3D = tc["node"]
			list.append([b.global_position.distance_to(lp), b, tc["speed"], false])
	list.sort_custom(func(x, y): return x[0] < y[0])
	var keep := {}
	for i in mini(list.size(), MAX_ENGINES):
		var it: Array = list[i]
		if it[0] > 150.0:
			break
		var body: Node3D = it[1]
		var id := body.get_instance_id()
		keep[id] = true
		var ap_v = _engines.get(id)  # puo' essere gia' distrutto insieme alla sua auto
		var ap: AudioStreamPlayer3D = ap_v if ap_v != null and is_instance_valid(ap_v) else null
		if ap == null:
			ap = AudioStreamPlayer3D.new()
			ap.stream = Bank.get_sound("motore")
			ap.bus = "Motori"
			ap.unit_size = 5.0
			ap.max_distance = 160.0
			body.add_child(ap)
			ap.position = Vector3(0, 0.6, 1.2)
			ap.play()
			_engines[id] = ap
		var spd: float = it[2]
		var mine: bool = it[3]
		# giri: minimo ~0.8, sale con la velocita' e "cambia marcia" ogni ~12 m/s
		var gear_spd := fmod(spd, 12.0) / 12.0
		var rpm := 0.8 + minf(spd / 12.0, 3.0) * 0.25 + gear_spd * 0.9
		if mine:
			rpm += absf(Input.get_axis("move_back", "move_forward")) * 0.25
		ap.pitch_scale = clampf(rpm, 0.6, 2.6)
		ap.volume_db = (2.0 if mine else -3.0) + minf(spd, 20.0) * 0.25
	for id in _engines.keys():
		if not keep.has(id):
			var ap2 = _engines[id]
			if is_instance_valid(ap2):
				ap2.queue_free()
			_engines.erase(id)


func _update_steps(delta: float) -> void:
	var pl: CharacterBody3D = game.player
	if game.current_car or pl.dead or not pl.is_on_floor():
		return
	var hs := Vector2(pl.velocity.x, pl.velocity.z).length()
	if hs < 0.5:
		return
	_step_acc += hs * delta
	var stride := 0.75 if hs < 6.0 else 1.1
	if _step_acc >= stride:
		_step_acc = 0.0
		play_at("passo", pl.global_position, -10.0 if hs < 6.0 else -6.0, _rng.randf_range(0.9, 1.1), 3.0)
