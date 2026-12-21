@tool
extends Control

const Outline = preload("outline.gd")
const EdgeFlip = preload("edge_flip.gd")

var button: Button
var delete_button: Button
var move_points: Button
var create_face: Button
var flip_button: Button
var flip := EdgeFlip.new()
var preview := PackedVector2Array()
var canvas: Control
var horizontal: HScrollBar
var vertical: VScrollBar
var undo: EditorUndoRedoManager
var hit_index := -1
var ratio := 0.0
var hit := Vector2.ZERO


func attach(dock: Node, manager: EditorUndoRedoManager) -> bool:
	# Godot 4.7 has no public Polygon dock API. Identify the native Points
	# toolbar by its icons, so translated labels and generated names don't matter.
	var base := EditorInterface.get_base_control()
	var internal_icon := base.get_theme_icon("EditInternal", "EditorIcons")
	var move_icon := base.get_theme_icon("ToolSelect", "EditorIcons")
	var internal: Button
	for item in dock.find_children("*", "Button", true, false):
		if item.icon == internal_icon:
			internal = item
		if item.icon == move_icon:
			move_points = item
	for bar in dock.find_children("*", "HScrollBar", true, false):
		if bar.get_parent().get_class() == "Control" and bar.get_parent().get_parent() is Panel:
			horizontal = bar
			break
	if not internal or not move_points or not horizontal:
		return false
	canvas = horizontal.get_parent()
	var vbars := canvas.find_children("*", "VScrollBar", false, false)
	if vbars.is_empty() or not canvas.get_parent() is Panel:
		return false
	vertical = vbars[0]
	undo = manager

	name = "OutlineInsertOverlay"
	hide()
	mouse_filter = Control.MOUSE_FILTER_PASS
	mouse_default_cursor_shape = Control.CURSOR_CROSS
	focus_mode = Control.FOCUS_CLICK
	canvas.add_child(self)
	canvas.move_child(self, 0) # Keep zoom buttons and scrollbars above us.
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	canvas.draw.connect(queue_redraw)
	mouse_exited.connect(_clear_hit)

	var tools := internal.get_parent()
	var edit_icon := base.get_theme_icon("Edit", "EditorIcons")
	for item in tools.get_children():
		if item is MenuButton:
			break
		if item is Button and item.toggle_mode:
			item.pressed.connect(_native_pressed)
			if item.icon == edit_icon and item.get_index() > move_points.get_index():
				create_face = item
	button = _add_tool(internal, "Insert Outline Vertex", &"CurveEdit",
			"Left-click an outline edge to insert a vertex.\nRight-click an outline vertex to delete it.\nRight-click empty space or press Esc to exit.")
	tools.move_child(button, internal.get_index())
	delete_button = _add_tool(button, "Delete Outline Vertex", &"CurveDelete",
			"Left-click an outline vertex to remove it.\nKeeps internal vertices and at least three outline vertices.\nRight-click or press Esc to exit.")
	internal.visibility_changed.connect(_sync_visibility.bind(internal))
	_sync_visibility(internal)
	return true


func _add_tool(after: Button, title: String, icon_name: StringName, hint: String) -> Button:
	var tool := Button.new()
	tool.name = title.replace(" ", "")
	tool.accessibility_name = title
	tool.tooltip_text = title + "\n" + hint
	tool.toggle_mode = true
	tool.theme_type_variation = &"FlatButton"
	tool.theme_changed.connect(_sync_icon.bind(tool, icon_name))
	tool.toggled.connect(_toggle.bind(tool))
	after.add_sibling(tool)
	_sync_icon(tool, icon_name)
	return tool


func add_face_tools(toolbar: HBoxContainer) -> void:
	flip_button = Button.new()
	flip_button.name = "FlipEdge"
	flip_button.text = "Flip Edge"
	flip_button.tooltip_text = "Click the highlighted shared edge to switch diagonals.\nThe dashed line previews the new edge. Right-click or press Esc to exit."
	flip_button.theme_type_variation = &"FlatButton"
	flip_button.toggle_mode = true
	flip_button.toggled.connect(_toggle.bind(flip_button))
	toolbar.add_child(flip_button)

	var clear_button := Button.new()
	clear_button.name = "ClearFaces"
	clear_button.text = "Clear Faces"
	clear_button.tooltip_text = "Remove all custom faces. Keep outline and internal vertices, UVs and bone weights."
	clear_button.theme_type_variation = &"FlatButton"
	clear_button.pressed.connect(_clear_faces)
	toolbar.add_child(clear_button)


func _clear_faces() -> void:
	var target := dock_target()
	if target and not target.polygons.is_empty():
		_default_tool().pressed.emit()
		apply_faces(target, [], "Clear Polygon2D Faces")


func apply_faces(target: Polygon2D, faces: Array, action: String) -> void:
	undo.create_action(action, UndoRedo.MERGE_DISABLE, target)
	undo.add_do_property(target, &"polygons", faces)
	undo.add_undo_property(target, &"polygons", target.polygons)
	undo.commit_action()
	canvas.queue_redraw()
	_clear_hit()


func _sync_icon(tool: Button, icon_name: StringName) -> void:
	tool.icon = tool.get_theme_icon(icon_name, &"EditorIcons")


func _sync_visibility(internal: Button) -> void:
	button.visible = internal.visible
	delete_button.visible = internal.visible
	if not internal.is_visible_in_tree():
		cancel()


