extends CharacterBody3D
## Personaggio a piedi: movimento relativo alla telecamera, corsa, salto.

const WALK_SPEED := 4.5
const RUN_SPEED := 9.0
const JUMP_VELOCITY := 6.0
const GRAVITY := 20.0
const ACCEL := 30.0

var camera_rig: Node3D
var model: Node3D
var _legs: Array[Node3D] = []
var _arms: Array[Node3D] = []
var _anim_t := 0.0
var _punch_t := 0.0  # > 0 mentre tira un pugno

signal hurt_taken(amount: float)
signal died

const MAX_HEALTH := 100.0
var health := MAX_HEALTH
var dead := false
var _since_hurt := 99.0
var _fall_t := 0.0

const PED_LAYER := 16  # pedoni: il giocatore a piedi ci sbatte contro


func _ready() -> void:
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.35
	cap.height = 1.8
	cs.shape = cap
	cs.position = Vector3(0, 0.9, 0)
	add_child(cs)
	_build_model()
	collision_mask = 1 | PED_LAYER
	# resta agganciato al terreno in discesa invece di rimbalzare
	floor_snap_length = 0.7
	floor_max_angle = deg_to_rad(50.0)
	floor_constant_speed = true


func _build_model() -> void:
	model = Node3D.new()
	add_child(model)
	var skin := Color(0.87, 0.70, 0.56)
	var shirt := Color(0.80, 0.18, 0.15)
	var jeans := Color(0.18, 0.24, 0.42)
	for side in [-1, 1]:
		var leg := _pivot(Vector3(0.13 * side, 0.9, 0))
		_box(leg, Vector3(0.2, 0.85, 0.22), Vector3(0, -0.43, 0), jeans)
		_box(leg, Vector3(0.22, 0.1, 0.32), Vector3(0, -0.85, 0.05), Color(0.12, 0.10, 0.10))
		_legs.append(leg)
		var arm := _pivot(Vector3(0.33 * side, 1.5, 0))
		_box(arm, Vector3(0.14, 0.62, 0.16), Vector3(0, -0.3, 0), shirt)
		_box(arm, Vector3(0.12, 0.12, 0.12), Vector3(0, -0.66, 0), skin)
		_arms.append(arm)
	_box(model, Vector3(0.52, 0.65, 0.28), Vector3(0, 1.25, 0), shirt)
	_box(model, Vector3(0.28, 0.3, 0.28), Vector3(0, 1.75, 0), skin)
	_box(model, Vector3(0.3, 0.1, 0.3), Vector3(0, 1.93, -0.01), Color(0.20, 0.13, 0.08))
	# occhi, per capire dove guarda
	_box(model, Vector3(0.05, 0.05, 0.02), Vector3(-0.07, 1.78, 0.145), Color.BLACK)
	_box(model, Vector3(0.05, 0.05, 0.02), Vector3(0.07, 1.78, 0.145), Color.BLACK)


func _pivot(pos: Vector3) -> Node3D:
	var n := Node3D.new()
	n.position = pos
	model.add_child(n)
	return n


func _box(parent: Node3D, size: Vector3, pos: Vector3, col: Color) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	var mat := StandardMaterial3D.new()
	mat.albedo_color = col
	bm.material = mat
	mi.mesh = bm
	mi.position = pos
	parent.add_child(mi)


## Danno: amount punti salute, push spinta (m/s) da aggiungere alla velocita'.
func hurt(amount: float, push := Vector3.ZERO) -> void:
	if dead or amount <= 0.0:
		return
	health -= amount
	_since_hurt = 0.0
	velocity += push
	hurt_taken.emit(amount)
	if health <= 0.0:
		health = 0.0
		dead = true
		_fall_t = 0.0
		died.emit()


func revive() -> void:
	dead = false
	health = MAX_HEALTH
	_since_hurt = 99.0
	model.rotation.x = 0.0
	model.position.y = 0.0


