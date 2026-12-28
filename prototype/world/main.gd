# PROTOTYPE, throwaway. Answers issue #14: does the world feel like it kept going
# when you return from possessing someone? Not production code. See README.md.
# Village and level of detail come from prototype/perf (#13), controls from
# prototype/watch (#12).
extends Node3D

const Body := preload("res://body.gd")

const HALF := 50.0 # village is 100 x 100 m
const POPULATION := 100
const FULL := 40 # nearest the camera; the rest are cheap
const WALK_SPEED := 3.0
const WANDER_SPEED := 1.2
const TURN_LIMIT := 5.0
const FAR_EVERY := 6 # cheap villagers animate every 6th tick (10 Hz)
const FAR_SHADOW_DISTANCE := 80.0
const MOUSE_SENS := 0.004
const FLY_SPEED := 10.0
const NAMES := ["Ada", "Bram", "Cilla", "Dov", "Ester", "Finn", "Greta", "Hugo"]
const CHECK_AWAY := 60.0 # seconds possessed in the automatic check


class Villager extends CharacterBody3D:
	var title := "" # only a few are named, so they can be recognised later
	var color := Color.WHITE
	var model: Node3D
	var mesh: MeshInstance3D
	var tree: AnimationTree
	var skeleton: Skeleton3D
	var label: Label3D
	var notifier: VisibleOnScreenNotifier3D
	var path := PackedVector3Array()
	var next := 0
	var wait_left := 0.0
	var anchor := Vector3.ZERO # where they were when progress was last seen
	var stuck_time := 0.0
	var pass_time := 0.0 # while above zero, walk through whoever is in the way
	var full := true
	var unseen := false
	var slot := 0
	var blend := 0.0
	# Bookkeeping for "since you left".
	var left_at := Vector3.ZERO
	var walked := 0.0
	var unseen_time := 0.0
	var still_time := 0.0 # current run of not moving
	var longest_still := 0.0


var body := Body.new()
var villagers: Array[Villager] = []
var nav: NavigationRegion3D
var rng := RandomNumberGenerator.new()
var tick := 0
var ready_to_run := false

var camera: Camera3D
var cam_pos := Vector3(0, 40, 48)
var cam_yaw := 0.0
var cam_pitch := -0.75
var follow_dist := 9.0
var follow_offset := 0.0
var blend := 1.0
var blend_from := Transform3D.IDENTITY

var possessed: Villager = null
var followed: Villager = null
var third_person := true
var follow_first_person := false
var mouse_turn := 0.0
var autopilot := false # the automatic check walks the possessed villager

var cull := true
var cheap_far := true
var show_marks := false
var marks: MeshInstance3D

var away_time := 0.0
var report := "" # filled on release
var departed := false

var hud: Label
var crosshair: Label
var last_usec := 0
var frames := {"watching": PackedFloat32Array(), "possessing": PackedFloat32Array()}
var checking := false


func _ready() -> void:
	checking = "--check" in OS.get_cmdline_user_args()
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0 if checking else 60
	if checking:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
	rng.seed = 1
	seed(1)
	_build_village()
	camera = Camera3D.new()
	camera.far = 300.0
	add_child(camera)
	camera.current = true
	_build_hud()
	marks = MeshInstance3D.new()
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.vertex_color_use_as_albedo = true
	m.no_depth_test = true
	marks.material_override = m
	marks.mesh = ImmediateMesh.new()
	add_child(marks)
	get_viewport().use_occlusion_culling = cull
	_update_camera(0.0)
	nav.bake_navigation_mesh(false)
	# Spawning before the navigation map has synced puts everyone at the origin.
	var map := get_world_3d().navigation_map
	while NavigationServer3D.map_get_iteration_id(map) == 0 or NavigationServer3D.map_get_closest_point(map, Vector3(30, 0, 30)).distance_to(Vector3(30, 0, 30)) > 8.0:
		await get_tree().physics_frame
	for i in POPULATION:
		_build_villager(i)
	_assign_detail()
	ready_to_run = true
	if checking:
		_run_check()


# --- World -----------------------------------------------------------------

