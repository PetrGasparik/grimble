# PROTOTYPE, throwaway. Answers issue #16: does a generated village work as the
# place where everything in Arc 1 happens? Not production code. See README.md.
# Layout rules are in layout.gd (#15), controls from prototype/watch (#12), level
# of detail from prototype/perf (#13).
extends Node3D

const Body := preload("res://body.gd")

const Layout := preload("res://layout.gd")
const Builder := preload("res://builder.gd")

const FULL := 40 # nearest the camera; the rest are cheap
const WALK_SPEED := 3.0
const RUN_SPEED := 5.5 # possessed, forwards, with Shift
const WANDER_SPEED := 1.2
const TURN_LIMIT := 5.0
const FAR_EVERY := 6 # cheap villagers animate every 6th tick (10 Hz)
const FAR_SHADOW_DISTANCE := 80.0
const MOUSE_SENS := 0.004
const FLY_SPEED := 10.0
const NAMES := ["Ada", "Bram", "Cilla", "Dov", "Ester", "Finn", "Greta", "Hugo",
	"Ilse", "Jory", "Kora", "Leif", "Mina", "Nils", "Orla", "Piet", "Quin", "Rosa", "Sten", "Tova", "Ulf", "Vera", "Wim", "Yrsa"]
const WOMEN := ["Ada", "Cilla", "Ester", "Greta", "Ilse", "Kora", "Mina", "Orla", "Rosa", "Tova", "Vera", "Yrsa"]


class Villager extends CharacterBody3D:
	var woman := false # or a girl
	var child := false
	var tall := 1.0 # height as a share of a grown-up; feet are always 0.9 below the origin
	var title := "" # only a few are named, so they can be recognised later
	var color := Color.WHITE
	var model: Node3D
	var mesh: MeshInstance3D
	var tree: AnimationTree
	var skeleton: Skeleton3D
	var label: Label3D
	var notifier: VisibleOnScreenNotifier3D
	var path := PackedVector2Array()
	var next := 0
	var wait_left := 0.0
	var anchor := Vector3.ZERO # where they were when progress was last seen
	var stuck_time := 0.0
	var pass_time := 0.0 # while above zero, walk through whoever is in the way
	var full := true
	var unseen := false
	var slot := 0
	var blend := 0.0
	var goal := ""

	func at_height(share: float) -> Vector3: # 0 at the feet, 1 at the top of the head
		return Vector3(0, 1.8 * tall * share - 0.9, 0)

	func pace() -> float: # shorter legs, slower walk
		return sqrt(tall)

	var walked := 0.0


var bodies := [Body.new(), Body.new(true), Body.new(false, true), Body.new(true, true)] # man, woman, boy, girl
var villagers: Array[Villager] = []
var layout: Layout
var world: Node3D
var village_seed := 1
var population := 24
var labels := true
var rng := RandomNumberGenerator.new()
var tick := 0
var ready_to_run := false

var camera: Camera3D
var cam_pos := Vector3(10, 60, 75)
var cam_yaw := 0.0
var cam_pitch := -0.75
var follow_dist := 9.0
var follow_want := 9.0 # the wheel and W/S move this, the camera eases after it
var zoom_left := 0.0 # metres of free camera zoom still to travel
var hovered: Villager = null # who a click would follow
var ring: MeshInstance3D
var follow_offset := 0.0
var blend := 1.0
var blend_from := Transform3D.IDENTITY

var possessed: Villager = null
var followed: Villager = null
var third_person := true
var follow_first_person := false
var keep_view := true # on release, stay in first person if that is where you were
var mouse_turn := 0.0
var autopilot := false # the automatic check walks the possessed villager

var cull := true
var cheap_far := true

var away_time := 0.0

