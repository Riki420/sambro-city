extends VehicleBody3D
## Auto guidabile. Il muso e' verso +Z. La carrozzeria viene da car_model.gd.

const MAX_ENGINE := 3800.0
const MAX_BRAKE := 45.0
const MAX_STEER := 0.55
const TOP_SPEED := 42.0  # m/s (~150 km/h)

const CarModel := preload("res://scripts/car_model.gd")
const CarDamage := preload("res://scripts/car_damage.gd")

## Colori comuni nei parcheggi italiani: tanti grigi, bianchi e neri, qualche colore vivo.
## [colore, metallizzato]
const PAINTS := [
	[Color(0.92, 0.92, 0.90), false], [Color(0.92, 0.92, 0.90), false], [Color(0.62, 0.63, 0.65), true],
	[Color(0.62, 0.63, 0.65), true], [Color(0.36, 0.37, 0.39), true], [Color(0.08, 0.08, 0.09), true],
	[Color(0.08, 0.08, 0.09), false], [Color(0.55, 0.08, 0.08), false], [Color(0.10, 0.18, 0.40), true],
	[Color(0.50, 0.62, 0.72), true], [Color(0.75, 0.70, 0.58), true], [Color(0.20, 0.32, 0.22), true],
	[Color(0.85, 0.80, 0.70), false],
]
const MODEL_WEIGHTS := {"utilitaria": 5, "berlina": 2, "station": 3, "furgoncino": 1}

var driven := false
var paint := Color.RED
var metallic := false
var model := "utilitaria"
var damage: Node3D  # scripts/car_damage.gd
# guida automatica (Carabinieri): comandi impostati da police.gd
var ai := false
var ai_throttle := 0.0
var ai_steer := 0.0
var ai_brake := false
var _rear_wheels: Array[VehicleWheel3D] = []
var _upside_down_time := 0.0


func _ready() -> void:
	mass = 1200.0
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3(0, 0.25, 0)
	angular_damp = 0.5

	var lay: Dictionary = CarModel.layout(model)
	var L: float = lay["L"]
	var W: float = lay["W"]
	var body_shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(W, 0.65, L)
	body_shape.shape = box
	body_shape.position = Vector3(0, 0.85, 0)
	add_child(body_shape)
	var cab_len: float = lay["cab_to"] - lay["cab_from"]
	var cab_h: float = maxf(lay["roof"] - 1.175, 0.2)
	var cabin_shape := CollisionShape3D.new()
	var cbox := BoxShape3D.new()
	cbox.size = Vector3(W - 0.25, cab_h, cab_len * 0.85)
	cabin_shape.shape = cbox
	cabin_shape.position = Vector3(0, 1.175 + cab_h * 0.5, (lay["cab_to"] + lay["cab_from"]) * 0.5)
	add_child(cabin_shape)

	# carrozzeria generata (scripts/car_model.gd), condivisa: per ogni auto cambia solo la vernice
	var body := MeshInstance3D.new()
	body.name = "Carrozzeria"
	body.mesh = CarModel.body_mesh(model)
	body.set_surface_override_material(0, CarModel.paint_material(paint, metallic))
	add_child(body)
	damage = CarDamage.new()
	add_child(damage)
	damage.setup(self, body, Vector3(W, 1.1, L))

	var tx: float = lay["track"] * 0.5
	var fz: float = lay["front_z"]
	var rz: float = lay["rear_z"]
	var hubcap: bool = CarModel.MODELS[model]["hubcap"]
	for w in [[-tx, fz, true], [tx, fz, true], [-tx, rz, false], [tx, rz, false]]:
		var wheel := VehicleWheel3D.new()
		wheel.position = Vector3(w[0], 0.55, w[1])
		wheel.use_as_steering = w[2]
		wheel.use_as_traction = not w[2]
		wheel.wheel_radius = 0.36
		wheel.wheel_rest_length = 0.25
		wheel.suspension_travel = 0.2
		wheel.suspension_stiffness = 40.0
		wheel.suspension_max_force = 15000.0
		wheel.damping_compression = 0.9
		wheel.damping_relaxation = 1.0
		wheel.wheel_friction_slip = 3.5
		wheel.wheel_roll_influence = 0.05
		add_child(wheel)
		var tyre := MeshInstance3D.new()
		tyre.mesh = CarModel.wheel_mesh(hubcap)
		wheel.add_child(tyre)
		if not w[2]:
			_rear_wheels.append(wheel)