func _physics_process(delta: float) -> void:
	_since_hurt += delta
	# guarisce piano fino a meta' se non si fa male per un po'
	if not dead and _since_hurt > 8.0 and health < MAX_HEALTH * 0.5:
		health = minf(health + 2.0 * delta, MAX_HEALTH * 0.5)
	if dead:
		# a terra: cade all'indietro e resta li'
		_fall_t = minf(_fall_t + delta / 0.5, 1.0)
		model.rotation.x = -PI * 0.5 * ease(_fall_t, 0.6)
		model.position.y = 0.15 * _fall_t
		velocity.x = move_toward(velocity.x, 0.0, 10.0 * delta)
		velocity.z = move_toward(velocity.z, 0.0, 10.0 * delta)
		velocity.y -= GRAVITY * delta
		move_and_slide()
		return
	var input := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var yaw: float = camera_rig.yaw if camera_rig else 0.0
	var dir := Vector3(input.x, 0, input.y).rotated(Vector3.UP, yaw)
	var speed := RUN_SPEED if Input.is_action_pressed("sprint") else WALK_SPEED

	var target := dir * speed
	velocity.x = move_toward(velocity.x, target.x, ACCEL * delta)
	velocity.z = move_toward(velocity.z, target.z, ACCEL * delta)
	if is_on_floor():
		if Input.is_action_just_pressed("jump"):
			velocity.y = JUMP_VELOCITY
	else:
		velocity.y -= GRAVITY * delta

	if dir.length() > 0.1:
		model.rotation.y = lerp_angle(model.rotation.y, atan2(dir.x, dir.z), 12.0 * delta)
	var was_on_floor := is_on_floor()
	var fall_v := velocity.y
	move_and_slide()
	# cadute: oltre ~12 m/s all'impatto (salto da 7 m) fa male
	if not was_on_floor and is_on_floor() and fall_v < -12.0:
		hurt((-fall_v - 12.0) * 7.0)
	if was_on_floor and dir.length() > 0.1 and is_on_wall():
		_try_step_up(dir.normalized() * maxf(speed, 2.0) * delta)
	_animate(delta)


const STEP_HEIGHT := 0.45

## Gradini (marciapiedi, cordoli, scalini): se davanti c'e' un ostacolo basso, sale sopra.
func _try_step_up(motion: Vector3) -> void:
	var up := Vector3(0, STEP_HEIGHT, 0)
	var forward := motion + motion.normalized() * 0.15
	if test_move(global_transform, up):
		return  # soffitto sopra la testa
	var raised := global_transform.translated(up)
	if test_move(raised, forward):
		return  # e' un muro vero, non un gradino
	# scende di nuovo fino a toccare il gradino
	var stepped := raised.translated(forward)
	var col := KinematicCollision3D.new()
	if test_move(stepped, -up, col):
		global_position = stepped.origin + col.get_travel()
		velocity.y = 0.0
		apply_floor_snap()


## Pugno: true se parte (non mentre il precedente e' ancora in corso).
func punch() -> bool:
	if _punch_t > 0.0:
		return false
	_punch_t = 0.32
	return true


## Direzione in cui guarda il personaggio.
func facing() -> Vector3:
	return Vector3(sin(model.rotation.y), 0, cos(model.rotation.y))


func _animate(delta: float) -> void:
	var hspeed := Vector2(velocity.x, velocity.z).length()
	_anim_t += delta * hspeed * 1.6
	var swing := sin(_anim_t) * clampf(hspeed / RUN_SPEED, 0.0, 1.0) * 0.9
	if hspeed < 0.2:
		swing = lerpf(_legs[0].rotation.x, 0.0, 10.0 * delta)
	_legs[0].rotation.x = swing
	_legs[1].rotation.x = -swing
	_arms[0].rotation.x = -swing
	_arms[1].rotation.x = swing
	if _punch_t > 0.0:
		# braccio destro avanti di scatto e indietro
		_punch_t -= delta
		var k := 1.0 - _punch_t / 0.32
		_arms[0].rotation.x = -1.65 * sin(clampf(k, 0.0, 1.0) * PI)
