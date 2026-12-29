# PROTOTYPE, throwaway. A generated stand-in for a real character: a 49-bone
# skeleton, a skinned mesh of a few thousand vertices in three materials, and
# idle/walk animations on every bone, blended by an AnimationTree.
extends RefCounted

var bones := [] # [name, parent index, offset from parent, segment end, radius, surface]
var mesh: ArrayMesh
var skin: Skin
var library := AnimationLibrary.new()
var tree_root: AnimationNodeBlendTree
var woman := false # or a girl: narrower build and a skirt
var child := false # bigger head, plain chest; whoever builds it scales it down


func _init(is_woman := false, is_child := false) -> void:
	woman = is_woman
	child = is_child
	_define_bones()
	_build_mesh()
	library.add_animation("idle", _animation(2.0, 0.04))
	library.add_animation("walk", _animation(1.0, 0.6))
	tree_root = AnimationNodeBlendTree.new()
	for n in ["idle", "walk"]:
		var node := AnimationNodeAnimation.new()
		node.animation = n
		tree_root.add_node(n, node)
	tree_root.add_node("blend", AnimationNodeBlend2.new())
	tree_root.connect_node("blend", 0, "idle")
	tree_root.connect_node("blend", 1, "walk")
	tree_root.connect_node("output", 0, "blend")


func _bone(n: String, parent: int, offset: Vector3, end: Vector3, radius: float, surface: int) -> int:
	bones.append([n, parent, offset, end, radius, surface])
	return bones.size() - 1


func _define_bones() -> void:
	var hips := _bone("hips", -1, Vector3(0, 0.95, 0), Vector3(0, 0.15, 0), 0.14, 2)
	var spine := _bone("spine", hips, Vector3(0, 0.15, 0), Vector3(0, 0.2, 0), 0.15, 1)
	var chest := _bone("chest", spine, Vector3(0, 0.2, 0), Vector3(0, 0.25, 0), 0.155 if woman else 0.18, 1)
	var neck := _bone("neck", chest, Vector3(0, 0.25, 0), Vector3(0, 0.08, 0), 0.05, 0)
	_bone("head", neck, Vector3(0, 0.08, 0), Vector3(0, 0.27 if child else 0.22, 0), 0.145 if child else 0.11, 0)
	for s in [-1.0, 1.0]:
		var side := "l" if s < 0 else "r"
		var reach := 0.1 if woman else 0.12
		var shoulder := _bone("shoulder_" + side, chest, Vector3(s * (0.08 if woman else 0.1), 0.2, 0), Vector3(s * reach, 0, 0), 0.048 if woman else 0.06, 1)
		var upper := _bone("upperarm_" + side, shoulder, Vector3(s * reach, 0, 0), Vector3(0, -0.28, 0), 0.045 if woman else 0.055, 1)
		var fore := _bone("forearm_" + side, upper, Vector3(0, -0.28, 0), Vector3(0, -0.26, 0), 0.045, 0)
		var hand := _bone("hand_" + side, fore, Vector3(0, -0.26, 0), Vector3(0, -0.08, 0), 0.04, 0)
		for f in 5:
			var parent := hand
			for j in 3:
				var off := Vector3((f - 2) * 0.018, -0.08, 0) if j == 0 else Vector3(0, -0.03, 0)
				parent = _bone("finger_%s_%d_%d" % [side, f, j], parent, off, Vector3(0, -0.03, 0), 0.009, 0)
		var thigh := _bone("thigh_" + side, hips, Vector3(s * 0.1, 0, 0), Vector3(0, -0.44, 0), 0.085, 2)
		var shin := _bone("shin_" + side, thigh, Vector3(0, -0.44, 0), Vector3(0, -0.44, 0), 0.065, 2)
		_bone("foot_" + side, shin, Vector3(0, -0.44, 0), Vector3(0, -0.05, -0.18), 0.055, 2)


func _global_rest(i: int) -> Vector3:
	var p := Vector3.ZERO
	while i >= 0:
		p += bones[i][2]
		i = bones[i][1]
	return p


func _build_mesh() -> void:
	mesh = ArrayMesh.new()
	var colors := [Color(0.85, 0.66, 0.52), Color(0.3, 0.45, 0.7), Color(0.35, 0.28, 0.2), Color(0.5, 0.32, 0.26)]
	for surface in (4 if woman else 3):
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for i in bones.size():
			var b: Array = bones[i]
			if b[5] != surface:
				continue
			var seg: Vector3 = b[3]
			var tiny: bool = b[4] < 0.02
			var cyl := CylinderMesh.new()
			cyl.top_radius = b[4]
			cyl.bottom_radius = b[4]
			cyl.height = seg.length()
			cyl.radial_segments = 6 if tiny else 16
			cyl.rings = 1 if tiny else 7
			var arrays := cyl.get_mesh_arrays()
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
			var rot := Basis(Quaternion(Vector3.UP, seg.normalized()))
			var start := _global_rest(i)
			var parent: int = maxi(b[1], 0)
			for idx in arrays[Mesh.ARRAY_INDEX]:
				# Vertices near the joint blend with the parent bone, as real skins do.
				var along: float = clampf(verts[idx].y / cyl.height + 0.5, 0.0, 1.0)
				var w: float = lerpf(0.5, 1.0, clampf(along * 2.0, 0.0, 1.0))
				st.set_bones(PackedInt32Array([i, parent, 0, 0]))
				st.set_weights(PackedFloat32Array([w, 1.0 - w, 0.0, 0.0]))
				st.set_normal(rot * normals[idx])
				st.add_vertex(start + seg * 0.5 + rot * verts[idx])
		if woman and not child and surface == 1:
			_add_chest(st)
		if surface == 3:
			_add_skirt(st)
		st.index()
		var mat := StandardMaterial3D.new()
		mat.albedo_color = colors[surface]
		if surface == 3:
			mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		st.set_material(mat)
		st.commit(mesh)