func _box(pos: Vector3, size: Vector3, color: Color) -> void:
	var b := StaticBody3D.new()
	b.position = pos
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	b.add_child(shape)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	mi.material_override = m
	b.add_child(mi)
	nav.add_child(b)


func _build_village() -> void:
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.55, 0.7, 0.85)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.5, 0.5, 0.55)
	add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 30, 0)
	sun.shadow_enabled = true
	add_child(sun)
	nav = NavigationRegion3D.new()
	var nm := NavigationMesh.new()
	nm.geometry_parsed_geometry_type = NavigationMesh.PARSED_GEOMETRY_STATIC_COLLIDERS
	nm.agent_radius = 0.5
	nm.filter_baking_aabb = AABB(Vector3(-HALF, -2, -HALF), Vector3(HALF * 2, 3, HALF * 2))
	nav.navigation_mesh = nm
	add_child(nav)
	_box(Vector3(0, -0.5, 0), Vector3(HALF * 2, 1, HALF * 2), Color(0.35, 0.55, 0.3))
	for x in 7:
		for z in 7:
			var size := Vector3(rng.randf_range(5, 8), rng.randf_range(3, 5), rng.randf_range(5, 8))
			var pos := Vector3((x - 3) * 13.5 + rng.randf_range(-2, 2), size.y / 2.0, (z - 3) * 13.5 + rng.randf_range(-2, 2))
			var occluder := OccluderInstance3D.new()
			var shape := BoxOccluder3D.new()
			shape.size = size
			occluder.occluder = shape
			occluder.position = pos
			add_child(occluder)
			_box(pos, size, Color.from_hsv(rng.randf_range(0.03, 0.12), 0.35, rng.randf_range(0.6, 0.85)))


func _random_point() -> Vector3:
	var p := Vector3(rng.randf_range(-35, 35), 0, rng.randf_range(-35, 35))
	return NavigationServer3D.map_get_closest_point(get_world_3d().navigation_map, p)


func _build_villager(i: int) -> void:
	var v := Villager.new()
	v.slot = i % FAR_EVERY
	v.collision_layer = 2
	v.collision_mask = 3
	v.axis_lock_linear_y = true
	var shape := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.35
	cap.height = 1.8
	shape.shape = cap
	v.add_child(shape)
	var parts := body.build(v)
	v.mesh = parts.mesh
	v.tree = parts.tree
	v.skeleton = parts.mesh.get_parent()
	v.model = v.skeleton.get_parent()
	v.notifier = VisibleOnScreenNotifier3D.new()
	v.notifier.aabb = AABB(Vector3(-0.8, -0.9, -0.8), Vector3(1.6, 2.0, 1.6))
	v.add_child(v.notifier)
	if i < NAMES.size():
		v.title = NAMES[i]
		v.color = Color.from_hsv(float(i) / NAMES.size(), 0.85, 1.0)
		var shirt := StandardMaterial3D.new()
		shirt.albedo_color = v.color
		v.mesh.set_surface_override_material(1, shirt)
		v.label = Label3D.new()
		v.label.text = v.title
		v.label.modulate = v.color
		v.label.position = Vector3(0, 1.35, 0)
		v.label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		v.label.font_size = 64
		v.label.outline_size = 16
		v.add_child(v.label)
	add_child(v)
	var p := _random_point()
	v.position = Vector3(p.x, 0.9, p.z)
	_new_path(v)
	villagers.append(v)


func _new_path(v: Villager) -> void:
	v.path = NavigationServer3D.map_get_path(get_world_3d().navigation_map, v.position, _random_point(), true)
	v.next = 0


# The FULL villagers nearest the camera get physics, animation every frame and a
# shadow. The possessed one always does.
func _assign_detail() -> void:
	var order := villagers.duplicate()
	var eye := camera.global_position
	order.sort_custom(func(a: Villager, b: Villager) -> bool:
		return a.position.distance_squared_to(eye) < b.position.distance_squared_to(eye))
	for i in order.size():
		var v: Villager = order[i]
		v.full = i < FULL or not cheap_far or v == possessed
		_set_animation_clock(v)
		v.mesh.cast_shadow = (GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			if v.full or v.position.distance_to(eye) < FAR_SHADOW_DISTANCE
			else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)


