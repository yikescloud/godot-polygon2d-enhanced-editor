@tool
extends RefCounted

const CDT = preload("cdt.gd")


# Split only the faces that use the chosen edge. All other connectivity,
# including custom diagonals and internal vertices, stays unchanged.
static func _split_faces(faces: Array, a: int, b: int) -> Array[PackedInt32Array]:
	var result: Array[PackedInt32Array] = []
	var added := a + 1
	for original: PackedInt32Array in faces:
		var face := original.duplicate()
		var side := -1
		for i in face.size():
			var start := original[i]
			var end := original[(i + 1) % face.size()]
			if (start == a and end == b) or (start == b and end == a):
				side = i
			if start >= added:
				face[i] += 1
		if side < 0:
			result.append(face)
		elif face.size() == 3:
			var opposite := face[(side + 2) % 3]
			result.append(PackedInt32Array([face[side], added, opposite]))
			result.append(PackedInt32Array([added, face[(side + 1) % 3], opposite]))
		else:
			face.insert(side + 1, added)
			result.append(face)
	return result


static func insert(target: Polygon2D, a: int, t: float, undo: EditorUndoRedoManager) -> void:
	var points := target.polygon
	var count := points.size()
	var outer := count - target.internal_vertex_count
	if outer < 3 or a < 0 or a >= outer or t <= 0.0 or t >= 1.0:
		return
	var b := (a + 1) % outer
	var position := points[a].lerp(points[b], t)
	if points.has(position):
		return
	# Insert after a even on the closing edge, before the internal vertices.
	var added := a + 1
	points.insert(added, position)
	var changes := {&"polygon": points}
	if not target.polygons.is_empty():
		changes[&"polygons"] = _split_faces(target.polygons, a, b)
	var uv := target.uv
	if uv.size() == count:
		uv.insert(added, uv[a].lerp(uv[b], t))
		changes[&"uv"] = uv
	elif not uv.is_empty():
		# Godot may append only the internal UVs to an untextured polygon.
		push_warning("UV count differs from the vertex count. Keeping existing UV data.")
	var colors := target.vertex_colors
	if not colors.is_empty():
		while colors.size() < count:
			colors.append(target.color)
		colors.insert(added, colors[a].lerp(colors[b], t))
		changes[&"vertex_colors"] = colors

	var weights: Array[PackedFloat32Array] = []
	for i in target.get_bone_count():
		var w := target.get_bone_weights(i)
		if w.size() != count:
			push_warning("Cannot insert vertex. Bone weight count differs from the vertex count.")
			return
		w.insert(added, lerpf(w[a], w[b], t))
		weights.append(w)

	var edit_key := func(values: PackedVector2Array) -> void:
		values.insert(added, values[a].lerp(values[b], t))
	_commit(target, undo, "Insert Polygon2D Outline Vertex", changes, weights, edit_key)


static func delete_vertex(target: Polygon2D, index: int, undo: EditorUndoRedoManager) -> void:
	var points := target.polygon
	var count := points.size()
	var outer := count - target.internal_vertex_count
	if index < 0 or index >= outer:
		return
	if outer <= 3:
		push_warning("Keep at least three outline vertices.")
		return
	points.remove_at(index)
	# Validate the new closing edge before touching the mesh. It might cut
	# through another boundary or leave an internal point outside.
	var cdt := CDT.new()
	var rebuilt := cdt.triangulate(points, target.internal_vertex_count)
	if rebuilt.is_empty():
		push_warning("Cannot delete outline vertex %d. %s" % [index, cdt.error])
		return
	var changes := {&"polygon": points}
	if not target.polygons.is_empty():
		var faces := _patch_faces(target, index, outer)
		if faces.is_empty():
			# A shortcut across multiple fans can require a wider repair.
			# Never replace incomplete or custom polygon layouts wholesale.
			if target.polygons.size() != rebuilt.size() + 1 or not target.polygons.all(func(f): return f.size() == 3):
				push_warning("Cannot repair the custom faces around vertex %d." % index)
				return
			faces = rebuilt
		changes[&"polygons"] = faces
	var uv := target.uv
	if uv.size() == count:
		uv.remove_at(index)
		changes[&"uv"] = uv
	elif not uv.is_empty():
		push_warning("UV count differs from the vertex count. Keeping existing UV data.")
	var colors := target.vertex_colors
	if index < colors.size():
		colors.remove_at(index)
		changes[&"vertex_colors"] = colors
	var weights: Array[PackedFloat32Array] = []
	for i in target.get_bone_count():
		var w := target.get_bone_weights(i)
		if w.size() != count:
			push_warning("Cannot delete vertex. Bone weight count differs from the vertex count.")
			return
		w.remove_at(index)
		weights.append(w)
	var edit_key := func(values: PackedVector2Array) -> void:
		values.remove_at(index)
	_commit(target, undo, "Delete Polygon2D Outline Vertex", changes, weights, edit_key)


