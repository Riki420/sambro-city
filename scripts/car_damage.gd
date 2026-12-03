extends Node3D
## Danni di un'auto (giocatore, parcheggiate, relitti del traffico).
##
## - Urti: misurati dalla variazione brusca di velocita' del corpo rigido tra due passi di fisica
##   (muri, altre auto, cadute). Sotto ~15 km/h di botta non succede niente.
## - Carrozzeria: la mesh condivisa viene copiata solo per questa auto alla prima botta; i vertici
##   attorno al punto d'urto rientrano (ammaccatura) e le normali tornano spigolose.
## - Vetri: con le botte forti si incrinano (grigi e opachi).
## - Motore: sotto il 45% esce fumo grigio, sotto il 20% fumo nero e fiamme; a zero, dopo qualche
##   secondo di fuoco, esplode: lampo, fiammata, l'auto salta e resta un rottame bruciato.
##   L'esplosione butta a terra i pedoni vicini e danneggia/spinge le auto attorno.

const Audio := preload("res://scripts/audio.gd")

signal exploded(car: RigidBody3D)
signal hurt(amount: float)

const MIN_HIT := 4.2  # m/s di variazione di velocita' prima di fare danni
const MAX_HEALTH := 1000.0

var body: RigidBody3D
var mesh_inst: MeshInstance3D
var half := Vector3(0.85, 0.55, 2.1)  # mezze misure della scocca
var health := MAX_HEALTH
var dead := false
var on_explode: Callable  # (posizione) -> void, per pedoni e altre auto (lo imposta il traffico)

var _prev_v := Vector3.ZERO
var _skip := 2
var _mesh: ArrayMesh  # copia deformabile
var _arrays: Array = []
var _rest: Array = []  # posizioni originali per superficie (per limitare quanto rientra)
var _smoke: GPUParticles3D
var _black: GPUParticles3D
var _fire: GPUParticles3D
var _burn_t := 0.0
var _glass_broken := false


func setup(rb: RigidBody3D, mi: MeshInstance3D, size: Vector3) -> void:
	body = rb
	mesh_inst = mi
	half = size * 0.5
	name = "Danni"
	_prev_v = rb.linear_velocity


## Da chiamare dopo un teletrasporto o un cambio di velocita' fatto a mano (niente falsi urti).
func skip() -> void:
	_skip = 2


func damage_ratio() -> float:
	return 1.0 - clampf(health / MAX_HEALTH, 0.0, 1.0)


func _physics_process(delta: float) -> void:
	if body == null:
		return
	var v := body.linear_velocity
	if body.freeze:
		_prev_v = v
		return
	if _skip > 0:
		_skip -= 1
	else:
		var dv := v - _prev_v
		# gli atterraggi pesano meno delle botte di lato o di fronte
		var mag := sqrt(dv.x * dv.x + dv.z * dv.z + (dv.y * 0.45) * (dv.y * 0.45))
		if mag > MIN_HIT:
			hit(mag, -dv.normalized())
	_prev_v = v
	if health < MAX_HEALTH * 0.2 and not dead:
		_burn_t += delta
		health -= 25.0 * delta  # brucia: prima o poi esplode
		if health <= 0.0 and _burn_t > 4.0:
			_explode()


## Botta: forza in m/s, direzione (nel mondo) da cui arriva l'ostacolo rispetto all'auto.
func hit(mag: float, toward: Vector3) -> void:
	if dead:
		return
	var sev := mag - MIN_HIT * 0.8
	health -= sev * 55.0
	hurt.emit(sev * 55.0)
	# lamiera: piu' forte (e piu' grave) se la botta e' forte
	Audio.play_at("urto", body.global_position + Vector3(0, 0.7, 0), clampf(-14.0 + mag * 1.1, -14.0, 6.0),
			clampf(1.25 - mag * 0.02, 0.75, 1.25), 9.0)
	var local_dir := (body.global_basis.inverse() * toward).normalized()
	_dent(local_dir, clampf(sev * 0.028, 0.03, 0.32))
	if mag > 11.0 and not _glass_broken:
		_break_glass()
	_update_fx()


