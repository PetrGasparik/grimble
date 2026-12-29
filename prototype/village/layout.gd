# PROTOTYPE, throwaway. Village layout from a seed, by the rules agreed in #15.
# Pure data: no nodes. Vector2 is (x, z) on the ground, in metres.
extends RefCounted

const HALF := 75.0
const CELL := 0.5
const N := 300 # cells per side
const BANK := 8.0 # beside the pond; 5 m along the stream
const DAM_FACE := 3.0 # slope from the water up to the top of the dam
const DAM_BACK := 7.0 # where the dam top ends, measured from the water
const DITCH := 1.2 # half width of the outflow
const OPEN_COST := 2.2 # roads cost 1, so walking a road is worth a detour
const MAX_ATTEMPTS := 300

var village_seed := 0
var attempts := 0
var why := {} # reason -> how many attempts it rejected
var error := ""
var pockets := 0 # cells closed because nobody could reach them

# Water, shaped like Czech village ponds on the map: a stream comes in at the
# narrow end, the pond widens down to a straight dam, and a narrower stream runs
# on below it to the edge of the map.
var pond_z := 0.0 # level with the middle of the square
var flow := 1.0 # which way along z the water runs
var dam_z := 0.0
var pond_len := 0.0
var pond_reach := 0.0
var stream := [0.0, 0.0, 0.0, 0.0] # amplitude, frequency, two phases

var square := PackedVector2Array()
var square_rect := Rect2()
var roads: Array[PackedVector2Array] = [] # centre lines
var paths: Array[PackedVector2Array] = []
var fields: Array[PackedVector2Array] = []
var buildings: Array[Dictionary] = [] # kind, pos, face, size, plot, parts, door
var places: Array[Dictionary] = [] # name, pos: everything that must be reachable
var grid: AStarGrid2D

var rng := RandomNumberGenerator.new()


func generate(s: int) -> bool:
	village_seed = s
	for a in MAX_ATTEMPTS:
		attempts = a + 1
		rng.seed = s * 1000 + a # fixed order of retries: same seed, same village
		error = _try()
		if error == "":
			return true
		why[error] = why.get(error, 0) + 1
	return false


func _try() -> String:
	square.clear()
	for list in [roads, paths, fields, buildings, places]:
		list.clear()
	_water()
	_square()
	var e := _roads_and_fields()
	if e:
		return e
	_mill()
	e = _houses()
	if e:
		return e
	e = _smithy()
	if e:
		return e
	_build_grid()
	e = _side_paths()
	if e:
		return e
	return _check()


# --- 2. Water ---------------------------------------------------------------

func _water() -> void:
	pond_z = rng.randf_range(-10, 10)
	flow = 1.0 if rng.randf() < 0.5 else -1.0
	dam_z = pond_z + flow * rng.randf_range(8, 15)
	pond_len = rng.randf_range(36, 52)
	pond_reach = rng.randf_range(18, 26)
	if rng.randf() >= 0.5: # unused draws, kept so seeds still give the villages already looked at
		rng.randf()
	stream = [rng.randf_range(1, 3.5), rng.randf_range(0.05, 0.1), rng.randf_range(0, TAU), rng.randf_range(0, TAU)]


# Metres below the waterline of the dam; negative is up the pond.
func below_dam(z: float) -> float:
	return (z - dam_z) * flow


# 1 at the dam, easing to 0 where the stream comes in.
func _pond(z: float) -> float:
	var t := clampf(-below_dam(z) / pond_len, 0.0, 1.0)
	return (0.5 + 0.5 * cos(PI * t)) * (1.0 + 0.06 * sin(z * 0.3 + stream[3]) * smoothstep(0.0, 0.3, t))


func stream_x(z: float) -> float:
	return -54.0 + stream[0] * sin(z * stream[1] + stream[2])


# Rounded corner where the side of the pond meets the dam.
func _corner(z: float) -> float:
	var t := clampf(1.0 + below_dam(z) / 5.0, 0.0, 1.0)
	return 5.0 * (1.0 - sqrt(1.0 - t * t))


func shore_east(z: float) -> float:
	return stream_x(z) + 1.8 + pond_reach * _pond(z) - _corner(z)


func shore_west(z: float) -> float:
	return stream_x(z) - 1.8 - 0.4 * pond_reach * _pond(z) + _corner(z)


func _bank(z: float) -> float:
	return lerpf(5.0, BANK, clampf(_pond(z), 0.0, 1.0))


# The western limit of where people can walk.
func bank_top(z: float) -> float:
	var u := below_dam(z)
	if u <= DAM_FACE:
		return shore_east(z) + _bank(z)
	if u < DAM_BACK: # along the top of the dam
		return shore_west(dam_z)
	return stream_x(z) + DITCH + DAM_FACE