var hud: Label
var crosshair: Label
var checking := false


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	for a in args:
		if a.begins_with("--seed="):
			village_seed = int(a.get_slice("=", 1))
	checking = "--shots" in args or "--sim" in args or "--ui" in args or "--thumbs" in args or "--villages" in args
	Engine.max_fps = 60
	_build_sky()
	camera = Camera3D.new()
	camera.far = 400.0
	add_child(camera)
	camera.current = true
	_build_hud()
	ring = MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 0.6
	torus.outer_radius = 0.8
	ring.mesh = torus
	var glow := StandardMaterial3D.new()
	glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	glow.albedo_color = Color(1, 0.9, 0.2)
	ring.material_override = glow
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(ring)
	get_viewport().use_occlusion_culling = cull
	_load_village()
	if "--shots" in args:
		_run_shots()
	elif "--sim" in args:
		_run_sim()
	elif "--ui" in args:
		_run_ui()
	elif "--thumbs" in args:
		_run_thumbs()
	elif "--villages" in args:
		_run_villages()


func _load_village() -> void:
	ready_to_run = false
	possessed = null
	followed = null
	hovered = null
	zoom_left = 0.0
	blend = 1.0
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	for v in villagers:
		v.free()
	villagers.clear()
	if world:
		world.free()
	layout = Layout.new()
	if not layout.generate(village_seed):
		push_error("seed %d: no village after %d attempts: %s" % [village_seed, layout.attempts, layout.why])
		return
	world = Builder.build(layout)
	add_child(world)
	rng.seed = village_seed
	seed(village_seed)
	for i in population:
		_build_villager(i)
	_update_camera(0.0)
	_assign_detail()
	ready_to_run = true


# --- World -----------------------------------------------------------------

func _build_sky() -> void:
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
	sun.directional_shadow_max_distance = 150.0
	add_child(sun)


# Mostly somewhere that means something, otherwise anywhere walkable near the square.
func _random_goal() -> Dictionary:
	if rng.randf() < 0.7:
		var p: Dictionary = layout.places[rng.randi() % layout.places.size()]
		return {"name": p.name, "pos": p.pos + Vector2(rng.randf_range(-1, 1), rng.randf_range(-1, 1))}
	var c := layout.square_rect.get_center()
	return {"name": "a stroll", "pos": c + Vector2(rng.randf_range(-15, 45), rng.randf_range(-40, 40))}


func _body_of(v: Villager) -> Body:
	return bodies[int(v.woman) + (2 if v.child else 0)]


func _build_villager(i: int) -> void:
	var v := Villager.new()
	v.slot = i % FAR_EVERY
	v.collision_layer = 2
	v.collision_mask = 7
	v.axis_lock_linear_y = true
	var shape := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.35
	v.child = i % 4 >= 2 # two grown-ups, two children, and so on: half are children
	if v.child:
		v.tall = 0.55 + 0.27 * fmod(i * 0.382, 1.0)
	cap.height = 1.8 * v.tall
	cap.radius = 0.35 * v.pace()
	shape.shape = cap
	shape.position = v.at_height(0.5)
	v.add_child(shape)
	v.woman = NAMES[i] in WOMEN if i < NAMES.size() else i % 2 == 0
	var parts: Dictionary = _body_of(v).build(v)
	v.mesh = parts.mesh
	v.tree = parts.tree
	v.skeleton = parts.mesh.get_parent()
	v.model = v.skeleton.get_parent()
	v.model.scale = Vector3.ONE * v.tall
	v.notifier = VisibleOnScreenNotifier3D.new()
	v.notifier.aabb = AABB(Vector3(-0.8, -0.9, -0.8), Vector3(1.6, 2.0, 1.6))
	v.add_child(v.notifier)
	if i < NAMES.size():
		v.title = NAMES[i]
		v.color = Color.from_hsv(fmod(i * 0.382, 1.0), 0.75, 1.0)
		var shirt := StandardMaterial3D.new()
		shirt.albedo_color = v.color
		v.mesh.set_surface_override_material(1, shirt)
		v.label = Label3D.new()
		v.label.text = v.title
		v.label.modulate = v.color
		v.label.position = v.at_height(1.0) + Vector3(0, 0.45, 0)
		v.label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		v.label.font_size = 64
		v.label.outline_size = 16
		v.add_child(v.label)
	add_child(v)
	var at := layout.grid.get_point_position(layout.free_cell(_random_goal().pos))
	v.position = Vector3(at.x, 0.9, at.y)
	_new_path(v)
	villagers.append(v)


