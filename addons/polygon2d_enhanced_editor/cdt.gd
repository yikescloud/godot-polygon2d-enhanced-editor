@tool
extends RefCounted

# A single simple outline followed by internal vertices, as stored by Polygon2D.
# Only indices are changed. All triangles have positive signed area.
var error := ""
var _points: PackedVector2Array
var _outer: int
var _faces: Array[PackedInt32Array] = []


func triangulate(points: PackedVector2Array, internal: int) -> Array[PackedInt32Array]:
	error = ""
	_points = points
	_outer = points.size() - internal
	_faces = []
	if internal < 0 or _outer < 3:
		error = "The outline needs at least three vertices."
		return []
	if not _validate_outline() or not _clip_ears():
		return []
	for i in range(_outer, points.size()):
		if not _insert_point(i):
			return []
	if not _legalize():
		return []
	return _faces


# Use scalar (64-bit) arithmetic for geometric predicates, including on
# single-precision Godot builds. Do not round newly inserted points.
func _turn(a: int, b: int, c: int) -> float:
	var p := _points[a]
	var q := _points[b]
	var r := _points[c]
	return (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x)


func _on_edge(a: int, b: int, i: int) -> bool:
	if _turn(a, b, i) != 0.0:
		return false
	var p := _points[i]
	var lo := _points[a].min(_points[b])
	var hi := _points[a].max(_points[b])
	return lo.x <= p.x and p.x <= hi.x and lo.y <= p.y and p.y <= hi.y


func _validate_outline() -> bool:
	var seen := {}
	for i in _points.size():
		var p := _points[i]
		if not p.is_finite():
			error = "Vertex %d has invalid coordinates." % i
			return false
		if seen.has(p):
			error = "Vertices %d and %d coincide." % [seen[p], i]
			return false
		seen[p] = i

	for a in _outer:
		var b := (a + 1) % _outer
		for c in _outer:
			if c == a or c == b:
				continue
			if _on_edge(a, b, c):
				error = "Outline vertex %d lies on nonadjacent edge %d-%d." % [c, a, b]
				return false
			var d := (c + 1) % _outer
			if c > a and d != a and _turn(a, b, c) * _turn(a, b, d) < 0.0 \
					and _turn(c, d, a) * _turn(c, d, b) < 0.0:
				error = "Outline edges %d-%d and %d-%d intersect. Check Internal Vertex Count and the outline order." % [a, b, c, d]
				return false
	return true


# Seed a constrained triangulation by clipping convex ears. A vertex on a
# proposed diagonal blocks that ear, preserving collinear boundary samples.
func _clip_ears() -> bool:
	var ring := range(_outer)
	var area := 0.0
	for i in range(1, _outer - 1):
		area += _turn(0, i, i + 1)
	if area < 0.0:
		ring.reverse()
	while ring.size() >= 3:
		var clipped := false
		for j in ring.size():
			var a: int = ring[j - 1]
			var b: int = ring[j]
			var c: int = ring[(j + 1) % ring.size()]
			if _turn(a, b, c) <= 0.0:
				continue
			var blocked := false
			for i in ring:
				if i == a or i == b or i == c:
					continue
				if _turn(a, b, i) >= 0.0 and _turn(b, c, i) >= 0.0 and _turn(c, a, i) >= 0.0:
					blocked = true
					break
			if blocked:
				continue
			_faces.append(PackedInt32Array([a, b, c]))
			ring.remove_at(j)
			clipped = true
			break
		if not clipped:
			error = "Cannot triangulate the outline. Check for degenerate edges or zero-area regions."
			return false
	return true


func _insert_point(i: int) -> bool:
	# An interior point splits one face into three. On a shared diagonal
	# it splits both adjacent faces into two each.
	var hits := 0
	var pieces: Array[PackedInt32Array] = []
	for j in range(_faces.size() - 1, -1, -1):
		var f := _faces[j]
		if _turn(f[0], f[1], i) < 0.0 or _turn(f[1], f[2], i) < 0.0 or _turn(f[2], f[0], i) < 0.0:
			continue
		hits += 1
		_faces.remove_at(j)
		for k in 3:
			var a := f[k]
			var b := f[(k + 1) % 3]
			if _turn(a, b, i) > 0.0:
				pieces.append(PackedInt32Array([a, b, i]))
	if hits == 0:
		error = "Internal vertex %d is outside the outline. Check Internal Vertex Count." % i
		return false
	if pieces.size() != hits + 2:
		error = "Internal vertex %d lies on the boundary. Move it inside or make it an outline vertex." % i
		return false
	_faces.append_array(pieces)
	return true


# For positively oriented abc, d inside its circumcircle makes ab illegal.
# Keep the current diagonal for cocircular points to avoid flip oscillation.
func _in_circle(a: int, b: int, c: int, d: int) -> bool:
	var p := _points[d]
	var ax := _points[a].x - p.x
	var ay := _points[a].y - p.y
	var bx := _points[b].x - p.x
	var by := _points[b].y - p.y
	var cx := _points[c].x - p.x
	var cy := _points[c].y - p.y
	var aa := ax * ax + ay * ay
	var bb := bx * bx + by * by
	var cc := cx * cx + cy * cy
	var det := aa * (bx * cy - by * cx) + bb * (cx * ay - cy * ax) + cc * (ax * by - ay * bx)
	var bound := aa * (absf(bx * cy) + absf(by * cx)) + bb * (absf(cx * ay) + absf(cy * ax)) + cc * (absf(ax * by) + absf(ay * bx))
	return det > bound * 1e-14


# Each directed edge maps to its face. Boundary edges have no reverse
# partner and can never be flipped. Only revisit edges affected by a flip.
func _index_face(index: int, owner: Dictionary, pending: Array[Vector2i]) -> void:
	var f := _faces[index]
	for i in 3:
		var edge := Vector2i(f[i], f[(i + 1) % 3])
		owner[edge] = index
		if owner.has(Vector2i(edge.y, edge.x)):
			pending.append(edge)


func _legalize() -> bool:
	var owner := {}
	var pending: Array[Vector2i] = []
	for i in _faces.size():
		_index_face(i, owner, pending)
	var flips := 0
	while not pending.is_empty():
		var edge: Vector2i = pending.pop_back()
		var a := edge.x
		var b := edge.y
		var reverse := Vector2i(b, a)
		if not owner.has(edge) or not owner.has(reverse):
			continue
		var left: int = owner[edge]
		var right: int = owner[reverse]
		var face_ab := _faces[left]
		var face_ba := _faces[right]
		var c := face_ab[(face_ab.find(a) + 2) % 3]
		var d := face_ba[(face_ba.find(b) + 2) % 3]
		if _turn(c, d, b) <= 0.0 or _turn(d, c, a) <= 0.0 or not _in_circle(a, b, c, d):
			continue
		flips += 1
		if flips > _points.size() * _points.size():
			error = "Edge flipping did not converge. The original mesh was preserved."
			return false
		owner.erase(edge)
		owner.erase(reverse)
		_faces[left] = PackedInt32Array([c, d, b])
		_faces[right] = PackedInt32Array([d, c, a])
		_index_face(left, owner, pending)
		_index_face(right, owner, pending)
	for a in _outer:
		var b := (a + 1) % _outer
		if owner.has(Vector2i(a, b)) == owner.has(Vector2i(b, a)):
			error = "Cannot preserve outline edge %d-%d." % [a, b]
			return false
	return true