func height(x: float, z: float) -> float:
	var u := below_dam(z)
	# Distances as shares of the bank: 0 at the waterline, 1 at the top.
	var side := maxf(x - shore_east(z), shore_west(z) - x) / _bank(z)
	var pond := maxf(side, u / DAM_FACE) if u < 0.0 else Vector2(maxf(side, 0.0), u / DAM_FACE).length()
	var ditch := maxf(absf(x - stream_x(z)) - DITCH, DAM_BACK + DAM_FACE - u) / DAM_FACE
	return minf(_slope(pond, 2.6), _slope(ditch, 1.2))


func _slope(share: float, deep: float) -> float:
	if share < 0.0:
		return -1.5 - minf(-share * deep, 1.2)
	return -1.5 * (1.0 - smoothstep(0.0, 1.0, share))


# --- 3. Square --------------------------------------------------------------

func _square() -> void:
	var size := Vector2(rng.randf_range(23, 27), rng.randf_range(28, 32))
	var top := pond_z - size.y / 2.0
	var left := -INF
	for i in 33:
		left = maxf(left, bank_top(top + size.y * i / 32.0))
	square_rect = Rect2(left + 1.0, top, size.x, size.y)
	var r := square_rect
	for c in [r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)]:
		square.append(c + Vector2(rng.randf_range(0, 1.5), rng.randf_range(-1, 1)))


# --- 4. Roads and fields ----------------------------------------------------

func _roads_and_fields() -> String:
	var a := rng.randf_range(-85, 85)
	var b := rng.randf_range(a + 60, a + 110)
	if b > 85.0: # at least 60 degrees apart, both away from the water
		b = a - (b - a)
	if b < -85.0:
		return "roads too close"
	for angle: float in [a, b]:
		var dir := Vector2.from_angle(deg_to_rad(angle))
		var c := square_rect.get_center()
		var half := square_rect.size / 2.0
		var out := minf(half.x / maxf(absf(dir.x), 0.001), half.y / maxf(absf(dir.y), 0.001))
		var length := rng.randf_range(42, 54)
		var bend := rng.randf_range(-6, 6)
		var wiggle := rng.randf_range(-2.5, 2.5)
		var road := PackedVector2Array()
		for i in 13:
			var t := i / 12.0
			road.append(c + dir * (out - 1.0 + length * t) + dir.orthogonal() * (bend * sin(PI * t) + wiggle * sin(TAU * t)))
		roads.append(road)
		var field := _rect(road[-1] + dir * 8.0, dir, Vector2(rng.randf_range(22, 28), 16))
		if not _on_land(field):
			return "field off the map"
		fields.append(field)
	for i in 2:
		if not _clear(fields[i], [fields[1 - i], ribbon(roads[1 - i], 4.0)], 3.0):
			return "fields collide"
	return ""


# --- 5-7. Buildings ---------------------------------------------------------

func _building(kind: String, pos: Vector2, face: Vector2, size: Vector2) -> Dictionary:
	var side := face.orthogonal()
	var parts := [{"pos": pos, "size": size, "h": 3.0}]
	var door := pos + face * (size.y / 2.0 + 1.3)
	if kind == "reeve": # main house at the back, two wings, yard open to the square
		parts = [{"pos": pos - face * (size.y / 2.0 - 3.0), "size": Vector2(size.x, 6), "h": 4.0}]
		for s in [-1.0, 1.0]:
			parts.append({"pos": pos + side * s * (size.x / 2.0 - 2.0) + face * 3.0, "size": Vector2(4, size.y - 6.0), "h": 2.6})
		door = pos + face * (6.0 - size.y / 2.0 + 1.3)
	return {"kind": kind, "pos": pos, "face": face, "size": size, "parts": parts, "door": door, "plot": _rect(pos, face, size)}


# Just below the dam, with its wheel in the outflow.
func _mill() -> void:
	var z := dam_z + flow * 15.0
	buildings.append(_building("mill", Vector2(stream_x(z) + 1.8 + 3.5, z), Vector2.RIGHT, Vector2(8, 7)))


