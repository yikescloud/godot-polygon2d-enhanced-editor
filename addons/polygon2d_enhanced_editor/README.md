# Polygon2D Enhanced Editor

Edit a Polygon2D outline after adding internal vertices. Insert or delete points, triangulate concave shapes and flip individual edges in Godot's built-in Polygon dock.

**Version 1.0.0** · Godot 4.7 · GDScript · MIT · Yikescloud

## Installation

1. Extract the ZIP into your project root. Check that `res://addons/polygon2d_enhanced_editor/plugin.cfg` exists.
2. Open **Project > Project Settings > Plugins** and enable **Polygon2D Enhanced Editor**.
3. Select a single Polygon2D in the 2D workspace. Open **Polygon > Points** in the bottom panel.

If upgrading from a development build, disable the previous plugin before installing this version. Keep only one copy of the scripts to avoid duplicate resource UIDs.

## Editing

| Tool | Action |
| --- | --- |
| Insert Outline Vertex | Left-click an outline edge to insert a point. Right-click an outline vertex to delete it without leaving the tool. |
| Delete Outline Vertex | Left-click an outline vertex to delete it. Keep at least three outline vertices. |
| Polygon | Triangulate the outline alone. Internal points stay in the vertex array but are not used in the new faces. |
| Delaunay | Triangulate all points. If the result would change the boundary, try CDT. |
| CDT | Use constrained Delaunay triangulation to keep every boundary edge and include the internal points. |
| Flip Edge | Hover a shared edge of two triangles. Click the orange edge to replace it with the dashed diagonal. The two triangles must form a convex quadrilateral. |
| Clear Faces | Remove all custom faces. Godot can still draw the outline as a filled polygon. |

Press **Esc** or right-click empty space to exit a tool. Use the editor's Undo and Redo commands to reverse or repeat changes. Face tools appear in both **Points** and **Polygons** and wrap onto a second row in narrow docks.

## Data and compatibility

- Insert and delete update matching UVs, vertex colors, bone weights and compatible embedded polygon and UV animation keys, including RESET. External animations and incompatible keys are skipped. Review warnings before saving.
- Deletion repairs neighboring faces when possible. A fully triangulated mesh may need a full rebuild if the new edge crosses the local patch.
- CDT expects a single simple outline followed by the internal vertices. Check **Internal Vertex Count** if the boundary crosses itself. Move internal points strictly inside the outline. Holes are unsupported.
- Tested in Godot 4.7. The plugin uses the native Polygon dock's control layout, which can change across Godot versions. No external dependencies.

## License and development

MIT. See [LICENSE](LICENSE). Developed with AI assistance from OpenAI Codex.
