# PROTOTYPE, throwaway. Answers issue #13: can Godot run 100 villagers at 60 FPS
# with GDScript, about 40 fully animated near the camera and the rest on cheaper
# updates? Not production code. See README.md.
extends Node3D

const Body := preload("res://body.gd")

const HALF := 50.0 # village is 100 x 100 m
const WALK_SPEED := 1.2
const TURN_LIMIT := 5.0
const FAR_EVERY := 6 # far villagers update every 6th physics tick (10 Hz)
const SETTLE := 4.0
const MEASURE := 12.0
const FAR_SHADOW_DISTANCE := 80.0 # distant villagers cast shadows up to here
# How the villagers that are not "full" update. None of them use physics.
const FAR_MODES := ["10 Hz", "moves every tick, legs 10 Hz", "moves and legs every tick", "moves every tick, standing pose"]

# name, villagers, how many are "near" (full), and switches.
const RUNS := [
	["TARGET 100, 40 full", 100, 40, {}],
	["TARGET, close camera", 100, 40, {"close": true}],
	["all 100 full", 100, 100, {}],
	["200, 40 full (headroom)", 200, 40, {}],
	["target, no shadows", 100, 40, {"shadows": false}],
	["target, no animation", 100, 40, {"anim": false}],
	["target, no villager movement", 100, 40, {"move": false}],
	["empty village", 0, 0, {}],
	["TARGET capped at 60 FPS", 100, 40, {"cap": true}],
	["200, all full", 200, 200, {}],
	["100, 40 full, far legs 10 Hz", 100, 40, {"far": 1}],
	["100, 40 full, far smooth", 100, 40, {"far": 2}],
	["200, 40 full, far smooth", 200, 40, {"far": 2}],
	["LOD base: 100, 40 full, legs 10 Hz", 100, 40, {"far": 1}],
	["LOD: 100, 40 full, standing + shadow", 100, 40, {"far": 3, "far_shadows": true}],
	["LOD: 100, 40 full, legs 10 Hz + shadow", 100, 40, {"far": 1, "far_shadows": true}],
	["LOD: 200, 40 full, standing + shadow", 200, 40, {"far": 3, "far_shadows": true}],
	["CULL off: overview", 100, 40, {"far": 1, "far_shadows": true}],
	["CULL on: overview", 100, 40, {"far": 1, "far_shadows": true, "cull": true}],
	["CULL off: close camera", 100, 40, {"far": 1, "far_shadows": true, "close": true}],
	["CULL on: close camera", 100, 40, {"far": 1, "far_shadows": true, "close": true, "cull": true}],
]


class Villager extends CharacterBody3D:
	var mesh: MeshInstance3D
	var tree: AnimationTree
	var skeleton: Skeleton3D
	var path := PackedVector3Array()
	var next := 0
	var wait_left := 0.0
	var full := true
	var slot := 0 # spreads far updates across ticks
	var notifier: VisibleOnScreenNotifier3D
	var unseen := false # culled: keeps moving, is not animated
	var blend := 0.0


var body := Body.new()
var villagers: Array[Villager] = []
var nav: NavigationRegion3D
var sun: DirectionalLight3D
var camera: Camera3D
var hud: Label
var tick := 0
var rng := RandomNumberGenerator.new()

var full_target := 40
var flags := {"shadows": true, "anim": true, "move": true, "close": false, "far": 1, "far_shadows": true, "cull": true}

var bench := false
var measuring := false
var frame_ms := PackedFloat32Array()
var sums := {}
var last_usec := 0
var move_usec := 0
var move_ticks := 0
var path_usec := 0
var path_count := 0
var ticked := false
var tick_ms := PackedFloat32Array() # frames that carried a physics tick