func _houses() -> String:
	for i in 6:
		var kind := "reeve" if i == 0 else "house"
		var placed := false
		for t in 120:
			var size := Vector2(14, 13) if i == 0 else Vector2(rng.randf_range(5.5, 7), rng.randf_range(7, 9.5)) # gable end to the square
			var out: Vector2 = [Vector2.UP, Vector2.RIGHT, Vector2.DOWN][rng.randi() % 3]
			var half := square_rect.size / 2.0
			var along := Vector2(absf(out.y), absf(out.x))
			var reach := half.dot(along) - (3.0 if i > 0 else 7.0)
			var pos := square_rect.get_center() + out * (half.dot(out.abs()) + rng.randf_range(1.0, 3.5) + size.y / 2.0)
			pos += along * rng.randf_range(-reach, reach + 3.0)
			var h := _building(kind, pos, (-out).rotated(deg_to_rad(rng.randf_range(-7, 7))), size)
			if _on_land(h.plot) and _clear(h.plot, _taken(), 1.2):
				buildings.append(h)
				placed = true
				break
		if not placed:
			return "no plot for the %s" % kind
	return ""


func _smithy() -> String:
	var best := {}
	var best_distance := INF
	var c := square_rect.get_center()
	for t in 150:
		var pos := c + Vector2.from_angle(rng.randf_range(-PI, PI)) * rng.randf_range(18, 48)
		if pos.distance_to(c) >= best_distance:
			continue
		var b := _building("smithy", pos, (c - pos).normalized(), Vector2(7, 6))
		if not _on_land(b.plot) or not _clear(b.plot, _taken(), 1.5):
			continue
		if buildings.all(func(o: Dictionary) -> bool: return gap(b.plot, o.plot) >= (8.0 if o.kind == "mill" else 15.0)):
			best = b
			best_distance = pos.distance_to(c)
	if best.is_empty():
		return "no place for the smithy"
	buildings.append(best)
	return ""


func _taken() -> Array:
	var taken := [square, ribbon(roads[0], 4.0), ribbon(roads[1], 4.0), fields[0], fields[1]]
	for b in buildings:
		taken.append(b.plot)
	return taken


# --- 9-10. Walking ----------------------------------------------------------

func _build_grid() -> void:
	grid = AStarGrid2D.new()
	grid.region = Rect2i(0, 0, N, N)
	grid.cell_size = Vector2(CELL, CELL)
	grid.offset = Vector2(CELL / 2.0 - HALF, CELL / 2.0 - HALF)
	grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	grid.default_compute_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	grid.default_estimate_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	grid.update()
	grid.fill_weight_scale_region(grid.region, OPEN_COST)
	for iz in N: # everything west of the bank top is out of bounds
		var edge := bank_top(iz * CELL + CELL / 2.0 - HALF) + 0.6
		grid.fill_solid_region(Rect2i(0, iz, ceili((edge + HALF) / CELL), 1))
	for r in [Rect2i(0, 0, N, 3), Rect2i(0, N - 3, N, 3), Rect2i(N - 3, 0, 3, N)]:
		grid.fill_solid_region(r)
	_paint(square, false)
	for road in roads:
		_paint(ribbon(road, 4.0), false)
	for b in buildings:
		for part in b.parts:
			_paint(_rect(part.pos, b.face, part.size + Vector2(1.3, 1.3)), true)


func _paint(poly: PackedVector2Array, solid: bool) -> void:
	var box := Rect2(poly[0], Vector2.ZERO)
	for p in poly:
		box = box.expand(p)
	var from := cell(box.position)
	var to := cell(box.end)
	for x in range(from.x, to.x + 1):
		for z in range(from.y, to.y + 1):
			var id := Vector2i(x, z)
			if Geometry2D.is_point_in_polygon(grid.get_point_position(id), poly):
				if solid:
					grid.set_point_solid(id)
				else:
					grid.set_point_weight_scale(id, 1.0)


func cell(p: Vector2) -> Vector2i:
	return Vector2i(((p + Vector2(HALF, HALF)) / CELL).floor()).clampi(0, N - 1)


func _side_paths() -> String:
	for kind in ["mill", "smithy"]:
		var b: Dictionary = buildings.filter(func(o: Dictionary) -> bool: return o.kind == kind)[0]
		var ids := grid.get_id_path(cell(b.door), cell(square_rect.get_center()))
		if ids.is_empty():
			return "%s cut off" % kind
		var last := 0 # stop where it meets a road, the square or another path
		while last < ids.size() - 1 and grid.get_point_weight_scale(ids[last]) > 1.0:
			last += 1
		var line := walk(b.door, grid.get_point_position(ids[last]))
		line.insert(0, b.door - b.face * 1.3)
		paths.append(line)
		_paint(ribbon(line, 1.8), false)
	return ""


func _check() -> String:
	var house := 0
	for b in buildings:
		var title: String = {"mill": "the mill", "smithy": "the smithy", "reeve": "the tavern"}.get(b.kind, "")
		if title == "":
			house += 1
			title = "house %d" % house
		places.append({"name": title, "pos": b.door})
	for i in 2:
		places.append({"name": "field %d" % (i + 1), "pos": (fields[i][0] + fields[i][2]) / 2.0})
	var from := cell(square_rect.get_center())
	for p in places:
		if grid.is_point_solid(cell(p.pos)) or grid.get_id_path(from, cell(p.pos)).is_empty():
			return "%s cannot be reached" % p.name
	_close_pockets(from)
	return ""


