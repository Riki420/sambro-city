extends Node3D
## Telecamera in terza persona.
## - Aggiornata a ogni fotogramma (_process) usando la posizione interpolata del bersaglio:
##   niente scatti anche con schermi a 120/144 Hz.
## - Si accorcia solo contro gli edifici (in modo morbido); sul terreno si alza invece di
##   avvicinarsi, cosi' le colline non fanno "saltare" l'inquadratura.
## - In auto si rimette automaticamente dietro al veicolo.

const BUILDING_MASK := 4  # layer 3 = edifici

var target: Node3D
var vehicle_mode := false
var yaw := 0.0
var pitch := -0.3
var distance := 4.5
var height := 1.6
## Funzione (x, z) -> quota del terreno, impostata dal gioco.
var height_func: Callable

var cam: Camera3D
var _cur_dist := 4.5
var _focus := Vector3.ZERO
var _mouse_idle := 10.0
var _excluded: Array[RID] = []


func _ready() -> void:
	top_level = true
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	cam = Camera3D.new()
	cam.fov = 70
	cam.near = 0.1
	cam.far = 4000
	add_child(cam)
	cam.current = true


func set_target(t: Node3D, is_vehicle: bool) -> void:
	_excluded.clear()
	target = t
	vehicle_mode = is_vehicle
	if t is CollisionObject3D:
		_excluded.append(t.get_rid())
	distance = 7.5 if is_vehicle else 4.5
	height = 2.0 if is_vehicle else 1.6
	_focus = t.global_position + Vector3(0, height, 0)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		yaw -= event.relative.x * 0.004
		pitch = clampf(pitch - event.relative.y * 0.004, -1.3, 0.4)
		_mouse_idle = 0.0


func _process(delta: float) -> void:
	if target == null:
		return
	_mouse_idle += delta
	if vehicle_mode and _mouse_idle > 1.2:
		var fwd := target.global_basis.z
		var vel: Vector3 = target.linear_velocity if target is RigidBody3D else Vector3.ZERO
		if vel.length() > 2.0 and vel.dot(fwd) < -1.0:
			fwd = -fwd  # in retromarcia guarda avanti
		if Vector2(fwd.x, fwd.z).length() > 0.1:
			yaw = lerp_angle(yaw, atan2(-fwd.x, -fwd.z), 1.0 - exp(-3.0 * delta))
			pitch = lerpf(pitch, -0.22, 1.0 - exp(-2.0 * delta))

	var goal := target.get_global_transform_interpolated().origin + Vector3(0, height, 0)
	_focus = _focus.lerp(goal, 1.0 - exp(-25.0 * delta))
	global_position = _focus
	rotation = Vector3(pitch, yaw, 0)

	# distanza: si accorcia contro gli edifici, torna indietro lentamente
	var back := global_basis.z
	var want := distance
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(_focus, _focus + back * (distance + 0.4), BUILDING_MASK, _excluded)
	var hit := space.intersect_ray(q)
	if not hit.is_empty():
		want = maxf(0.8, _focus.distance_to(hit.position) - 0.4)
	var speed := 18.0 if want < _cur_dist else 3.0
	_cur_dist = lerpf(_cur_dist, want, 1.0 - exp(-speed * delta))

	var cpos := _focus + back * _cur_dist
	# sul terreno: alza la telecamera invece di avvicinarla
	if height_func.is_valid():
		var ground: float = height_func.call(cpos.x, cpos.z) + 0.8
		if cpos.y < ground:
			cpos.y = ground
	cam.global_position = cpos
	if cpos.distance_squared_to(_focus) > 0.01:
		cam.look_at(_focus, Vector3.UP)