func _ready() -> void:
	bench = "--bench" in OS.get_cmdline_user_args()
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	rng.seed = 1
	seed(1)
	_build_village()
	camera = Camera3D.new()
	camera.far = 300.0
	add_child(camera)
	_place_camera()
	var layer := CanvasLayer.new()
	add_child(layer)
	hud = Label.new()
	hud.position = Vector2(12, 12)
	hud.add_theme_constant_override("outline_size", 6)
	hud.add_theme_color_override("font_outline_color", Color.BLACK)
	layer.add_child(hud)
	nav.bake_navigation_mesh(false)
	# Spawning before the navigation map has synced puts everyone at the origin,
	# inside a house.
	var map := get_world_3d().navigation_map
	while NavigationServer3D.map_get_iteration_id(map) == 0 or NavigationServer3D.map_get_closest_point(map, Vector3(30, 0, 30)).distance_to(Vector3(30, 0, 30)) > 8.0:
		await get_tree().physics_frame
	if bench:
		await _run_bench()
	else:
		set_population(100)


func _box(parent: Node, pos: Vector3, size: Vector3, color: Color) -> void:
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
	parent.add_child(b)


func _build_village() -> void:
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.55, 0.7, 0.85)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.5, 0.5, 0.55)
	add_child(env)
	sun = DirectionalLight3D.new()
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
	_box(nav, Vector3(0, -0.5, 0), Vector3(HALF * 2, 1, HALF * 2), Color(0.35, 0.55, 0.3))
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
			_box(nav, pos, size, Color.from_hsv(rng.randf_range(0.03, 0.12), 0.35, rng.randf_range(0.6, 0.85)))


func _random_point() -> Vector3:
	var p := Vector3(rng.randf_range(-35, 35), 0, rng.randf_range(-35, 35))
	return NavigationServer3D.map_get_closest_point(get_world_3d().navigation_map, p)


func set_population(n: int) -> void:
	while villagers.size() > n:
		villagers.pop_back().free()
	while villagers.size() < n:
		var v := Villager.new()
		v.slot = villagers.size() % FAR_EVERY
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
		v.notifier = VisibleOnScreenNotifier3D.new()
		v.notifier.aabb = AABB(Vector3(-0.8, -0.9, -0.8), Vector3(1.6, 2.0, 1.6))
		v.add_child(v.notifier)
		add_child(v)
		v.position = _random_point() + Vector3(0, 0.9, 0)
		v.position.y = 0.9
		_new_path(v)
		villagers.append(v)
	_assign_detail()


func _new_path(v: Villager) -> void:
	var t := Time.get_ticks_usec()
	v.path = NavigationServer3D.map_get_path(get_world_3d().navigation_map, v.position, _random_point(), true)
	path_usec += Time.get_ticks_usec() - t
	path_count += 1
	v.next = 0


# The `full_target` villagers nearest the camera get full updates.
func _assign_detail() -> void:
	var order := villagers.duplicate()
	var eye := camera.global_position
	order.sort_custom(func(a: Villager, b: Villager) -> bool:
		return a.position.distance_squared_to(eye) < b.position.distance_squared_to(eye))
	for i in order.size():
		var v: Villager = order[i]
		var full: bool = i < full_target
		v.full = full
		_set_animation_clock(v)
		v.tree.active = flags.anim and (full or flags.far != 3)
		if not v.tree.active:
			v.skeleton.reset_bone_poses()
		v.mesh.cast_shadow = (GeometryInstance3D.SHADOW_CASTING_SETTING_ON if full or (flags.far_shadows
				and v.position.distance_to(eye) < FAR_SHADOW_DISTANCE)
			else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)


# Engine-driven (every frame) or advanced by hand. An unseen villager is neither.
func _set_animation_clock(v: Villager) -> void:
	var every_frame: bool = (v.full or flags.far == 2) and not v.unseen
	v.tree.callback_mode_process = (AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_IDLE if every_frame
		else AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL)