# Walk the edges opposite the deleted vertex, from its previous outline
# neighbor to its next one. The chain and the new boundary enclose the gap.
static func _patch_faces(target: Polygon2D, index: int, outer: int) -> Array[PackedInt32Array]:
	var result: Array[PackedInt32Array] = []
	var links := {}
	var points := target.polygon
	for face: PackedInt32Array in target.polygons:
		var at := face.find(index)
		if at == -1:
			result.append(face.duplicate())
			continue
		for k in range(1, face.size() - 1):
			var a := face[(at + k) % face.size()]
			var b := face[(at + k + 1) % face.size()]
			if not links.has(a):
				links[a] = []
			if not links.has(b):
				links[b] = []
			links[a].append(b)
			links[b].append(a)

	if not links.is_empty():
		var start := wrapi(index - 1, 0, outer)
		var end := (index + 1) % outer
		var chain := PackedInt32Array([start])
		var gap := PackedVector2Array([points[start]])
		while chain[-1] != end:
			var neighbors: Array = links.get(chain[-1], [])
			if chain.size() > 1:
				neighbors.erase(chain[-2])
			if neighbors.size() != 1 or chain.has(neighbors[0]):
				return []
			chain.append(neighbors[0])
			gap.append(points[chain[-1]])
		if chain.size() != links.size():
			return []
		if chain.size() > 2:
			# The gap runs opposite to the original outline.
			if Geometry2D.is_polygon_clockwise(gap) == Geometry2D.is_polygon_clockwise(points.slice(0, outer)):
				return []
			var patch := CDT.new().triangulate(gap, 0)
			if patch.is_empty():
				return []
			for tri in patch:
				result.append(PackedInt32Array([chain[tri[0]], chain[tri[1]], chain[tri[2]]]))
	for face in result:
		for j in face.size():
			if face[j] > index:
				face[j] -= 1
	return result


static func _commit(target: Polygon2D, undo: EditorUndoRedoManager, action: String, changes: Dictionary,
		weights: Array[PackedFloat32Array], edit_key: Callable) -> void:
	undo.create_action(action, UndoRedo.MERGE_DISABLE, target)
	for property in changes:
		undo.add_do_property(target, property, changes[property])
		undo.add_undo_property(target, property, target.get(property))
	for i in weights.size():
		undo.add_do_method(target, &"set_bone_weights", i, weights[i])
		undo.add_undo_method(target, &"set_bone_weights", i, target.get_bone_weights(i))
	_update_local_keys(target, edit_key, undo)
	undo.commit_action()


# Keep the selected polygon's embedded morph and RESET keys in the same undo step.
static func _update_local_keys(target: Polygon2D, edit_key: Callable, undo: EditorUndoRedoManager) -> void:
	var scene := EditorInterface.get_edited_scene_root()
	var players := scene.find_children("*", "AnimationPlayer", true, false)
	if scene is AnimationPlayer:
		players.append(scene)
	for player: AnimationPlayer in players:
		var root := player.get_node_or_null(player.root_node)
		if not root:
			continue
		for anim_name in player.get_animation_list():
			var anim := player.get_animation(anim_name)
			for track in anim.get_track_count():
				if anim.track_get_type(track) != Animation.TYPE_VALUE:
					continue
				var path := anim.track_get_path(track)
				if path.get_concatenated_subnames() not in [&"polygon", &"uv"]:
					continue
				if root.get_node_or_null(NodePath(String(path.get_concatenated_names()))) != target:
					continue
				if not anim.resource_path.is_empty() and not anim.resource_path.begins_with(scene.scene_file_path + "::"):
					push_warning("External animation %s was left unchanged. Check its vertex count." % anim_name)
					continue
				for key in anim.track_get_key_count(track):
					var old = anim.track_get_key_value(track, key)
					if not old is PackedVector2Array or old.size() != target.polygon.size():
						push_warning("Animation %s, key %d skipped due to incompatible vertex data." % [anim_name, key])
						continue
					var updated: PackedVector2Array = old.duplicate()
					edit_key.call(updated)
					undo.add_do_method(anim, &"track_set_key_value", track, key, updated)
					undo.add_undo_method(anim, &"track_set_key_value", track, key, old)
