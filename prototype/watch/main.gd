# PROTOTYPE, throwaway. Answers issue #12: how should moving between watching
# and possessing work? Not production code. Controls are in README.md.
extends Node3D

const ARENA := 20.0
const WALK_SPEED := 3.0
const WANDER_SPEED := 1.2
const TURN_LIMIT := 5.0 # rad/s, same for player and villager (#11)
const CLEARANCE := 0.6
const MOUSE_SENS := 0.004
const FLY_SPEED := 10.0
const SWITCH_CONE := deg_to_rad(15.0)
const SWITCH_RANGE := 12.0
const NAMES := ["Ada", "Bram", "Cilla", "Dov", "Ester", "Finn", "Greta", "Hugo"]


class Villager extends CharacterBody3D:
	var title := ""
	var color := Color.WHITE
	var mesh: MeshInstance3D
	var label: Label3D
	var target := Vector3.ZERO
	var wait_left := 0.0
	var stuck_time := 0.0

	# The shared movement interface from #11: a move vector (x strafe right,
	# y forward, length 0..1) and a turn amount (radians, left positive).
	func drive(move: Vector2, turn: float, top_speed: float, delta: float) -> void:
		rotation.y += clampf(turn, -TURN_LIMIT * delta, TURN_LIMIT * delta)
		var m := move.limit_length(1.0)
		var b := global_transform.basis
		velocity = (b.x * m.x - b.z * m.y) * top_speed
		move_and_slide()


var obstacles: Array[AABB] = []
var villagers: Array[Villager] = []
var possessed: Villager = null
var followed: Villager = null
var highlighted: Villager = null

var camera: Camera3D
var cam_pos := Vector3(0, 14, 18)
var cam_yaw := 0.0
var cam_pitch := -0.65
var follow_dist := 9.0
var follow_offset := 0.0 # right drag while following, relative to their facing
var blend := 1.0 # 0..1, smooths camera jumps between modes
var blend_from := Transform3D.IDENTITY

var third_person := true # view while possessing
var follow_first_person := false # view while following
var return_to_old_spot := false
var direct_switching := false
var saved_view := []
var mouse_turn := 0.0

var hud: Label
var crosshair: Label


func _ready() -> void:
	randomize()
	_build_world()
	for i in NAMES.size():
		_build_villager(i)
	camera = Camera3D.new()
	add_child(camera)
	camera.current = true
	_build_hud()
	_update_camera(0.0)
	print("Watch camera prototype on Godot ", Engine.get_version_info().string)


func _mat(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	return m


func _add_box(pos: Vector3, size: Vector3, color: Color, blocks: bool) -> void:
	var body := StaticBody3D.new()
	body.position = pos
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	var mesh := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mesh.mesh = bm
	mesh.material_override = _mat(color)
	body.add_child(mesh)
	add_child(body)
	if blocks:
		obstacles.append(AABB(pos - size / 2.0, size))


func _build_world() -> void:
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-60, 30, 0)
	add_child(light)
	_add_box(Vector3(0, -0.5, 0), Vector3(ARENA * 2, 1, ARENA * 2), Color(0.35, 0.6, 0.3), false)
	var wall := Color(0.5, 0.5, 0.55)
	_add_box(Vector3(0, 1.5, -ARENA), Vector3(ARENA * 2, 3, 1), wall, true)
	_add_box(Vector3(0, 1.5, ARENA), Vector3(ARENA * 2, 3, 1), wall, true)
	_add_box(Vector3(-ARENA, 1.5, 0), Vector3(1, 3, ARENA * 2), wall, true)
	_add_box(Vector3(ARENA, 1.5, 0), Vector3(1, 3, ARENA * 2), wall, true)
	for s in [Vector3(-4, 1, -3), Vector3(5, 1, -6), Vector3(-7, 1, 6), Vector3(3, 1, 4), Vector3(9, 1, 1)]:
		_add_box(s, Vector3(2, 2, 2), Color(0.6, 0.4, 0.2), true)