func _set_animation_clock(v: Villager) -> void:
	v.tree.callback_mode_process = (AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_IDLE if v.full and not v.unseen
		else AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL)


# --- Simulation ------------------------------------------------------------

func _key(k: Key) -> float:
	return float(Input.is_physical_key_pressed(k))


func _physics_process(delta: float) -> void:
	if not ready_to_run:
		return
	tick += 1
	if tick % 30 == 0:
		_assign_detail()
	if possessed:
		away_time += delta
	for v in villagers:
		var unseen: bool = cull and v != possessed and not v.notifier.is_on_screen()
		if unseen != v.unseen:
			v.unseen = unseen
			_set_animation_clock(v)
		var before := v.position
		if v == possessed and not autopilot:
			_drive_possessed(v, delta)
		else:
			_wander(v, delta)
		if departed:
			var step := Vector2(v.position.x - before.x, v.position.z - before.z).length()
			v.walked += step
			v.unseen_time += delta if v.unseen else 0.0
			v.still_time = 0.0 if step > 0.001 else v.still_time + delta
			v.longest_still = maxf(v.longest_still, v.still_time)


func _animate(v: Villager, moving: float, delta: float) -> void:
	v.blend = move_toward(v.blend, moving, delta * 4.0)
	v.tree.set("parameters/blend/blend_amount", v.blend)
	if not v.full and not v.unseen and tick % FAR_EVERY == v.slot:
		v.tree.advance(delta * FAR_EVERY)


func _drive_possessed(v: Villager, delta: float) -> void:
	v.rotation.y += clampf(mouse_turn, -TURN_LIMIT * delta, TURN_LIMIT * delta)
	mouse_turn = 0.0
	var m := Vector2(_key(KEY_D) - _key(KEY_A), _key(KEY_W) - _key(KEY_S)).limit_length(1.0)
	var b := v.global_transform.basis
	v.velocity = (b.x * m.x - b.z * m.y) * WALK_SPEED
	v.move_and_slide()
	_animate(v, m.length(), delta)


func _wander(v: Villager, delta: float) -> void:
	var move := 0.0
	if v.wait_left > 0.0:
		v.wait_left -= delta
		if v.wait_left <= 0.0:
			_new_path(v)
	else:
		var to := Vector3.ZERO
		while v.next < v.path.size():
			to = v.path[v.next] - v.position
			to.y = 0.0
			if to.length() > 0.4:
				break
			v.next += 1
		if v.next >= v.path.size():
			v.wait_left = rng.randf_range(1.0, 3.0)
		else:
			var turn := angle_difference(v.rotation.y, atan2(-to.x, -to.z))
			v.rotation.y += clampf(turn, -TURN_LIMIT * delta, TURN_LIMIT * delta)
			move = 1.0 if absf(turn) < 0.5 else 0.0
	var velocity := -v.transform.basis.z * move * WANDER_SPEED
	# Two villagers can block each other, jittering or turning on the spot. If
	# one has not got anywhere for 2 s, let them walk through for a moment.
	# Stopgap: fine for now, delete once villagers have minds (Arc 2) and this
	# no longer happens.
	v.pass_time -= delta
	if v.wait_left > 0.0 or v.position.distance_to(v.anchor) > 0.5:
		v.anchor = v.position
		v.stuck_time = 0.0
	else:
		v.stuck_time += delta
		if v.stuck_time > 2.0:
			v.stuck_time = 0.0
			v.pass_time = 1.5
	if v.full and v.pass_time <= 0.0:
		v.velocity = velocity
		v.move_and_slide()
	else:
		v.position += velocity * delta
	_animate(v, move, delta)


# --- Mode changes ----------------------------------------------------------

func _start_blend() -> void:
	blend_from = camera.global_transform
	blend = 0.0


