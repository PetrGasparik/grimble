# PROTOTYPE, throwaway. Turns a layout into plain shapes and colliders.
extends RefCounted

const Layout := preload("res://layout.gd")


static func build(l: Layout) -> Node3D:
	var root := Node3D.new()
	_ground(root, l)
	var water := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(150, 150)
	water.mesh = plane
	water.position.y = -1.5
	water.material_override = _mat(Color(0.2, 0.4, 0.55), 0.15)
	root.add_child(water)
	_flat(root, l.square, 0.05, Color(0.62, 0.54, 0.4))
	for road in l.roads:
		_flat(root, l.ribbon(road, 4.0), 0.04, Color(0.58, 0.49, 0.35))
	for path in l.paths:
		_flat(root, l.ribbon(path, 1.8), 0.03, Color(0.55, 0.48, 0.34))
	for f in l.fields:
		_flat(root, f, 0.06, Color(0.42, 0.3, 0.17))
		for i in 10: # furrows
			var a := (i + 0.25) / 10.0
			var b := (i + 0.7) / 10.0
			_flat(root, PackedVector2Array([f[0].lerp(f[1], a), f[0].lerp(f[1], b), f[3].lerp(f[2], b), f[3].lerp(f[2], a)]), 0.08, Color(0.62, 0.56, 0.24))
	for b in l.buildings:
		_building(root, b)
	# Wooden sluice in the pond, with a plank to the dam.
	var x := l.stream_x(l.dam_z)
	_piece(root, _box(Vector3(1, 2.6, 1)), Vector3(x, -0.9, l.dam_z - l.flow * 2.0), Color(0.35, 0.24, 0.14))
	_piece(root, _box(Vector3(0.6, 0.1, 5)), Vector3(x, 0.1, l.dam_z + l.flow * 0.8), Color(0.45, 0.33, 0.2))
	# Invisible walls: villagers stay at the top of the bank and on the map.
	var edge := PackedVector2Array()
	for z in range(-75, 76):
		edge.append(Vector2(l.bank_top(z), z))
	edge.append_array([Vector2(74.5, 75), Vector2(74.5, -75)])
	for i in edge.size() - 1:
		_wall(root, edge[i], edge[i + 1])
	for z in [-74.5, 74.5]:
		_wall(root, Vector2(-75, z), Vector2(75, z))
	return root


static func _mat(color: Color, roughness := 1.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = roughness
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


static func _ground(root: Node3D, l: Layout) -> void:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var index := PackedInt32Array()
	var columns := PackedFloat32Array() # fine by the water, coarse where it is flat
	for i in 121:
		columns.append(-75.0 + i * 0.5)
	for i in 9:
		columns.append(-5.0 + i * 10.0)
	var n := columns.size()
	var rows := 301
	for iz in rows:
		var z := iz * 0.5 - 75.0
		for ix in n:
			var x := columns[ix]
			var h := l.height(x, z) if x <= -15.0 else 0.0
			verts.append(Vector3(x, h, z))
			normals.append(Vector3.UP if h == 0.0 else Vector3(h - l.height(x + 0.5, z), 0.5, h - l.height(x, z + 0.5)).normalized())
			colors.append(Color(0.36, 0.53, 0.27).lerp(Color(0.3, 0.38, 0.2), clampf(-h / 1.6, 0, 1)))
			if ix < n - 1 and iz < rows - 1:
				var i := iz * n + ix
				index.append_array([i, i + 1, i + n, i + 1, i + n + 1, i + n])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = index
	var m := _mat(Color.WHITE)
	m.vertex_color_use_as_albedo = true
	_mesh(root, arrays, m)


static func _mesh(root: Node3D, arrays: Array, m: Material) -> void:
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mi := MeshInstance3D.new()
	mi.mesh = am
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(mi)


static func _flat(root: Node3D, poly: PackedVector2Array, y: float, color: Color) -> void:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	for p in poly:
		verts.append(Vector3(p.x, y, p.y))
		normals.append(Vector3.UP)
	# Clockwise seen from above is the front face; the wrong way round flips the normal.
	var index := Geometry2D.triangulate_polygon(poly)
	for i in range(0, index.size(), 3):
		var a := poly[index[i]]
		if (poly[index[i + 1]] - a).cross(poly[index[i + 2]] - a) < 0.0:
			var swap := index[i + 1]
			index[i + 1] = index[i + 2]
			index[i + 2] = swap
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = index
	_mesh(root, arrays, _mat(color))


static func _wall(root: Node3D, a: Vector2, b: Vector2) -> void:
	var body := StaticBody3D.new()
	body.collision_layer = 4
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.4, 4, a.distance_to(b) + 0.4)
	shape.shape = box
	body.add_child(shape)
	body.position = Vector3((a.x + b.x) / 2.0, 1, (a.y + b.y) / 2.0)
	body.rotation.y = atan2(b.x - a.x, b.y - a.y)
	root.add_child(body)