func _build_villager(i: int) -> void:
	var v := Villager.new()
	v.title = NAMES[i]
	v.color = Color.from_hsv(float(i) / NAMES.size(), 0.65, 0.9)
	var a := TAU * i / NAMES.size()
	v.position = Vector3(cos(a) * 11.0, 0.9, sin(a) * 11.0)
	v.rotation.y = randf() * TAU
	var shape := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.4
	cap.height = 1.8
	shape.shape = cap
	v.add_child(shape)
	v.mesh = MeshInstance3D.new()
	var cm := CapsuleMesh.new()
	cm.radius = 0.4
	cm.height = 1.8
	v.mesh.mesh = cm
	v.mesh.material_override = _mat(v.color)
	v.add_child(v.mesh)
	# A nose, so facing is visible from above.
	var nose := MeshInstance3D.new()
	var nm := BoxMesh.new()
	nm.size = Vector3(0.15, 0.15, 0.3)
	nose.mesh = nm
	nose.position = Vector3(0, 0.5, -0.45)
	nose.material_override = _mat(Color(0.15, 0.15, 0.15))
	v.mesh.add_child(nose)
	v.label = Label3D.new()
	v.label.text = v.title
	v.label.position = Vector3(0, 1.35, 0)
	v.label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	v.label.font_size = 64
	v.label.outline_size = 12
	v.add_child(v.label)
	add_child(v)
	villagers.append(v)
	_pick_target(v)


func _build_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	hud = Label.new()
	hud.position = Vector2(12, 12)
	hud.add_theme_constant_override("outline_size", 6)
	hud.add_theme_color_override("font_outline_color", Color.BLACK)
	layer.add_child(hud)
	crosshair = Label.new()
	crosshair.text = "+"
	crosshair.set_anchors_preset(Control.PRESET_CENTER)
	layer.add_child(crosshair)


# --- Mode changes ----------------------------------------------------------

func _start_blend() -> void:
	blend_from = camera.global_transform
	blend = 0.0


func possess(v: Villager) -> void:
	if v == null or v == possessed:
		return
	if possessed == null:
		saved_view = [cam_pos, cam_yaw, cam_pitch, followed]
	else:
		_let_go(possessed)
	_start_blend()
	possessed = v
	followed = null
	mouse_turn = 0.0
	v.velocity = Vector3.ZERO # an unfinished walk is dropped (#11)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _let_go(v: Villager) -> void:
	v.mesh.visible = true
	v.label.visible = true
	v.velocity = Vector3.ZERO
	v.wait_left = 0.0
	v.stuck_time = 0.0
	_pick_target(v)


func release() -> void:
	if possessed == null:
		return
	var v := possessed
	_start_blend()
	_let_go(v)
	possessed = null
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if return_to_old_spot:
		cam_pos = saved_view[0]
		cam_yaw = saved_view[1]
		cam_pitch = saved_view[2]
		followed = saved_view[3]
	else:
		cam_yaw = v.rotation.y
		cam_pitch = -0.6
		cam_pos = v.global_position + v.global_transform.basis.z * 7.0 + Vector3(0, 5, 0)
		followed = null
		follow_first_person = false
		follow(v)


func follow(v: Villager) -> void:
	if v == followed:
		return
	_start_blend()
	if v != null:
		follow_dist = clampf(camera.global_position.distance_to(v.global_position), 4.0, 12.0)
	follow_offset = 0.0
	followed = v


# --- Input -----------------------------------------------------------------

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.physical_keycode:
			KEY_F:
				if possessed:
					release()
				else:
					possess(followed if followed else _villager_at(get_viewport().get_mouse_position()))
			KEY_V:
				if possessed:
					third_person = not third_person
				else:
					follow_first_person = not follow_first_person
				_start_blend()
			KEY_1:
				return_to_old_spot = not return_to_old_spot
			KEY_2:
				direct_switching = not direct_switching
			KEY_ESCAPE:
				if possessed:
					Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
				else:
					follow(null)
	elif possessed:
		_possessed_mouse(event)
	else:
		_watch_mouse(event)


