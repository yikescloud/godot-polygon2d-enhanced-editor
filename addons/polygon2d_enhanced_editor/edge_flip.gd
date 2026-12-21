@tool
extends RefCounted

# The two incident faces and the current and proposed diagonals.
var first := -1
var second := -1
var a: int
var b: int
var c: int
var d: int


func pick(points: PackedVector2Array, faces: Array, outer: int, cursor: Vector2, radius: float) -> bool:
	first = -1
	second = -1
	# Pick the actual nearest edge first, so hovering a boundary or a
	# non-triangular face cannot silently select a different edge nearby.
	for i in faces.size():
		var face: PackedInt32Array = faces[i]
		for j in face.size():
			var u := face[j]
			var v := face[(j + 1) % face.size()]
			if u < 0 or v < 0 or u >= points.size() or v >= points.size():
				return false
			var closest := Geometry2D.get_closest_point_to_segment(cursor, points[u], points[v])
			var distance := closest.distance_to(cursor)
			if distance < radius:
				radius = distance
				first = i
				a = u
				b = v
	if first < 0 or faces[first].size() != 3:
		return false
	if a < outer and b < outer and (absi(a - b) == 1 or absi(a - b) == outer - 1):
		return false
	c = _opposite(faces[first])
	for i in faces.size():
		if i == first or not _has_edge(faces[i], a, b):
			continue
		if second >= 0 or faces[i].size() != 3:
			return false
		second = i
		d = _opposite(faces[i])
	if second < 0:
		return false

	# Both diagonals must cross strictly inside the quadrilateral.
	var ab := points[b] - points[a]
	var cd := points[d] - points[c]
	if ab.cross(points[c] - points[a]) * ab.cross(points[d] - points[a]) >= 0.0:
		return false
	if cd.cross(points[a] - points[c]) * cd.cross(points[b] - points[c]) >= 0.0:
		return false
	for face in faces:
		if _has_edge(face, c, d):
			return false
	return true


func _opposite(face: PackedInt32Array) -> int:
	for index in face:
		if index != a and index != b:
			return index
	return a # Degenerate triangle, rejected by the crossing test.


static func _has_edge(face: PackedInt32Array, u: int, v: int) -> bool:
	var i := face.find(u)
	return i >= 0 and (face[i - 1] == v or face[(i + 1) % face.size()] == v)


func flipped(faces: Array) -> Array:
	var result := faces.duplicate()
	# The first triangle is oriented a,b,c. Preserve the second face's
	# original winding independently, even on mixed-winding meshes.
	var other: PackedInt32Array = faces[second]
	var same_direction := other[(other.find(a) + 1) % 3] == b
	result[first] = PackedInt32Array([c, d, b])
	result[second] = PackedInt32Array([c, d, a]) if same_direction else PackedInt32Array([d, c, a])
	return result