static func _piece(parent: Node3D, mesh: PrimitiveMesh, pos: Vector3, color: Color) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	mi.material_override = _mat(color)
	parent.add_child(mi)
	return mi


static func _box(size: Vector3) -> BoxMesh:
	var b := BoxMesh.new()
	b.size = size
	return b


static func _building(root: Node3D, b: Dictionary) -> void:
	var walls: Color = {"mill": Color(0.6, 0.6, 0.58), "smithy": Color(0.4, 0.38, 0.38), "reeve": Color(0.93, 0.87, 0.72)}.get(b.kind, Color(0.82, 0.74, 0.6))
	var roof: Color = {"mill": Color(0.4, 0.3, 0.2), "smithy": Color(0.25, 0.23, 0.23), "reeve": Color(0.62, 0.25, 0.16)}.get(b.kind, Color(0.6, 0.48, 0.25))
	var yaw := atan2(b.face.x, b.face.y) # local +Z is the front
	for i in b.parts.size():
		var part: Dictionary = b.parts[i]
		var s := Vector3(part.size.x, part.h, part.size.y)
		var body := StaticBody3D.new()
		body.position = Vector3(part.pos.x, 0, part.pos.y)
		body.rotation.y = yaw
		root.add_child(body)
		var shape := CollisionShape3D.new()
		var bs := BoxShape3D.new()
		bs.size = s
		shape.shape = bs
		shape.position.y = s.y / 2.0
		body.add_child(shape)
		var deep := 3.0 if b.kind == "mill" else 0.0 # foundations down the bank
		_piece(body, _box(s + Vector3(0, deep, 0)), Vector3(0, (s.y - deep) / 2.0, 0), walls)
		var prism := PrismMesh.new()
		var wing := s.z > s.x
		prism.size = Vector3(minf(s.x, s.z) + 0.8, 2.2, maxf(s.x, s.z) + 0.6)
		var top := _piece(body, prism, Vector3(0, s.y + 1.1, 0), roof)
		top.rotation.y = 0.0 if wing else PI / 2.0
		var occ := OccluderInstance3D.new()
		var ob := BoxOccluder3D.new()
		ob.size = s
		occ.occluder = ob
		occ.position.y = s.y / 2.0
		body.add_child(occ)
		if i == 0:
			_piece(body, _box(Vector3(1.1, 2.1, 0.1)), Vector3(0, 1.05, s.z / 2.0 + 0.03), Color(0.25, 0.16, 0.1))
			if b.kind == "mill":
				var wheel := CylinderMesh.new()
				wheel.top_radius = 2.2
				wheel.bottom_radius = 2.2
				wheel.height = 0.9
				_piece(body, wheel, Vector3(0, 0.2, -s.z / 2.0 - 0.6), Color(0.35, 0.24, 0.14)).rotation.x = PI / 2.0
			if b.kind == "smithy":
				_piece(body, _box(Vector3(1.1, 4, 1.1)), Vector3(s.x / 2.0 - 1.0, 3.6, -1), Color(0.3, 0.28, 0.28))
	if b.kind == "reeve": # tavern pole at the mouth of the yard
		var at: Vector2 = b.pos + b.face * (b.size.y / 2.0 - 0.5) + b.face.orthogonal() * 3.2
		var pole := Node3D.new()
		pole.position = Vector3(at.x, 0, at.y)
		pole.rotation.y = yaw
		root.add_child(pole)
		_piece(pole, _box(Vector3(0.18, 5, 0.18)), Vector3(0, 2.5, 0), Color(0.35, 0.24, 0.14))
		_piece(pole, _box(Vector3(1.0, 0.8, 0.1)), Vector3(0.6, 4.3, 0), Color(0.75, 0.15, 0.12))
