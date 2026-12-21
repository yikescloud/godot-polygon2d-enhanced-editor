@tool
extends EditorPlugin

const InsertTool = preload("insert_tool.gd")
const CDT = preload("cdt.gd")
enum Mode { POLYGON, DELAUNAY, CDT_MESH }

var toolbar: HBoxContainer
var tool_row: HBoxContainer
var selection: EditorSelection
var insert_tool: InsertTool


func _enter_tree() -> void:
	selection = EditorInterface.get_selection()
	selection.selection_changed.connect(_update_toolbar)
	_update_toolbar()


func _exit_tree() -> void:
	if is_instance_valid(insert_tool):
		insert_tool.detach()
	selection.selection_changed.disconnect(_update_toolbar)
	if is_instance_valid(toolbar):
		toolbar.queue_free()


func _selected_polygon() -> Polygon2D:
	var nodes := selection.get_selected_nodes()
	return (nodes[0] as Polygon2D) if nodes.size() == 1 else null


func _update_toolbar() -> void:
	if is_instance_valid(insert_tool):
		insert_tool.cancel()
		_sync_tools()
	elif _selected_polygon():
		_attach_insert_tool.call_deferred()


func _attach_insert_tool() -> void:
	if not is_inside_tree() or is_instance_valid(insert_tool) or not _selected_polygon():
		return
	# The native Polygon dock is transient. Look it up after the selection changes.
	var base := EditorInterface.get_base_control()
	for dock in base.find_children("Polygon", "EditorDock", true, false):
		var tool := InsertTool.new()
		if tool.attach(dock, get_undo_redo()):
			insert_tool = tool
			_attach_triangulation_tools(tool.button.get_parent())
			return
		tool.free()
	push_warning("Polygon2D: cannot locate the Godot 4.7 Polygon dock.")


func _attach_triangulation_tools(row: HBoxContainer) -> void:
	tool_row = row
	toolbar = HBoxContainer.new()
	toolbar.name = "PolygonTriangulation"
	toolbar.add_child(VSeparator.new())
	_add_button("Polygon", "Triangulate the outline only. Ignore internal vertices.", Mode.POLYGON)
	_add_button("Delaunay", "Use Delaunay triangulation with all vertices. For concave outlines, try CDT.", Mode.DELAUNAY)
	_add_button("CDT", "Use constrained Delaunay triangulation to preserve all outline edges and include all internal vertices.", Mode.CDT_MESH)
	toolbar.add_child(VSeparator.new())
	insert_tool.add_face_tools(toolbar)
	# Start below the native row so the extra buttons don't force a wider dock.
	row.add_sibling(toolbar)
	row.resized.connect(_fit_toolbar, CONNECT_DEFERRED)
	row.minimum_size_changed.connect(_fit_toolbar, CONNECT_DEFERRED)
	# The first two mode buttons in the 4.7 dock are Points and Polygons.
	for i in 2:
		row.get_child(i).toggled.connect(_sync_tools.unbind(1))
	_sync_tools()


func _add_button(label: String, hint: String, mode: Mode) -> void:
	var button := Button.new()
	button.name = "Triangulate" + label
	button.text = label
	button.tooltip_text = hint
	button.theme_type_variation = &"FlatButton"
	button.pressed.connect(_triangulate.bind(mode))
	toolbar.add_child(button)


func _sync_tools() -> void:
	var editing_mesh: bool = tool_row.get_child(0).button_pressed or tool_row.get_child(1).button_pressed
	toolbar.visible = _selected_polygon() != null and editing_mesh
	_fit_toolbar.call_deferred()


func _fit_toolbar() -> void:
	if not is_instance_valid(toolbar) or not toolbar.is_visible_in_tree():
		return
	var inline_bar := toolbar.get_parent() == tool_row
	var required := tool_row.get_combined_minimum_size().x
	if not inline_bar:
		required += toolbar.get_combined_minimum_size().x + tool_row.get_theme_constant("separation")
	# Leave a little slack when moving back up to avoid resize oscillation.
	if inline_bar and tool_row.size.x <= required:
		toolbar.reparent(tool_row.get_parent(), false)
		tool_row.get_parent().move_child(toolbar, tool_row.get_index() + 1)
	elif not inline_bar and tool_row.size.x > required + 8:
		toolbar.reparent(tool_row, false)
		for item in tool_row.get_children():
			if item.get_class() == "Control" and item.size_flags_horizontal & Control.SIZE_EXPAND:
				tool_row.move_child(toolbar, item.get_index())
				break


func _triangulate(mode: Mode) -> void:
	var target := insert_tool.dock_target()
	if not target:
		return
	if target.invert_enabled:
		push_warning("Disable Invert before triangulating Polygon2D.")
		return
	var faces: Array[PackedInt32Array]
	if mode == Mode.CDT_MESH:
		var cdt := CDT.new()
		faces = cdt.triangulate(target.polygon, target.internal_vertex_count)
		if faces.is_empty():
			push_warning("CDT · %s · %s" % [target.name, cdt.error])
			return
	else:
		faces = build_faces(target.polygon, target.internal_vertex_count, mode == Mode.DELAUNAY)
		if faces.is_empty():
			push_warning("Cannot preserve the outline. Check for duplicate points or intersecting edges. For concave outlines, try CDT.")
			return
	insert_tool.apply_faces(target, faces, ["Triangulate Polygon", "Triangulate Delaunay", "Triangulate CDT"][mode])


static func build_faces(points: PackedVector2Array, internal: int, delaunay: bool) -> Array[PackedInt32Array]:
	var faces: Array[PackedInt32Array] = []
	var n := points.size() - internal
	if n < 3:
		return []
	var outline := points.slice(0, n)
	var indices := Geometry2D.triangulate_delaunay(points) if delaunay else Geometry2D.triangulate_polygon(outline)
	var edges := {}
	for i in range(0, indices.size(), 3):
		var face := indices.slice(i, i + 3)
		if delaunay:
			var center := (points[face[0]] + points[face[1]] + points[face[2]]) / 3.0
			if not Geometry2D.is_point_in_polygon(center, outline):
				continue
			for j in 3:
				var a := face[j]
				var b := face[(j + 1) % 3]
				var edge := Vector2i(mini(a, b), maxi(a, b))
				edges[edge] = edges.get(edge, 0) + 1
		faces.append(face)
	# Unconstrained Delaunay may skip concave boundary segments.
	if delaunay:
		if faces.size() != n + 2 * internal - 2:
			return []
		for a in n:
			var b := (a + 1) % n
			if edges.get(Vector2i(mini(a, b), maxi(a, b)), 0) != 1:
				return []
	return faces