func _new_path(v: Villager) -> void:
	var goal := _random_goal()
	v.goal = goal.name
	v.path = layout.walk(Vector2(v.position.x, v.position.z), goal.pos)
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
		v.walked += v.position.distance_to(before)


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
	var running := m.y > 0.0 and Input.is_physical_key_pressed(KEY_SHIFT)
	v.velocity = (b.x * m.x - b.z * m.y) * (RUN_SPEED if running else WALK_SPEED) * v.pace()
	if running:
		v.tree.advance(delta * 0.8) # legs keep up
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
			to = Vector3(v.path[v.next].x - v.position.x, 0, v.path[v.next].y - v.position.z)
			if to.length() > 0.4:
				break
			v.next += 1
		if v.next >= v.path.size():
			v.wait_left = rng.randf_range(1.0, 3.0)
		else:
			var turn := angle_difference(v.rotation.y, atan2(-to.x, -to.z))
			v.rotation.y += clampf(turn, -TURN_LIMIT * delta, TURN_LIMIT * delta)
			move = 1.0 if absf(turn) < 0.5 else 0.0
	var velocity := -v.transform.basis.z * move * WANDER_SPEED * v.pace()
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
	if v == followed: # keep the view you were watching in
		third_person = not follow_first_person
	possessed = v
	followed = null
	hovered = null
	zoom_left = 0.0
	mouse_turn = 0.0
	v.velocity = Vector3.ZERO # an unfinished walk is dropped (#11)
	away_time = 0.0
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
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	cam_yaw = v.rotation.y
	cam_pitch = -0.6
	cam_pos = v.global_position + v.global_transform.basis.z * 7.0 + Vector3(0, 5, 0)
	follow_first_person = keep_view and not third_person
	followed = null
	follow(v)
	_assign_detail()


func follow(v: Villager) -> void:
	if v == followed:
		return
	_start_blend()
	if v != null:
		follow_dist = clampf(camera.global_position.distance_to(v.global_position), 4.0, 12.0)
		follow_want = follow_dist
	zoom_left = 0.0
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
			KEY_N:
				village_seed += 1
				_load_village()
			KEY_B:
				village_seed = maxi(village_seed - 1, 1)
				_load_village()
			KEY_R:
				_load_village()
			KEY_P:
				population = 100 if population == 24 else 24
				_load_village()
			KEY_G:
				keep_view = not keep_view
			KEY_T:
				labels = not labels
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
				if event.double_click and (v or followed):
					possess(v if v else followed) # the first click may have moved the view
				else:
					follow(v)
			MOUSE_BUTTON_WHEEL_UP:
				_zoom(-1.0)
			MOUSE_BUTTON_WHEEL_DOWN:
				_zoom(1.0)


# Wheel up is always closer. Each notch covers a share of the distance, so it is
# quick from high up and fine close in.
func _zoom(step: float) -> void:
	if followed:
		follow_want = clampf(follow_want * pow(1.2, step), 3.0, 25.0)
	else:
		zoom_left -= step * clampf(cam_pos.y * 0.18, 1.5, 14.0)


# Whoever is drawn nearest the pointer, from feet to name label, with some slack.
func _villager_at(screen: Vector2) -> Villager:
	var best: Villager = null
	var best_miss := 0.0
	var eye := camera.global_position
	for v in villagers:
		var pos := v.global_position
		if camera.is_position_behind(pos) or eye.distance_to(pos) < 1.0:
			continue
		var feet := camera.unproject_position(pos - Vector3(0, 0.9, 0))
		var head := camera.unproject_position(pos + v.at_height(1.0) + Vector3(0, 0.7 if labels else 0.0, 0))
		var miss := screen.distance_to(Geometry2D.get_closest_point_to_segment(screen, feet, head))
		if miss > maxf(22.0, feet.distance_to(head) * 0.25) or (best and miss >= best_miss):
			continue
		var wall := PhysicsRayQueryParameters3D.create(eye, pos + v.at_height(0.89), 1)
		if get_world_3d().direct_space_state.intersect_ray(wall).is_empty():
			best = v
			best_miss = miss
	return best