func _physics_process(delta: float) -> void:
	tick += 1
	ticked = true
	if tick % 30 == 0:
		_assign_detail()
	for v in villagers:
		var unseen: bool = flags.cull and not v.notifier.is_on_screen()
		if unseen != v.unseen:
			v.unseen = unseen
			_set_animation_clock(v)
	var t := Time.get_ticks_usec()
	if flags.move:
		for v in villagers:
			if v.full or flags.far > 0:
				_step(v, delta)
				if flags.far == 1 and not v.full and not v.unseen and flags.anim and tick % FAR_EVERY == v.slot:
					v.tree.advance(delta * FAR_EVERY)
			elif tick % FAR_EVERY == v.slot:
				_step(v, delta * FAR_EVERY)
	move_usec += Time.get_ticks_usec() - t
	move_ticks += 1


func _step(v: Villager, delta: float) -> void:
	var move := 0.0
	var to := Vector3.ZERO
	if v.wait_left > 0.0:
		v.wait_left -= delta
		if v.wait_left <= 0.0:
			_new_path(v)
	else:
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
	v.blend = move_toward(v.blend, move, delta * 4.0)
	if flags.anim:
		v.tree.set("parameters/blend/blend_amount", v.blend)
	var velocity := -v.transform.basis.z * move * WALK_SPEED
	if v.full:
		v.velocity = velocity
		v.move_and_slide()
	else:
		# Cheap: no physics, no collision.
		v.position += velocity * delta
		if flags.anim and flags.far == 0 and not v.unseen:
			v.tree.advance(delta)


func _place_camera() -> void:
	# Overview keeps the whole village, so every villager, in the frustum.
	if flags.close:
		camera.position = Vector3(6.75, 4, 24)
		camera.rotation = Vector3(-0.15, 0, 0)
	else:
		camera.position = Vector3(0, 55, 62)
		camera.rotation = Vector3(-0.75, 0, 0)


func _apply() -> void:
	get_viewport().use_occlusion_culling = flags.cull
	sun.shadow_enabled = flags.shadows
	_place_camera()
	_assign_detail()


func _process(_delta: float) -> void:
	var now := Time.get_ticks_usec()
	if measuring:
		frame_ms.append((now - last_usec) / 1000.0)
		if ticked:
			tick_ms.append(frame_ms[-1])
		var vp := get_viewport().get_viewport_rid()
		_add("render_cpu_ms", RenderingServer.viewport_get_measured_render_time_cpu(vp) + RenderingServer.get_frame_setup_time_cpu())
		_add("render_gpu_ms", RenderingServer.viewport_get_measured_render_time_gpu(vp))
		_add("draw_calls", Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
		_add("primitives", Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME))
		_add("animated", villagers.filter(func(v: Villager) -> bool: return not v.unseen).size())
		_add("on_screen", villagers.filter(func(v: Villager) -> bool: return camera.is_position_in_frustum(v.position)).size())
	last_usec = now
	ticked = false
	if not bench:
		var full := villagers.filter(func(v: Villager) -> bool: return v.full).size()
		hud.text = "%d FPS | %d villagers, %d full\nshadows %s, animation %s, movement %s\nfar mode: %s\n[1] 100  [2] 200  [F] full 40/all  [X] far mode  [H] far shadows %s  [O] culling %s  [C] camera  [S] shadows  [A] animation  [M] movement  [Esc] quit" % [
			Engine.get_frames_per_second(), villagers.size(), full, flags.shadows, flags.anim, flags.move, FAR_MODES[flags.far], flags.far_shadows, flags.cull]


func _add(key: String, value: float) -> void:
	sums[key] = sums.get(key, 0.0) + value


func _unhandled_input(event: InputEvent) -> void:
	if bench or not (event is InputEventKey and event.pressed and not event.echo):
		return
	match event.physical_keycode:
		KEY_1: set_population(100)
		KEY_2: set_population(200)
		KEY_F: full_target = 1000 if full_target == 40 else 40
		KEY_X: flags.far = (flags.far + 1) % FAR_MODES.size()
		KEY_H: flags.far_shadows = not flags.far_shadows
		KEY_O: flags.cull = not flags.cull
		KEY_C: flags.close = not flags.close
		KEY_S: flags.shadows = not flags.shadows
		KEY_A: flags.anim = not flags.anim
		KEY_M: flags.move = not flags.move
		KEY_ESCAPE: get_tree().quit()
	_apply()