func _possessed_mouse(event: InputEvent) -> void:
	var captured := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	if event is InputEventMouseMotion and captured:
		mouse_turn -= event.relative.x * MOUSE_SENS
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		if not captured:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		elif direct_switching:
			possess(highlighted)


func _watch_mouse(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		if Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
			if followed:
				follow_offset -= event.relative.x * MOUSE_SENS
			else:
				cam_yaw -= event.relative.x * MOUSE_SENS
			cam_pitch = clampf(cam_pitch - event.relative.y * MOUSE_SENS, -1.45, 0.3)
	elif event is InputEventMouseButton and event.pressed:
		match event.button_index:
			MOUSE_BUTTON_LEFT:
				var v := _villager_at(event.position)
				if event.double_click and v:
					possess(v)
				else:
					follow(v)
			MOUSE_BUTTON_WHEEL_UP:
				_zoom(-1.0)
			MOUSE_BUTTON_WHEEL_DOWN:
				_zoom(1.0)


func _zoom(step: float) -> void:
	if followed:
		follow_dist = clampf(follow_dist + step, 3.0, 25.0)
	else:
		cam_pos -= _cam_basis().z * step * 1.5


func _villager_at(screen: Vector2) -> Villager:
	var from := camera.project_ray_origin(screen)
	var query := PhysicsRayQueryParameters3D.create(from, from + camera.project_ray_normal(screen) * 200.0)
	return get_world_3d().direct_space_state.intersect_ray(query).get("collider") as Villager


# The villager most directly ahead of the possessed one, if visible.
func _switch_candidate() -> Villager:
	var best: Villager = null
	var best_angle := SWITCH_CONE
	var forward := -possessed.global_transform.basis.z
	for v in villagers:
		if v == possessed:
			continue
		var to := v.global_position - possessed.global_position
		var angle := forward.angle_to(to)
		if to.length() > SWITCH_RANGE or angle >= best_angle:
			continue
		var eye := Vector3(0, 0.7, 0)
		var query := PhysicsRayQueryParameters3D.create(
			possessed.global_position + eye, v.global_position + eye, 0xFFFFFFFF, [possessed.get_rid()])
		if get_world_3d().direct_space_state.intersect_ray(query).get("collider") == v:
			best = v
			best_angle = angle
	return best


# --- Simulation ------------------------------------------------------------

func _key(k: Key) -> float:
	return float(Input.is_physical_key_pressed(k))


func _physics_process(delta: float) -> void:
	for v in villagers:
		if v == possessed:
			var move := Vector2(_key(KEY_D) - _key(KEY_A), _key(KEY_W) - _key(KEY_S))
			v.drive(move, mouse_turn, WALK_SPEED, delta)
			mouse_turn = 0.0
		else:
			_wander(v, delta)
	if possessed:
		highlighted = _switch_candidate() if direct_switching else null
	else:
		highlighted = _villager_at(get_viewport().get_mouse_position())


func _wander(v: Villager, delta: float) -> void:
	if v.wait_left > 0.0:
		v.wait_left -= delta
		v.drive(Vector2.ZERO, 0.0, WANDER_SPEED, delta)
		if v.wait_left <= 0.0:
			_pick_target(v)
		return
	var to := v.target - v.global_position
	to.y = 0.0
	if to.length() < 0.3:
		v.wait_left = randf_range(1.0, 3.0)
		return
	var turn := angle_difference(v.rotation.y, atan2(-to.x, -to.z))
	# Turn towards the target before walking.
	var forward := 1.0 if absf(turn) < 0.5 else 0.0
	v.drive(Vector2(0, forward), turn, WANDER_SPEED, delta)
	if forward > 0.0 and v.get_real_velocity().length() < 0.1:
		v.stuck_time += delta
	else:
		v.stuck_time = 0.0
	if v.stuck_time > 1.0:
		v.stuck_time = 0.0
		_pick_target(v)


func _pick_target(v: Villager) -> void:
	for _i in 50:
		var p := Vector3(randf_range(-ARENA + 2, ARENA - 2), 0, randf_range(-ARENA + 2, ARENA - 2))
		if not obstacles.any(func(box: AABB) -> bool: return box.grow(CLEARANCE).has_point(p)):
			v.target = p
			return
	v.target = Vector3.ZERO


# --- Camera and HUD --------------------------------------------------------

func _cam_basis() -> Basis:
	return Basis.from_euler(Vector3(cam_pitch, cam_yaw, 0))


func _update_camera(delta: float) -> void:
	var want: Transform3D
	if possessed:
		var pos := possessed.global_position
		var forward := -possessed.global_transform.basis.z
		if third_person:
			var eye := pos - forward * 4.0 + Vector3(0, 2.4, 0)
			want = Transform3D(Basis.IDENTITY, eye).looking_at(pos + forward * 3.0 + Vector3(0, 0.8, 0))
		else:
			var eye := pos + Vector3(0, 0.7, 0)
			want = Transform3D(Basis.IDENTITY, eye).looking_at(eye + forward)
	else:
		var move := Vector3(_key(KEY_D) - _key(KEY_A), _key(KEY_SPACE) - _key(KEY_CTRL), _key(KEY_S) - _key(KEY_W))
		var speed := FLY_SPEED * (2.5 if Input.is_physical_key_pressed(KEY_SHIFT) else 1.0)
		if followed:
			# Movement keys never drop the follow: A/D circle, W/S closer or
			# farther, Space/Ctrl higher or lower.
			follow_offset += move.x * 2.0 * delta
			follow_dist = clampf(follow_dist + move.z * speed * delta, 3.0, 25.0)
			cam_pitch = clampf(cam_pitch - move.y * 1.0 * delta, -1.45, 0.1)
		elif move != Vector3.ZERO:
			var flat := Basis(Vector3.UP, cam_yaw) * Vector3(move.x, 0, move.z)
			cam_pos += (flat + Vector3(0, move.y, 0)) * speed * delta
			cam_pos.y = maxf(cam_pos.y, 1.0)
		if followed:
			cam_yaw = lerp_angle(cam_yaw, followed.rotation.y + follow_offset, minf(4.0 * delta, 1.0))
		var b := _cam_basis()
		if followed:
			cam_pos = followed.global_position + b.z * follow_dist
			cam_pos.y = maxf(cam_pos.y, 1.0)
		want = Transform3D(b, cam_pos)
		if followed and follow_first_person:
			var yaw := followed.rotation.y + follow_offset
			want = Transform3D(Basis(Vector3.UP, yaw), followed.global_position + Vector3(0, 0.7, 0))
	blend = minf(blend + delta / 0.35, 1.0)
	camera.global_transform = want if blend >= 1.0 else blend_from.interpolate_with(want, smoothstep(0.0, 1.0, blend))


func _process(delta: float) -> void:
	_update_camera(delta)
	for v in villagers:
		var inside := (v == possessed and not third_person) or (v == followed and follow_first_person)
		v.mesh.visible = not inside
		v.label.visible = v != possessed and not inside
		v.label.modulate = Color.YELLOW if v == highlighted or v == followed else Color.WHITE
		v.label.text = "> %s <" % v.title if v == followed else v.title
	crosshair.visible = possessed != null
	var lines := []
	if possessed:
		lines.append("POSSESSING %s | %s view" % [possessed.title, "third-person" if third_person else "first-person"])
		lines.append("W/S walk   A/D strafe   mouse turn   F release   V view   Esc free mouse")
		if highlighted:
			lines.append("Left click: switch to %s" % highlighted.title)
	else:
		lines.append("WATCHING | " + ("following %s | %s view" % [followed.title, "first-person" if follow_first_person else "third-person"] if followed else "free camera"))
		lines.append("WASD fly   Space/Ctrl up/down   Shift faster   right drag look   wheel zoom   V view")
		lines.append("Click villager: follow   click ground/Esc: stop (while following: WASD circle/zoom, Space/Ctrl height)   F or double click: possess")
	lines.append("")
	lines.append("[1] on release: %s" % ("camera returns to where it was" if return_to_old_spot else "camera follows the villager"))
	lines.append("[2] direct switching: %s" % ("ON" if direct_switching else "OFF"))
	hud.text = "\n".join(lines)