func _place_ring() -> void:
	ring.visible = hovered != null
	if hovered:
		ring.position = hovered.global_position - Vector3(0, 0.8, 0)
		var wide := maxf(1.0, camera.global_position.distance_to(hovered.global_position) / 25.0)
		ring.scale = Vector3(wide, 0.3, wide) # flat on the ground


func _update_hover() -> void:
	hovered = null
	if possessed == null and not Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
		hovered = _villager_at(get_viewport().get_mouse_position())
	if hovered == followed:
		hovered = null
	_place_ring()
	Input.set_default_cursor_shape(Input.CURSOR_POINTING_HAND if hovered else Input.CURSOR_ARROW)


# --- Camera and HUD --------------------------------------------------------

func _cam_basis() -> Basis:
	return Basis.from_euler(Vector3(cam_pitch, cam_yaw, 0))


func _update_camera(delta: float) -> void:
	var want: Transform3D
	if possessed:
		var pos := possessed.global_position
		var forward := -possessed.global_transform.basis.z
		if third_person:
			var eye := pos - forward * 4.0 + possessed.at_height(1.0) + Vector3(0, 1.5, 0)
			# Keep the camera out of houses (layer 1).
			var head := pos + possessed.at_height(0.94)
			var hit := get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(head, eye, 1))
			if hit:
				eye = hit.position.move_toward(head, 0.3)
			want = Transform3D(Basis.IDENTITY, eye).looking_at(pos + forward * 3.0 + possessed.at_height(0.94))
		else:
			var eye := pos + possessed.at_height(0.89)
			want = Transform3D(Basis.IDENTITY, eye).looking_at(eye + forward)
	else:
		var move := Vector3(_key(KEY_D) - _key(KEY_A), _key(KEY_SPACE) - _key(KEY_CTRL), _key(KEY_S) - _key(KEY_W))
		var speed := FLY_SPEED * (2.5 if Input.is_physical_key_pressed(KEY_SHIFT) else 1.0)
		if followed:
			follow_offset += move.x * 2.0 * delta
			follow_want = clampf(follow_want + move.z * speed * delta, 3.0, 25.0)
			follow_dist = lerpf(follow_dist, follow_want, 1.0 - exp(-12.0 * delta))
			cam_pitch = clampf(cam_pitch - move.y * delta, -1.45, 0.1)
			cam_yaw = lerp_angle(cam_yaw, followed.rotation.y + follow_offset, minf(4.0 * delta, 1.0))
		elif move != Vector3.ZERO:
			var flat := Basis(Vector3.UP, cam_yaw) * Vector3(move.x, 0, move.z)
			cam_pos += (flat + Vector3(0, move.y, 0)) * speed * delta
			cam_pos.y = maxf(cam_pos.y, 1.0)
		var b := _cam_basis()
		if not followed and zoom_left != 0.0:
			var part := zoom_left * (1.0 - exp(-12.0 * delta))
			zoom_left -= part
			cam_pos -= b.z * part
			cam_pos.y = maxf(cam_pos.y, 1.0)
		if followed:
			cam_pos = followed.global_position + b.z * follow_dist
			cam_pos.y = maxf(cam_pos.y, 1.0)
		want = Transform3D(b, cam_pos)
		if followed and follow_first_person:
			var yaw := followed.rotation.y + follow_offset
			want = Transform3D(Basis(Vector3.UP, yaw), followed.global_position + followed.at_height(0.89))
	blend = minf(blend + delta / 0.35, 1.0)
	camera.global_transform = want if blend >= 1.0 else blend_from.interpolate_with(want, smoothstep(0.0, 1.0, blend))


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
	_update_camera(delta)
	if not checking:
		_update_hover()
	for v in villagers:
		var inside := (v == possessed and not third_person) or (v == followed and follow_first_person)
		v.model.visible = not inside
		if v.label:
			v.label.visible = labels and v != possessed and not inside
	crosshair.visible = possessed != null
	var lines := []
	if possessed:
		lines.append("POSSESSING %s | away %.0f s" % [possessed.title if possessed.title else "a villager", away_time])
		lines.append("W/S walk   Shift run   A/D strafe   mouse turn   V view   F release   Esc free mouse")
	else:
		lines.append("WATCHING | " + ("following %s, heading for %s" % [followed.title if followed.title else "a villager", followed.goal] if followed else "free camera"))
		lines.append("WASD fly   Space/Ctrl up/down   Shift faster   right drag look   wheel zoom   V view")
		lines.append("Click villager: follow   click ground/Esc: stop   F or double click: possess")
	if hovered:
		lines.append("Click: follow %s" % (hovered.title if hovered.title else "this villager"))
	lines.append("")
	lines.append("Seed %d | village %s | placed on attempt %d" % [village_seed, layout.fingerprint(), layout.attempts])
	lines.append("N/B next/previous seed   R same seed again   P villagers: %d   T name labels" % population)
	lines.append("G view after release: %s" % ("same as before" if keep_view else "always third person"))
	lines.append("%d FPS (capped at 60)" % Engine.get_frames_per_second())
	hud.text = "\n".join(lines)