func _dent(dir: Vector3, depth: float) -> void:
	if _mesh == null:
		var src: Mesh = mesh_inst.mesh
		_mesh = ArrayMesh.new()
		for s in src.get_surface_count():
			var arr := src.surface_get_arrays(s)
			_arrays.append(arr)
			_rest.append((arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).duplicate())
		var mats: Array = []
		for s in src.get_surface_count():
			var ov := mesh_inst.get_surface_override_material(s)
			mats.append(ov if ov else src.surface_get_material(s))
		_rebuild(mats)
	# punto d'urto sul "box" della scocca nella direzione dell'ostacolo
	var c := Vector3(0, 0.72, 0)
	var t := INF
	for ax in 3:
		if absf(dir[ax]) > 0.001:
			t = minf(t, half[ax] / absf(dir[ax]))
	var hp := c + dir * t
	var r := 0.55 + depth * 2.2
	var rng := RandomNumberGenerator.new()
	rng.seed = int(hp.x * 1000.0) ^ int(hp.z * 7919.0)
	for s in _arrays.size():
		var arr: Array = _arrays[s]
		var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var rest: PackedVector3Array = _rest[s]
		var ns: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
		var moved := false
		for i in vs.size():
			var d := vs[i].distance_to(hp)
			if d >= r:
				continue
			var k := 1.0 - d / r
			var push := depth * k * k * (0.75 + 0.5 * rng.randf())
			var nv := vs[i] - dir * push
			# non rientra piu' di 35 cm dalla forma originale
			if nv.distance_to(rest[i]) < 0.35:
				vs[i] = nv
				moved = true
		if moved:
			# normali spigolose sui triangoli (lamiera piegata)
			for i in range(0, vs.size() - 2, 3):
				var nn := -((vs[i + 1] - vs[i]).cross(vs[i + 2] - vs[i]))
				if nn.length_squared() > 1e-10:
					nn = nn.normalized()
					if ns[i].dot(nn) < 0.0:
						nn = -nn
					ns[i] = ns[i].lerp(nn, 0.7).normalized()
					ns[i + 1] = ns[i + 1].lerp(nn, 0.7).normalized()
					ns[i + 2] = ns[i + 2].lerp(nn, 0.7).normalized()
			arr[Mesh.ARRAY_VERTEX] = vs
			arr[Mesh.ARRAY_NORMAL] = ns
	var mats2: Array = []
	for s in _mesh.get_surface_count():
		mats2.append(mesh_inst.get_surface_override_material(s) if mesh_inst.get_surface_override_material(s) else _mesh.surface_get_material(s))
	_rebuild(mats2)


func _rebuild(mats: Array) -> void:
	_mesh.clear_surfaces()
	for s in _arrays.size():
		_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _arrays[s])
		_mesh.surface_set_material(s, mats[s])
	mesh_inst.mesh = _mesh
	for s in mats.size():
		mesh_inst.set_surface_override_material(s, mats[s])


func _break_glass() -> void:
	_glass_broken = true
	var g := StandardMaterial3D.new()
	g.albedo_color = Color(0.55, 0.58, 0.60)
	g.roughness = 0.75
	g.metallic = 0.2
	g.cull_mode = BaseMaterial3D.CULL_DISABLED
	mesh_inst.set_surface_override_material(1, g)


# ---------------------------------------------------------------- fumo, fuoco, esplosione

func _update_fx() -> void:
	var hood := Vector3(0, 0.95, half.z - 0.7)
	if health < MAX_HEALTH * 0.45 and _smoke == null:
		_smoke = _particles(Color(0.55, 0.55, 0.55, 0.55), 18, 2.4, 0.5, 1.6, false)
		_smoke.position = hood
	if health < MAX_HEALTH * 0.2 and _black == null:
		_black = _particles(Color(0.08, 0.08, 0.08, 0.7), 26, 2.8, 0.7, 2.2, false)
		_black.position = hood
		_fire = _particles(Color(1.0, 0.55, 0.12, 0.9), 30, 0.55, 0.35, 0.6, true)
		_fire.position = hood + Vector3(0, -0.1, 0)


