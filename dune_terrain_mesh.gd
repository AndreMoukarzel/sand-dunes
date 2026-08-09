@tool
class_name DuneTerrainMesh
extends MeshInstance3D

## Builds an ArrayMesh and an optional HeightMapShape3D from DuneHeightField.

@export_group("Source")
@export var height_field: DuneHeightField:
	set(value):
		_disconnect_height_field()
		height_field = value
		_connect_height_field()
		if is_inside_tree() and rebuild_when_height_field_changes:
			call_deferred("rebuild_from_height_field")

@export var generate_if_empty: bool = true
@export var rebuild_on_ready: bool = true
@export var rebuild_when_height_field_changes: bool = true

@export_group("Appearance")
@export var terrain_material: Material
## UVs repeat once per this many meters.
@export_range(0.01, 1000.0, 0.01, "or_greater", "suffix:m") var texture_tile_size: float = 8.0
## Generate tangents so StandardMaterial3D normal maps work correctly.
@export var generate_tangents: bool = true

@export_group("Collision")
@export var generate_collision: bool = true
@export_flags_3d_physics var collision_layer: int = 1
@export_flags_3d_physics var collision_mask: int = 1

@export_group("Editor Action")
## Check this in the Inspector to rebuild the visual mesh and collider.
@export var rebuild_now: bool = false:
	set(value):
		rebuild_now = false
		if value:
			rebuild_from_height_field()

const COLLISION_BODY_NAME := "_GeneratedHeightMapBody"
const COLLISION_SHAPE_NAME := "HeightMapCollision"

var _is_rebuilding: bool = false


func _ready() -> void:
	_connect_height_field()
	if rebuild_on_ready:
		rebuild_from_height_field()


func _exit_tree() -> void:
	_disconnect_height_field()


func regenerate_height_field() -> void:
	if height_field == null:
		push_warning("DuneTerrainMesh has no DuneHeightField assigned.")
		return

	height_field.generate()
	if not rebuild_when_height_field_changes:
		rebuild_from_height_field()


func rebuild_from_height_field() -> void:
	if _is_rebuilding:
		return

	if height_field == null:
		mesh = null
		_clear_collision()
		return

	_is_rebuilding = true

	if not height_field.has_data() and generate_if_empty:
		height_field.generate()

	if not height_field.has_data():
		push_warning("The assigned DuneHeightField has no generated data.")
		mesh = null
		_clear_collision()
		_is_rebuilding = false
		return

	mesh = _build_mesh()

	if generate_collision:
		_rebuild_collision()
	else:
		_clear_collision()

	_is_rebuilding = false


func sample_height_local(local_x: float, local_z: float) -> float:
	if height_field == null:
		return 0.0
	return height_field.sample_height_local(local_x, local_z)


func sample_normal_local(local_x: float, local_z: float) -> Vector3:
	if height_field == null:
		return Vector3.UP
	return height_field.sample_normal_local(local_x, local_z)


func _build_mesh() -> ArrayMesh:
	var field_width := height_field.width
	var field_depth := height_field.depth
	var vertex_count := field_width * field_depth
	var triangle_index_count := (field_width - 1) * (field_depth - 1) * 6
	var uv_scale := 1.0 / maxf(texture_tile_size, 0.001)

	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	vertices.resize(vertex_count)
	normals.resize(vertex_count)
	uvs.resize(vertex_count)
	indices.resize(triangle_index_count)

	for z in range(field_depth):
		for x in range(field_width):
			var vertex_index := x + z * field_width
			var local_xz := height_field.get_local_xz_at_grid(x, z)
			vertices[vertex_index] = Vector3(
				local_xz.x,
				height_field.get_height_at_grid(x, z),
				local_xz.y
			)
			normals[vertex_index] = height_field.get_normal_at_grid(x, z)
			# World-sampled UVs keep repeating textures aligned across chunks.
			var sample_xz := height_field.sample_center + local_xz
			uvs[vertex_index] = sample_xz * uv_scale

	var write_index := 0
	for z in range(field_depth - 1):
		for x in range(field_width - 1):
			var a := x + z * field_width
			var b := a + 1
			var c := a + field_width
			var d := c + 1

			# Clockwise front faces as seen from above. The B-C diagonal is
			# also the diagonal used by HeightMapShape3D.
			indices[write_index] = a
			indices[write_index + 1] = b
			indices[write_index + 2] = c
			indices[write_index + 3] = b
			indices[write_index + 4] = d
			indices[write_index + 5] = c
			write_index += 6

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices

	var generated_mesh := ArrayMesh.new()
	generated_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	if generate_tangents:
		generated_mesh.regen_normal_maps()
	if terrain_material != null:
		generated_mesh.surface_set_material(0, terrain_material)

	return generated_mesh


func _rebuild_collision() -> void:
	var static_body := _get_or_create_static_body()
	static_body.collision_layer = collision_layer
	static_body.collision_mask = collision_mask

	var collision_shape := _get_or_create_collision_shape(static_body)
	var height_map_shape := HeightMapShape3D.new()
	height_map_shape.map_width = height_field.width
	height_map_shape.map_depth = height_field.depth

	# HeightMapShape3D has one-unit X/Z spacing. Use a uniform node scale and
	# pre-divide Y values so the final collider exactly matches the mesh.
	var collision_heights := PackedFloat32Array()
	collision_heights.resize(height_field.heights.size())
	var inverse_cell_size := 1.0 / maxf(height_field.cell_size, 0.001)
	for i in range(height_field.heights.size()):
		collision_heights[i] = height_field.heights[i] * inverse_cell_size

	height_map_shape.map_data = collision_heights
	collision_shape.scale = Vector3.ONE * height_field.cell_size
	collision_shape.shape = height_map_shape
	collision_shape.disabled = false


func _get_or_create_static_body() -> StaticBody3D:
	var static_body := get_node_or_null(COLLISION_BODY_NAME) as StaticBody3D
	if static_body == null:
		static_body = StaticBody3D.new()
		static_body.name = COLLISION_BODY_NAME
		add_child(static_body)
	return static_body


func _get_or_create_collision_shape(static_body: StaticBody3D) -> CollisionShape3D:
	var collision_shape := static_body.get_node_or_null(
		COLLISION_SHAPE_NAME
	) as CollisionShape3D
	if collision_shape == null:
		collision_shape = CollisionShape3D.new()
		collision_shape.name = COLLISION_SHAPE_NAME
		static_body.add_child(collision_shape)
	return collision_shape


func _clear_collision() -> void:
	var static_body := get_node_or_null(COLLISION_BODY_NAME) as StaticBody3D
	if static_body == null:
		return

	var collision_shape := static_body.get_node_or_null(
		COLLISION_SHAPE_NAME
	) as CollisionShape3D
	if collision_shape != null:
		collision_shape.shape = null
		collision_shape.disabled = true


func _connect_height_field() -> void:
	if height_field == null:
		return

	var callback := Callable(self, "_on_height_field_changed")
	if not height_field.is_connected("changed", callback):
		height_field.connect("changed", callback)


func _disconnect_height_field() -> void:
	if height_field == null:
		return

	var callback := Callable(self, "_on_height_field_changed")
	if height_field.is_connected("changed", callback):
		height_field.disconnect("changed", callback)


func _on_height_field_changed() -> void:
	if rebuild_when_height_field_changes and not _is_rebuilding:
		rebuild_from_height_field()