# --- Automatic checks -------------------------------------------------------

# Overhead and eye-level pictures of a few villages.
func _run_shots() -> void:
	DirAccess.make_dir_recursive_absolute("res://results")
	hud.visible = false
	for s in [1, 2, 3, 4, 5, 6]:
		village_seed = s
		_load_village()
		ready_to_run = false # hold the camera still
		camera.look_at_from_position(Vector3(0, 125, 40), Vector3(0, 0, 3))
		for i in 4:
			await get_tree().process_frame
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png("res://results/seed%d.png" % s)
		if s <= 2:
			var c := layout.square_rect.get_center()
			camera.look_at_from_position(Vector3(c.x - 9, 5, c.y + 13), Vector3(c.x + 8, 1, c.y - 8))
			await get_tree().process_frame
			await RenderingServer.frame_post_draw
			get_viewport().get_texture().get_image().save_png("res://results/seed%d_square.png" % s)
	get_tree().quit()


# Possess and release every villager in turn while the rest carry on.
func _run_sim() -> void:
	Engine.time_scale = 4.0
	Engine.max_physics_steps_per_frame = 16
	var stuck := 0
	var jumps := 0
	var off := 0
	var least := INF
	for v in villagers:
		v.walked = 0.0
	var slowest := 0.0
	for v in villagers:
		possess(v)
		autopilot = true
		await get_tree().create_timer(2.5).timeout
		var before := v.position
		var t := Time.get_ticks_usec()
		release()
		slowest = maxf(slowest, (Time.get_ticks_usec() - t) / 1000.0)
		jumps += int(v.position.distance_to(before) > 0.01)
		await get_tree().create_timer(1.0).timeout
		for o in villagers:
			var id := layout.cell(Vector2(o.position.x, o.position.z))
			off += int(layout.grid.is_point_solid(id) and layout.free_cell(Vector2(o.position.x, o.position.z)).distance_to(id) > 2.0)
	for v in villagers:
		least = minf(least, v.walked)
		stuck += int(v.walked < 25.0)
		if v.walked < 25.0:
			print("STUCK %s at %s, heading for %s, path %s, next %d, wait %.1f, stuck %.1f" % [v.title, v.position, v.goal, v.path, v.next, v.wait_left, v.stuck_time])
	print("SIM seed %d: possessed and released %d of %d; jumped on release: %d; out of bounds samples: %d; least walked in 84 s: %.0f m; under 25 m: %d; slowest release: %.1f ms; pocket cells closed: %d" % [village_seed, villagers.size(), population, jumps, off, least, stuck, slowest, layout.pockets])
	get_tree().quit()