# Free cells nobody can walk to (slivers between a wall and the bank, say) would
# trap whoever starts there, so they count as solid.
func _close_pockets(from: Vector2i) -> void:
	var seen := PackedByteArray()
	seen.resize(N * N)
	var queue: Array[Vector2i] = [from]
	seen[from.y * N + from.x] = 1
	while not queue.is_empty():
		var c: Vector2i = queue.pop_back()
		for d: Vector2i in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
			var id := c + d
			if grid.is_in_boundsv(id) and seen[id.y * N + id.x] == 0 and not grid.is_point_solid(id):
				seen[id.y * N + id.x] = 1
				queue.append(id)
	pockets = 0
	for z in N:
		for x in N:
			if seen[z * N + x] == 0 and not grid.is_point_solid(Vector2i(x, z)):
				grid.set_point_solid(Vector2i(x, z))
				pockets += 1


func free_cell(p: Vector2) -> Vector2i:
	var c := cell(p)
	for r in 60:
		for x in range(-r, r + 1):
			for z in range(-r, r + 1):
				var id := c + Vector2i(x, z)
				if maxi(absi(x), absi(z)) == r and grid.is_in_boundsv(id) and not grid.is_point_solid(id):
					return id
	return c


# Cheapest walk, then straightened wherever a straight line costs no more.
func walk(from: Vector2, to: Vector2) -> PackedVector2Array:
	var ids := grid.get_id_path(free_cell(from), free_cell(to))
	var out := PackedVector2Array()
	if ids.is_empty():
		return out
	var pts := PackedVector2Array()
	var cost := PackedFloat32Array([0.0])
	for i in ids.size():
		pts.append(grid.get_point_position(ids[i]))
		if i > 0:
			cost.append(cost[-1] + pts[i].distance_to(pts[i - 1]) * grid.get_point_weight_scale(ids[i]))
	var i := 0
	out.append(pts[0])
	while i < pts.size() - 1:
		var best := i + 1
		var j := i + 4
		while j < pts.size() + 3:
			var k := mini(j, pts.size() - 1)
			if _line_cost(pts[i], pts[k]) > (cost[k] - cost[i]) * 1.03 + 0.4:
				break
			best = k
			j += 4
		i = best
		out.append(pts[i])
	return out


func _line_cost(a: Vector2, b: Vector2) -> float:
	var steps := maxi(ceili(a.distance_to(b) / CELL), 1)
	var total := 0.0
	for s in steps + 1:
		var id := cell(a.lerp(b, float(s) / steps))
		if grid.is_point_solid(id):
			return INF
		total += grid.get_point_weight_scale(id)
	return total * a.distance_to(b) / (steps + 1)


# --- Geometry ---------------------------------------------------------------

func _rect(pos: Vector2, face: Vector2, size: Vector2) -> PackedVector2Array:
	var f := face * size.y / 2.0
	var s := face.orthogonal() * size.x / 2.0
	return PackedVector2Array([pos - s - f, pos + s - f, pos + s + f, pos - s + f])


func ribbon(line: PackedVector2Array, width: float) -> PackedVector2Array:
	return Geometry2D.offset_polyline(line, width / 2.0, Geometry2D.JOIN_ROUND, Geometry2D.END_ROUND)[0]


func _on_land(poly: PackedVector2Array) -> bool:
	for i in poly.size():
		for t in 5:
			var p := poly[i].lerp(poly[(i + 1) % poly.size()], t / 5.0)
			if absf(p.x) > HALF - 2.0 or absf(p.y) > HALF - 2.0 or p.x < bank_top(p.y) + 0.5:
				return false
	return true


func _clear(poly: PackedVector2Array, others: Array, margin: float) -> bool:
	var grown := Geometry2D.offset_polygon(poly, margin)[0]
	for o in others:
		if not Geometry2D.intersect_polygons(grown, o).is_empty():
			return false
	return true


func gap(a: PackedVector2Array, b: PackedVector2Array) -> float:
	var best := INF
	for pair in [[a, b], [b, a]]:
		for p: Vector2 in pair[0]:
			for i in pair[1].size():
				best = minf(best, p.distance_to(Geometry2D.get_closest_point_to_segment(p, pair[1][i], pair[1][(i + 1) % pair[1].size()])))
	return best


func fingerprint() -> String:
	return var_to_str([pond_z, flow, dam_z, pond_len, pond_reach, stream, square, roads, paths, fields, buildings]).md5_text().left(8)