func _run_bench() -> void:
	var out_dir := "res://results"
	DirAccess.make_dir_recursive_absolute(out_dir)
	var info := "Godot %s (%s build) | %s | %s | %s | %s" % [
		Engine.get_version_info().string, "debug" if OS.is_debug_build() else "release",
		OS.get_processor_name(), RenderingServer.get_video_adapter_name(),
		get_viewport().get_visible_rect().size, DisplayServer.window_get_size()]
	var lines := [info, ""]
	lines.append("| Run | avg FPS | 1% low FPS | worst ms | avg ms, frames with a tick | p99 ms, frames with a tick | frames over 17.5 ms | move code ms/tick | render CPU ms | GPU ms | draws | animated | in view cone | lost | paths/s | ms/path |")
	lines.append("|---".repeat(16) + "|")
	print(info)
	var only := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--only="):
			only = a.trim_prefix("--only=")
	for i in RUNS.size():
		var run: Array = RUNS[i]
		if only and not run[0].begins_with(only):
			continue
		set_population(0)
		rng.seed = 2
		flags = {"shadows": true, "anim": true, "move": true, "close": false, "far": 0, "far_shadows": false, "cull": false}
		flags.merge(run[3], true)
		full_target = run[2]
		Engine.max_fps = 60 if flags.get("cap", false) else 0
		_place_camera()
		set_population(run[1])
		_apply()
		hud.text = "Benchmarking %d/%d: %s" % [i + 1, RUNS.size(), run[0]]
		await get_tree().create_timer(SETTLE).timeout
		frame_ms.clear()
		tick_ms.clear()
		sums.clear()
		move_usec = 0
		move_ticks = 0
		path_usec = 0
		path_count = 0
		measuring = true
		var start := Time.get_ticks_usec()
		await get_tree().create_timer(MEASURE).timeout
		measuring = false
		var secs := (Time.get_ticks_usec() - start) / 1e6
		var n := frame_ms.size()
		var total := 0.0
		for f in frame_ms:
			total += f
		var sorted := frame_ms.duplicate()
		sorted.sort()
		var slow := sorted.slice(int(n * 0.99))
		var slow_total := 0.0
		for f in slow:
			slow_total += f
		var ticks := tick_ms.duplicate()
		ticks.sort()
		var tick_total := 0.0
		for f in ticks:
			tick_total += f
		var over := 0
		for f in frame_ms:
			over += int(f > 17.5)
		var lost := villagers.filter(func(v: Villager) -> bool:
			return absf(v.position.x) > HALF or absf(v.position.z) > HALF or absf(v.position.y - 0.9) > 0.5).size()
		var line := "| %s | %.0f | %.0f | %.1f | %.2f | %.2f | %d of %d | %.2f | %.2f | %.2f | %.0f | %.0f | %.0f | %d | %.1f | %.3f |" % [
			run[0], 1000.0 * n / total, 1000.0 * slow.size() / slow_total, sorted[n - 1],
			tick_total / maxi(ticks.size(), 1), ticks[int(ticks.size() * 0.99)], over, n,
			move_usec / 1000.0 / maxi(move_ticks, 1),
			sums.render_cpu_ms / n, sums.render_gpu_ms / n, sums.draw_calls / n, sums.animated / n, sums.on_screen / n, lost,
			path_count / secs, path_usec / 1000.0 / maxi(path_count, 1)]
		lines.append(line)
		print(line)
		get_viewport().get_texture().get_image().save_png("%s/run%d.png" % [out_dir, i])
	var file := FileAccess.open(out_dir + ("/results_%s.md" % only if only else "/results.md"), FileAccess.WRITE)
	file.store_string("\n".join(lines) + "\n")
	file.close()
	get_tree().quit()