# Zoom direction, picking and view carry-over.
func _run_ui() -> void:
	await get_tree().physics_frame
	await get_tree().physics_frame
	var bad := 0
	var before := cam_pos
	_zoom(-1.0)
	await get_tree().create_timer(0.6).timeout
	var moved := (cam_pos - before).dot(-_cam_basis().z)
	bad += int(moved <= 0.0)
	var hits := 0
	var tried := 0
	var hidden := 0
	var others := 0
	var lost := 0
	for v in villagers:
		for y: float in [0.0, 0.5, 0.94, 1.0]: # feet, waist, head, name
			for off in [Vector2.ZERO, Vector2(12, 0)]:
				tried += 1
				var got := _villager_at(camera.unproject_position(v.global_position + v.at_height(y) + Vector3(0, 0.45 if y == 1.0 else 0.0, 0)) + off)
				if got == v:
					hits += 1
				elif got: # someone else is drawn nearer the pointer
					others += 1
				elif not get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(camera.global_position, v.global_position + v.at_height(0.89), 1)).is_empty():
					hidden += 1
				else:
					lost += 1
	follow(villagers[0])
	var dist := follow_want
	_zoom(-1.0)
	bad += int(follow_want >= dist and dist > 3.0)
	follow_first_person = true
	possess(villagers[0])
	bad += int(third_person)
	release()
	bad += int(not follow_first_person) # first person stays first person
	possess(villagers[0])
	keep_view = false
	release()
	bad += int(follow_first_person) # unless switched off
	possess(villagers[0])
	keep_view = true
	release()
	bad += int(follow_first_person) # third person stays third person
	follow(null)
	# Walking and running speed, with real key events.
	villagers[0].position = Vector3(layout.square_rect.get_center().x, 0.9, layout.square_rect.end.y - 5.0)
	villagers[0].rotation.y = 0.0
	possess(villagers[0])
	var speeds := []
	for shift in [false, true]:
		for key: Key in ([KEY_W, KEY_SHIFT] if shift else [KEY_W]):
			_press(key, true)
		await get_tree().physics_frame
		var from := villagers[0].position
		var ticks := Engine.get_physics_frames()
		await get_tree().create_timer(1.0).timeout
		speeds.append(snappedf(from.distance_to(villagers[0].position) * 60.0 / (Engine.get_physics_frames() - ticks), 0.1))
	_press(KEY_W, false)
	_press(KEY_SHIFT, false)
	release()
	print("UI: children %d of %d" % [villagers.filter(func(v: Villager) -> bool: return v.child).size(), villagers.size()])
	print("UI: walk and run speed %s m/s" % [speeds])
	# A picture of the ring, seen from close by.
	var v := villagers[0]
	var eye := v.global_position + Vector3(3, 2.5, 5)
	ready_to_run = false
	camera.look_at_from_position(eye, v.global_position)
	hovered = v
	_place_ring()
	await get_tree().process_frame
	if DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().get_region(Rect2i(560, 200, 800, 700)).save_png("res://results/ring.png")
	print("viewport %s" % get_viewport().get_visible_rect().size)
	print("UI: wheel up moved the free camera %.1f m forward; clicks that found the villager aimed at: %d of %d, another one nearer the pointer: %d, hidden by a house: %d, missed: %d; failures: %d" % [moved, hits, tried, others, hidden, lost, bad])
	get_tree().quit()


