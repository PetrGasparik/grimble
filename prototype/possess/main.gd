# PROTOTYPE, throwaway. Answers issue #10: does taking over a villager,
# walking it and letting go feel right? Not production code.
#
# Controls:
#   F      possess / release
#   W / S  walk forward / back (possessed)
#   A / D  turn left / right (possessed)
#   V      toggle third-person / first-person view
extends Node3D

const ARENA := 20.0
const WALK_SPEED := 3.0
const WANDER_SPEED := 1.2
const TURN_SPEED := 2.5
const CLEARANCE := 0.6

var obstacles: Array[AABB] = []
var villager: CharacterBody3D
var villager_mesh: MeshInstance3D
var camera: Camera3D
var hud: Label
var possessed := false
var third_person := true
var target := Vector3.ZERO
var wait_left := 0.0
var stuck_time := 0.0


func _ready() -> void:
	randomize()
	_build_world()
	_build_villager()
	camera = Camera3D.new()
	add_child(camera)
	camera.current = true
	_build_hud()
	_pick_target()
	print("Possession prototype on Godot ", Engine.get_version_info().string)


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
	# Ground (top surface at y = 0), not an obstacle.
	_add_box(Vector3(0, -0.5, 0), Vector3(ARENA * 2, 1, ARENA * 2), Color(0.35, 0.6, 0.3), false)
	# Arena walls.
	var wall_color := Color(0.5, 0.5, 0.55)
	_add_box(Vector3(0, 1.5, -ARENA), Vector3(ARENA * 2, 3, 1), wall_color, true)
	_add_box(Vector3(0, 1.5, ARENA), Vector3(ARENA * 2, 3, 1), wall_color, true)
	_add_box(Vector3(-ARENA, 1.5, 0), Vector3(1, 3, ARENA * 2), wall_color, true)
	_add_box(Vector3(ARENA, 1.5, 0), Vector3(1, 3, ARENA * 2), wall_color, true)
	# Obstacles.
	var spots := [Vector3(-4, 1, -3), Vector3(5, 1, -6), Vector3(-7, 1, 6), Vector3(3, 1, 4), Vector3(9, 1, 1)]
	for s in spots:
		_add_box(s, Vector3(2, 2, 2), Color(0.6, 0.4, 0.2), true)


func _build_villager() -> void:
	villager = CharacterBody3D.new()
	villager.position = Vector3(0, 0.9, 0)
	var shape := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.4
	cap.height = 1.8
	shape.shape = cap
	villager.add_child(shape)
	villager_mesh = MeshInstance3D.new()
	var cm := CapsuleMesh.new()
	cm.radius = 0.4
	cm.height = 1.8
	villager_mesh.mesh = cm
	villager_mesh.material_override = _mat(Color(0.9, 0.6, 0.3))
	villager.add_child(villager_mesh)
	add_child(villager)


func _build_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	hud = Label.new()
	hud.position = Vector2(12, 12)
	layer.add_child(hud)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_F:
			_toggle_possess()
		elif event.keycode == KEY_V:
			third_person = not third_person
			villager_mesh.visible = third_person


func _toggle_possess() -> void:
	possessed = not possessed
	# Position and facing are kept, so release does not jump the villager back.
	villager.velocity = Vector3.ZERO
	wait_left = 0.0
	stuck_time = 0.0
	if not possessed:
		_pick_target()


func _physics_process(delta: float) -> void:
	if possessed:
		_drive_possessed(delta)
	else:
		_wander(delta)
	villager.move_and_slide()


func _drive_possessed(delta: float) -> void:
	var turn := float(Input.is_physical_key_pressed(KEY_A)) - float(Input.is_physical_key_pressed(KEY_D))
	var move := float(Input.is_physical_key_pressed(KEY_W)) - float(Input.is_physical_key_pressed(KEY_S))
	villager.rotation.y += turn * TURN_SPEED * delta
	var forward := -villager.global_transform.basis.z
	villager.velocity = forward * move * WALK_SPEED


func _wander(delta: float) -> void:
	if wait_left > 0.0:
		wait_left -= delta
		villager.velocity = Vector3.ZERO
		if wait_left <= 0.0:
			_pick_target()
		return
	var to_target := target - villager.global_position
	to_target.y = 0.0
	if to_target.length() < 0.3:
		wait_left = randf_range(1.0, 3.0)
		villager.velocity = Vector3.ZERO
		return
	var dir := to_target.normalized()
	villager.rotation.y = lerp_angle(villager.rotation.y, atan2(-dir.x, -dir.z), 5.0 * delta)
	villager.velocity = -villager.global_transform.basis.z * WANDER_SPEED
	# Blocked by a wall or obstacle: give up on this target after a second.
	if villager.get_real_velocity().length() < 0.1:
		stuck_time += delta
	else:
		stuck_time = 0.0
	if stuck_time > 1.0:
		stuck_time = 0.0
		_pick_target()


func _pick_target() -> void:
	for _i in 50:
		var p := Vector3(randf_range(-ARENA + 2, ARENA - 2), 0, randf_range(-ARENA + 2, ARENA - 2))
		if not _blocked(p):
			target = p
			return
	target = Vector3.ZERO


func _blocked(p: Vector3) -> bool:
	for box in obstacles:
		if box.grow(CLEARANCE).has_point(p):
			return true
	return false


func _process(delta: float) -> void:
	var forward := -villager.global_transform.basis.z
	var pos := villager.global_position
	if third_person:
		var want := pos - forward * 4.0 + Vector3(0, 2.2, 0)
		camera.global_position = camera.global_position.lerp(want, clampf(8.0 * delta, 0.0, 1.0))
		camera.look_at(pos + Vector3(0, 1.0, 0))
	else:
		camera.global_position = pos + Vector3(0, 0.7, 0)
		camera.look_at(camera.global_position + forward)
	hud.text = "%s | %s view\nF possess/release   W/S walk   A/D turn   V third/first person" % [
		"POSSESSED" if possessed else "autonomous",
		"third-person" if third_person else "first-person",
	]