func forward_speed() -> float:
	return linear_velocity.dot(global_basis.z)


func _physics_process(delta: float) -> void:
	var throttle := 0.0
	var steer_in := 0.0
	var handbrake := false
	if driven:
		throttle = Input.get_axis("move_back", "move_forward")
		steer_in = Input.get_axis("move_right", "move_left")
		handbrake = Input.is_action_pressed("jump")
	elif ai:
		throttle = ai_throttle
		steer_in = ai_steer
		handbrake = ai_brake

	var speed := forward_speed()
	var br := 0.0
	var force := 0.0
	if not driven and not ai:
		br = 8.0
	elif throttle < 0.0 and speed > 1.0:
		br = MAX_BRAKE * -throttle
	elif throttle > 0.0 and speed < -1.0:
		br = MAX_BRAKE * throttle
	else:
		force = throttle * MAX_ENGINE
		if throttle < 0.0:
			force *= 0.5
		if absf(speed) > TOP_SPEED:
			force = 0.0
	if handbrake:
		br = maxf(br, 20.0)
		force = 0.0
	# motore ammaccato: meno spinta; rottame bruciato: niente
	if damage:
		force *= 0.0 if damage.dead else (1.0 - 0.55 * damage.damage_ratio())
	engine_force = force
	brake = br
	for w in _rear_wheels:
		w.wheel_friction_slip = 1.4 if handbrake else 3.5

	var steer_limit := lerpf(MAX_STEER, 0.16, clampf(absf(speed) / 35.0, 0.0, 1.0))
	steering = move_toward(steering, steer_in * steer_limit, 2.5 * delta)

	# guida automatica: baricentro basso e una coppia che la tiene dritta (niente ribaltamenti a ogni curva)
	if ai and not driven:
		center_of_mass = Vector3(0, 0.05, 0)
		var upv := global_basis.y
		apply_torque(upv.cross(Vector3.UP) * mass * 9.0 - angular_velocity * Vector3(1, 0, 1) * mass * 0.8)

	# resistenza aerodinamica leggera
	apply_central_force(-linear_velocity * linear_velocity.length() * 0.6)

	# raddrizza automaticamente se resta ribaltata
	if global_basis.y.y < 0.3 and linear_velocity.length() < 2.0:
		_upside_down_time += delta
		if _upside_down_time > 2.0:
			reset_upright()
	else:
		_upside_down_time = 0.0


func reset_upright() -> void:
	if damage:
		damage.skip()
	_upside_down_time = 0.0
	var fwd := global_basis.z
	fwd.y = 0
	if fwd.length() < 0.1:
		fwd = Vector3.FORWARD
	var t := Transform3D(Basis.looking_at(-fwd.normalized(), Vector3.UP), global_position + Vector3(0, 1.0, 0))
	global_transform = t
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	reset_physics_interpolation()


## Sceglie modello e vernice a caso (con pesi realistici).
func randomize_look(rng: RandomNumberGenerator) -> void:
	var p: Array = PAINTS[rng.randi() % PAINTS.size()]
	paint = p[0]
	metallic = p[1]
	var tot := 0
	for k in MODEL_WEIGHTS:
		tot += MODEL_WEIGHTS[k]
	var r := rng.randi() % tot
	for k in MODEL_WEIGHTS:
		r -= MODEL_WEIGHTS[k]
		if r < 0:
			model = k
			break