# Portraits of the first 20 villagers on one sheet.
func _run_thumbs() -> void:
	DirAccess.make_dir_recursive_absolute("res://results/villagers")
	var size := Vector2i(256, 320)
	var sheet := Image.create(size.x * 5, size.y * 4, false, Image.FORMAT_RGB8)
	for i in 20:
		var v := villagers[i]
		var view := SubViewport.new()
		view.size = size
		view.own_world_3d = true
		view.msaa_3d = Viewport.MSAA_4X
		view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		add_child(view)
		var env := WorldEnvironment.new()
		env.environment = Environment.new()
		env.environment.background_mode = Environment.BG_COLOR
		env.environment.background_color = Color(0.8, 0.84, 0.86)
		env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		env.environment.ambient_light_color = Color(0.6, 0.6, 0.65)
		view.add_child(env)
		var sun := DirectionalLight3D.new()
		sun.rotation_degrees = Vector3(-40, 150, 0) # villagers face -Z
		view.add_child(sun)
		var holder := Node3D.new()
		view.add_child(holder)
		var mesh: MeshInstance3D = _body_of(v).build(holder).mesh
		mesh.get_parent().get_parent().scale = Vector3.ONE * v.tall
		mesh.set_surface_override_material(1, v.mesh.get_surface_override_material(1))
		var cam := Camera3D.new()
		view.add_child(cam)
		cam.fov = 40
		cam.look_at_from_position(Vector3(1.1, 0.5, -3.1), Vector3(0, -0.1, 0))
		var title := Label.new()
		title.text = v.title
		title.add_theme_font_size_override("font_size", 28)
		title.add_theme_color_override("font_color", Color(0.1, 0.1, 0.1))
		title.position = Vector2(12, 6)
		view.add_child(title)
		for f in 3:
			await get_tree().process_frame
		await RenderingServer.frame_post_draw
		var image := view.get_texture().get_image()
		image.convert(Image.FORMAT_RGB8)
		image.save_png("res://results/villagers/%02d_%s.png" % [i + 1, v.title])
		sheet.blit_rect(image, Rect2i(Vector2i.ZERO, size), Vector2i(i % 5, i / 5) * size)
		view.queue_free()
	sheet.save_png("res://results/villagers.png")
	get_tree().quit()


func _press(key: Key, down: bool) -> void:
	var e := InputEventKey.new()
	e.physical_keycode = key
	e.keycode = key
	e.pressed = down
	Input.parse_input_event(e)


# Seeds 1 to 20 from above, on one sheet and one file each.
func _run_villages() -> void:
	DirAccess.make_dir_recursive_absolute("res://results/villages")
	labels = false
	crosshair.visible = false
	ring.visible = false
	hud.add_theme_font_size_override("font_size", 44)
	var side := 480
	var sheet := Image.create(side * 5, side * 4, false, Image.FORMAT_RGB8)
	for i in 20:
		village_seed = i + 1
		_load_village()
		ready_to_run = false # hold the camera still
		for v in villagers:
			v.label.visible = false
		camera.projection = Camera3D.PROJECTION_ORTHOGONAL
		camera.size = 154.0
		camera.look_at_from_position(Vector3(0, 150, 70), Vector3.ZERO)
		var screen := Vector2i(get_viewport().get_visible_rect().size)
		hud.text = "Seed %d" % village_seed
		hud.position = Vector2((screen.x - screen.y) / 2.0 + 24, 12)
		for f in 3:
			await get_tree().process_frame
		await RenderingServer.frame_post_draw
		var image := get_viewport().get_texture().get_image()
		image = image.get_region(Rect2i((screen.x - screen.y) / 2, 0, screen.y, screen.y))
		image.convert(Image.FORMAT_RGB8)
		image.save_png("res://results/villages/seed%02d.png" % village_seed)
		image.resize(side, side, Image.INTERPOLATE_LANCZOS)
		sheet.blit_rect(image, Rect2i(0, 0, side, side), Vector2i(i % 5, i / 5) * side)
	sheet.save_png("res://results/villages.png")
	# The dam and mill from close by.
	hud.visible = false
	camera.projection = Camera3D.PROJECTION_PERSPECTIVE
	for s in [1, 2]:
		village_seed = s
		_load_village()
		ready_to_run = false
		var x := layout.stream_x(layout.dam_z)
		camera.look_at_from_position(Vector3(x + 38, 16, layout.dam_z + layout.flow * 32), Vector3(x + 6, 0, layout.dam_z - layout.flow * 2))
		for f in 3:
			await get_tree().process_frame
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png("res://results/dam%d.png" % s)
	get_tree().quit()