func _index_of(bone: String) -> int:
	return bones.find_custom(func(b: Array) -> bool: return b[0] == bone)


func _add_chest(st: SurfaceTool) -> void:
	var chest := _index_of("chest")
	var ball := SphereMesh.new()
	ball.radius = 0.07
	ball.height = 0.14
	ball.radial_segments = 16
	ball.rings = 8
	var arrays := ball.get_mesh_arrays()
	for s in [-1.0, 1.0]:
		for idx in arrays[Mesh.ARRAY_INDEX]:
			st.set_bones(PackedInt32Array([chest, 0, 0, 0]))
			st.set_weights(PackedFloat32Array([1, 0, 0, 0]))
			st.set_normal(arrays[Mesh.ARRAY_NORMAL][idx])
			st.add_vertex(_global_rest(chest) + Vector3(s * 0.068, 0.1, -0.115) + arrays[Mesh.ARRAY_VERTEX][idx])


# Hangs from the hips to below the knee; the hem partly follows the thighs.
func _add_skirt(st: SurfaceTool) -> void:
	var hips := _index_of("hips")
	var cone := CylinderMesh.new()
	cone.top_radius = 0.155
	cone.bottom_radius = 0.31
	cone.height = 0.75
	cone.cap_top = false
	cone.cap_bottom = false
	cone.radial_segments = 24
	cone.rings = 8
	var arrays := cone.get_mesh_arrays()
	for idx in arrays[Mesh.ARRAY_INDEX]:
		var v: Vector3 = arrays[Mesh.ARRAY_VERTEX][idx]
		var follow := (0.5 - v.y / cone.height) * 0.6
		var right := clampf(v.x / 0.3 + 0.5, 0.0, 1.0)
		st.set_bones(PackedInt32Array([hips, _index_of("thigh_l"), _index_of("thigh_r"), 0]))
		st.set_weights(PackedFloat32Array([1.0 - follow, follow * (1.0 - right), follow * right, 0]))
		st.set_normal(arrays[Mesh.ARRAY_NORMAL][idx])
		st.add_vertex(v + Vector3(0, 1.1 - cone.height / 2.0, 0))


func _animation(length: float, amplitude: float) -> Animation:
	var a := Animation.new()
	a.length = length
	a.loop_mode = Animation.LOOP_LINEAR
	for i in bones.size():
		var n: String = bones[i][0]
		var t := a.add_track(Animation.TYPE_ROTATION_3D)
		a.track_set_path(t, NodePath("Skeleton:" + n))
		var swing := 0.08
		if n.begins_with("thigh") or n.begins_with("upperarm"):
			swing = 1.0
		elif n.begins_with("shin") or n.begins_with("forearm"):
			swing = 0.6
		var phase := PI if n.ends_with("_l") else 0.0
		if n.begins_with("upperarm") or n.begins_with("forearm"):
			phase += PI
		for k in 9:
			var at := length * k / 8.0
			var angle := sin(TAU * k / 8.0 + phase) * amplitude * swing
			a.rotation_track_insert_key(t, at, Quaternion(Vector3.RIGHT, angle))
	return a


# Adds Skeleton, mesh, AnimationPlayer and AnimationTree under `parent`.
func build(parent: Node3D) -> Dictionary:
	var model := Node3D.new()
	model.position.y = -0.9
	parent.add_child(model)
	var skeleton := Skeleton3D.new()
	skeleton.name = "Skeleton"
	for b in bones:
		var i := skeleton.add_bone(b[0])
		if b[1] >= 0:
			skeleton.set_bone_parent(i, b[1])
		skeleton.set_bone_rest(i, Transform3D(Basis.IDENTITY, b[2]))
	skeleton.reset_bone_poses()
	model.add_child(skeleton)
	if skin == null:
		skin = skeleton.create_skin_from_rest_transforms()
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.skin = skin
	skeleton.add_child(mi)
	mi.skeleton = NodePath("..")
	var player := AnimationPlayer.new()
	player.name = "Player"
	model.add_child(player)
	player.add_animation_library("", library)
	var tree := AnimationTree.new()
	tree.tree_root = tree_root
	model.add_child(tree)
	tree.anim_player = NodePath("../Player")
	tree.active = true
	tree.advance(randf() * 2.0) # so they do not walk in lockstep
	return {"mesh": mi, "tree": tree}