func possess(v: Villager) -> void:
	if v == null or possessed != null:
		return
	_start_blend()
	possessed = v
	followed = null
	mouse_turn = 0.0
	v.velocity = Vector3.ZERO # an unfinished walk is dropped (#11)
	departed = true
	away_time = 0.0
	report = ""
	show_marks = false
	for other in villagers:
		other.left_at = other.position
		other.walked = 0.0
		other.unseen_time = 0.0
		other.still_time = 0.0
		other.longest_still = 0.0
	_assign_detail()
	if not checking:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func release() -> void:
	if possessed == null:
		return
	var v := possessed
	_start_blend()
	v.model.visible = true
	v.velocity = Vector3.ZERO
	v.wait_left = 0.0
	_new_path(v)
	possessed = null
	departed = false
	report = _since_you_left(v)
	print(report)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	cam_yaw = v.rotation.y
	cam_pitch = -0.6
	cam_pos = v.global_position + v.global_transform.basis.z * 7.0 + Vector3(0, 5, 0)
	follow_first_person = false
	followed = null
	follow(v)
	_assign_detail()


func _since_you_left(self_v: Villager) -> String:
	var others := villagers.filter(func(v: Villager) -> bool: return v != self_v)
	var total := 0.0
	var least := INF
	var mostly_unseen := 0
	var unseen_total := 0.0
	var longest := 0.0
	for v: Villager in others:
		total += v.walked
		least = minf(least, v.walked)
		longest = maxf(longest, v.longest_still)
		if v.unseen_time > away_time * 0.9:
			mostly_unseen += 1
			unseen_total += v.walked
	return "Away %.0f s. The other %d walked %.0f m on average, the least active %.0f m; longest anyone stood still: %.1f s. %d were out of sight over 90%% of the time and walked %.0f m on average." % [
		away_time, others.size(), total / others.size(), least, longest, mostly_unseen, unseen_total / maxi(mostly_unseen, 1)]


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
	if checking or not ready_to_run:
		return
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
			KEY_T:
				show_marks = not show_marks
			KEY_O:
				cull = not cull
				get_viewport().use_occlusion_culling = cull
			KEY_L:
				cheap_far = not cheap_far
				_assign_detail()
			KEY_ESCAPE:
				if possessed:
					Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
				else:
					follow(null)
	elif possessed:
		if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			mouse_turn -= event.relative.x * MOUSE_SENS
		elif event is InputEventMouseButton and event.pressed:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event is InputEventMouseMotion:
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
	var query := PhysicsRayQueryParameters3D.create(from, from + camera.project_ray_normal(screen) * 300.0)
	return get_world_3d().direct_space_state.intersect_ray(query).get("collider") as Villager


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
			# Keep the camera out of houses (layer 1).
			var head := pos + Vector3(0, 0.8, 0)
			var hit := get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(head, eye, 1))
			if hit:
				eye = hit.position.move_toward(head, 0.3)
			want = Transform3D(Basis.IDENTITY, eye).looking_at(pos + forward * 3.0 + Vector3(0, 0.8, 0))
		else:
			var eye := pos + Vector3(0, 0.7, 0)
			want = Transform3D(Basis.IDENTITY, eye).looking_at(eye + forward)
	else:
		var move := Vector3(_key(KEY_D) - _key(KEY_A), _key(KEY_SPACE) - _key(KEY_CTRL), _key(KEY_S) - _key(KEY_W))
		var speed := FLY_SPEED * (2.5 if Input.is_physical_key_pressed(KEY_SHIFT) else 1.0)
		if followed:
			follow_offset += move.x * 2.0 * delta
			follow_dist = clampf(follow_dist + move.z * speed * delta, 3.0, 25.0)
			cam_pitch = clampf(cam_pitch - move.y * delta, -1.45, 0.1)
			cam_yaw = lerp_angle(cam_yaw, followed.rotation.y + follow_offset, minf(4.0 * delta, 1.0))
		elif move != Vector3.ZERO:
			var flat := Basis(Vector3.UP, cam_yaw) * Vector3(move.x, 0, move.z)
			cam_pos += (flat + Vector3(0, move.y, 0)) * speed * delta
			cam_pos.y = maxf(cam_pos.y, 1.0)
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


# Where the named villagers were when you left, and a line to where they are now.
func _draw_marks() -> void:
	var im := marks.mesh as ImmediateMesh
	im.clear_surfaces()
	if not show_marks or away_time == 0.0:
		return
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	for v in villagers:
		if v.title == "":
			continue
		var top := v.left_at + Vector3(0, 7, 0)
		for p in [v.left_at, top, top, v.position]:
			im.surface_set_color(v.color)
			im.surface_add_vertex(p)
	im.surface_end()