func detach() -> void:
	cancel()
	button.queue_free()
	delete_button.queue_free()
	queue_free()


func cancel() -> void:
	button.button_pressed = false
	delete_button.button_pressed = false
	if is_instance_valid(flip_button):
		flip_button.button_pressed = false


func _native_pressed() -> void:
	# A native tool or tab already set the correct highlight.
	button.set_pressed_no_signal(false)
	delete_button.set_pressed_no_signal(false)
	if is_instance_valid(flip_button):
		flip_button.set_pressed_no_signal(false)
	hide()


func _default_tool() -> Button:
	return create_face if create_face and create_face.visible else move_points


func _toggle(active: bool, tool: Button) -> void:
	_clear_hit()
	var native := _default_tool()
	if active:
		# Switch out of destructive tools (e.g. Create Polygon).
		native.pressed.emit()
		native.button_pressed = false
		tool.set_pressed_no_signal(true)
		show()
		grab_focus()
	else:
		hide()
		native.button_pressed = true


func dock_target() -> Polygon2D:
	var nodes := EditorInterface.get_selection().get_selected_nodes()
	if nodes.size() != 1 or not nodes[0] is Polygon2D:
		return null
	var target := nodes[0] as Polygon2D
	# Avoid editing a different node if the inspector or dock is pinned.
	for connection in target.draw.get_connections():
		if connection.callable.get_object() == canvas:
			return target
	return null


func _clear_hit() -> void:
	hit_index = -1
	preview.clear()
	queue_redraw()


func _find_hit(target: Polygon2D, cursor: Vector2, deleting := false) -> void:
	hit_index = -1
	preview.clear()
	if not target or horizontal.page <= 0:
		return
	var points := target.polygon
	var count := points.size() - target.internal_vertex_count
	if count < 3:
		return
	# The native scrollbar page is the canvas width in polygon units,
	# including for untextured polygons with a hidden preview.
	var zoom := canvas.size.x / horizontal.page
	if zoom <= 0.0:
		return
	var origin := Vector2(horizontal.value, vertical.value)
	var best := 10.0 * EditorInterface.get_editor_scale()
	if flip_button.button_pressed:
		if flip.pick(points, target.polygons, count, cursor / zoom + origin, best / zoom):
			for i in [flip.a, flip.b, flip.c, flip.d]:
				preview.append((points[i] - origin) * zoom)
		return
	if deleting or delete_button.button_pressed:
		# A nearby internal vertex must not redirect a click to the outline.
		for i in points.size():
			var point := (points[i] - origin) * zoom
			var distance_to_point := cursor.distance_to(point)
			if distance_to_point < best:
				hit_index = i if i < count else -1
				hit = point
				best = distance_to_point
		return
	for i in count:
		var a := (points[i] - origin) * zoom
		var b := (points[(i + 1) % count] - origin) * zoom
		var closest := Geometry2D.get_closest_point_to_segment(cursor, a, b)
		var distance := cursor.distance_to(closest)
		if distance < best and minf(closest.distance_to(a), closest.distance_to(b)) > 2.0:
			hit_index = i
			ratio = a.distance_to(closest) / a.distance_to(b)
			hit = closest
			best = distance


func _gui_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		accept_event()
		cancel()
	elif event is InputEventMouseMotion:
		queue_redraw()
	elif event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_RIGHT:
			accept_event()
			if event.pressed:
				var target := dock_target()
				if button.button_pressed:
					_find_hit(target, event.position, true)
					if hit_index >= 0:
						Outline.delete_vertex(target, hit_index, undo)
						canvas.queue_redraw()
						_clear_hit()
						return
				cancel()
		elif event.button_index == MOUSE_BUTTON_LEFT:
			accept_event()
			if event.pressed:
				var target := dock_target()
				_find_hit(target, event.position)
				if not preview.is_empty():
					apply_faces(target, flip.flipped(target.polygons), "Flip Polygon2D Edge")
				elif hit_index >= 0:
					if delete_button.button_pressed:
						Outline.delete_vertex(target, hit_index, undo)
					else:
						Outline.insert(target, hit_index, ratio, undo)
					canvas.queue_redraw()
					_clear_hit()


func _draw() -> void:
	var cursor := get_local_mouse_position()
	if not get_rect().has_point(cursor):
		return
	var target := dock_target()
	_find_hit(target, cursor)
	var scale_factor := EditorInterface.get_editor_scale()
	if not preview.is_empty():
		draw_line(preview[0], preview[1], Color("241a12"), 5.0 * scale_factor, true)
		draw_line(preview[0], preview[1], Color("ffb347"), 3.0 * scale_factor, true)
		draw_dashed_line(preview[2], preview[3], Color("55ffcf"), 2.0 * scale_factor, 5.0 * scale_factor)
		return
	if hit_index < 0:
		return
	if delete_button.button_pressed:
		draw_circle(hit, 8.0 * scale_factor, Color("301720"), true, -1, true)
		for y in [-1, 1]:
			var diagonal := Vector2(4, 4 * y) * scale_factor
			draw_line(hit - diagonal, hit + diagonal, Color("ff636b"), 2.0 * scale_factor, true)
		return
	draw_circle(hit, 6.0 * scale_factor, Color("101922"), true, -1, true)
	draw_circle(hit, 4.0 * scale_factor, Color("55ffcf"), true, -1, true)