func _particles(col: Color, amount: int, life: float, size0: float, size1: float, fire: bool) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.amount = amount
	p.lifetime = life
	p.local_coords = false
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 18.0
	pm.initial_velocity_min = 0.6 if not fire else 1.0
	pm.initial_velocity_max = 1.4 if not fire else 2.2
	pm.gravity = Vector3(0, 0.6 if not fire else 1.5, 0)
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(0.45, 0.05, 0.4)
	var sc := Curve.new()
	sc.add_point(Vector2(0, size0 / size1))
	sc.add_point(Vector2(1, 1))
	var sct := CurveTexture.new()
	sct.curve = sc
	pm.scale_curve = sct
	pm.scale_min = size1
	pm.scale_max = size1 * 1.3
	var grad := Gradient.new()
	grad.set_color(0, col)
	grad.set_color(1, Color(col.r, col.g, col.b, 0.0))
	if fire:
		grad.add_point(0.5, Color(0.9, 0.2, 0.05, 0.6))
	var gt := GradientTexture1D.new()
	gt.gradient = grad
	pm.color_ramp = gt
	p.process_material = pm
	var quad := QuadMesh.new()
	quad.size = Vector2(1, 1)
	var m := StandardMaterial3D.new()
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.vertex_color_use_as_albedo = true
	m.albedo_texture = _puff_texture()
	if fire:
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	quad.material = m
	p.draw_pass_1 = quad
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(p)
	return p


func _explode() -> void:
	dead = true
	health = 0.0
	var pos := body.global_position
	Audio.play_at("esplosione", pos + Vector3(0, 1, 0), 8.0, 1.0, 30.0)
	# lampo
	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.6, 0.25)
	light.light_energy = 12.0
	light.omni_range = 16.0
	add_child(light)
	light.position = Vector3(0, 1.2, 0)
	var tw := create_tween()
	tw.tween_property(light, "light_energy", 0.0, 0.8)
	tw.tween_callback(light.queue_free)
	# fiammata
	var burst := _particles(Color(1.0, 0.75, 0.3, 1.0), 60, 0.9, 0.6, 2.6, true)
	burst.one_shot = true
	burst.explosiveness = 0.95
	var bpm: ParticleProcessMaterial = burst.process_material
	bpm.spread = 180.0
	bpm.initial_velocity_min = 3.0
	bpm.initial_velocity_max = 8.0
	bpm.emission_box_extents = Vector3(half.x, 0.3, half.z)
	burst.position = Vector3(0, 0.8, 0)
	burst.emitting = true
	# salto e rotazione
	body.apply_central_impulse(Vector3(0, body.mass * 7.0, 0))
	body.apply_torque_impulse(Vector3(randf_range(-1, 1), 0, randf_range(-1, 1)) * body.mass * 2.5)
	skip()
	# rottame bruciato: vernice carbonizzata, vetri neri
	var burnt := StandardMaterial3D.new()
	burnt.albedo_color = Color(0.07, 0.065, 0.06)
	burnt.roughness = 0.95
	mesh_inst.set_surface_override_material(0, burnt)
	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.02, 0.02, 0.02)
	mesh_inst.set_surface_override_material(1, dark)
	if _fire:
		_fire.amount = 40
	exploded.emit(body)
	if on_explode.is_valid():
		on_explode.call(pos)


static var _puff: Texture2D

## Sbuffo morbido: cerchio sfumato (bianco al centro, trasparente al bordo), colorato dal gradiente.
static func _puff_texture() -> Texture2D:
	if _puff == null:
		var g := Gradient.new()
		g.set_color(0, Color(1, 1, 1, 1))
		g.set_color(1, Color(1, 1, 1, 0))
		g.add_point(0.45, Color(1, 1, 1, 0.75))
		var gt := GradientTexture2D.new()
		gt.gradient = g
		gt.width = 64
		gt.height = 64
		gt.fill = GradientTexture2D.FILL_RADIAL
		gt.fill_from = Vector2(0.5, 0.5)
		gt.fill_to = Vector2(0.5, 0.0)
		_puff = gt
	return _puff