func _build_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	hud = Label.new()
	hud.position = Vector2(12, 12)
	hud.size.x = 900
	hud.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hud.add_theme_constant_override("outline_size", 6)
	hud.add_theme_color_override("font_outline_color", Color.BLACK)
	layer.add_child(hud)
	crosshair = Label.new()
	crosshair.text = "+"
	crosshair.set_anchors_preset(Control.PRESET_CENTER)
	layer.add_child(crosshair)


func _process(delta: float) -> void:
	if not ready_to_run:
		return
	var now := Time.get_ticks_usec()
	if last_usec > 0:
		frames["possessing" if possessed else "watching"].append((now - last_usec) / 1000.0)
	last_usec = now
	_update_camera(delta)
	_draw_marks()
	for v in villagers:
		var inside := (v == possessed and not third_person) or (v == followed and follow_first_person)
		v.model.visible = not inside
		if v.label:
			v.label.visible = v != possessed and not inside
	crosshair.visible = possessed != null
	var lines := []
	if possessed:
		lines.append("POSSESSING %s | away %.0f s" % [possessed.title if possessed.title else "a villager", away_time])
		lines.append("W/S walk   A/D strafe   mouse turn   V view   F release   Esc free mouse")
	else:
		lines.append("WATCHING | " + ("following %s" % (followed.title if followed.title else "a villager") if followed else "free camera"))
		lines.append("WASD fly   Space/Ctrl up/down   Shift faster   right drag look   wheel zoom   V view")
		lines.append("Click villager: follow   click ground/Esc: stop   F or double click: possess")
		if report:
			lines.append("T: %s where the named villagers were when you left" % ("hide" if show_marks else "show"))
			lines.append("")
			lines.append(report)
	lines.append("")
	lines.append("%d FPS (capped at 60) | animating %d of %d" % [
		Engine.get_frames_per_second(), villagers.filter(func(v: Villager) -> bool: return not v.unseen).size(), POPULATION])
	lines.append("[L] cheap distant villagers: %s   [O] skip unseen animation: %s" % ["ON" if cheap_far else "OFF", "ON" if cull else "OFF"])
	hud.text = "\n".join(lines)


# --- Results ---------------------------------------------------------------

func _frame_line(mode: String) -> String:
	var f: PackedFloat32Array = frames[mode].duplicate()
	if f.is_empty():
		return "| %s | - | - | - | - |" % mode
	f.sort()
	var total := 0.0
	var over := 0
	for ms in f:
		total += ms
		over += int(ms > 17.5)
	return "| %s | %.2f | %.2f | %.1f | %d of %d |" % [mode, total / f.size(), f[int(f.size() * 0.99)], f[-1], over, f.size()]


func _write_results(file_name: String, notes: String) -> void:
	DirAccess.make_dir_recursive_absolute("res://results")
	var lines := [
		"Godot %s (%s build) | %s | %s | window %s | frame cap %d" % [
			Engine.get_version_info().string, "debug" if OS.is_debug_build() else "release",
			OS.get_processor_name(), RenderingServer.get_video_adapter_name(), DisplayServer.window_get_size(), Engine.max_fps],
		"", notes, "",
		"| while | avg ms | p99 ms | worst ms | frames over 17.5 ms |", "|---|---|---|---|---|",
		_frame_line("watching"), _frame_line("possessing")]
	var file := FileAccess.open("res://results/" + file_name, FileAccess.WRITE)
	file.store_string("\n".join(lines) + "\n")


func _exit_tree() -> void:
	if ready_to_run and not checking:
		_write_results("session.md", report)


# Watch from above, possess someone who walks on their own for a while, release.
func _run_check() -> void:
	await get_tree().create_timer(4.0).timeout
	frames.watching.clear()
	await get_tree().create_timer(10.0).timeout
	autopilot = true
	possess(villagers[0])
	await get_tree().create_timer(CHECK_AWAY).timeout
	get_viewport().get_texture().get_image().save_png("res://results/check.png")
	release()
	ready_to_run = false
	_write_results("check.md", report)
	get_tree().quit()
