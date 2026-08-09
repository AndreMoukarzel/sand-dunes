# Godot 4 procedural dune heightfield

Files:

- `dune_height_field.gd`: a `DuneHeightField` Resource that generates and stores a directional procedural heightfield.
- `dune_terrain_mesh.gd`: a `DuneTerrainMesh` MeshInstance3D that builds the ArrayMesh and a matching HeightMapShape3D collider.

## Setup

1. Copy both `.gd` files into the Godot project.
2. Add a `MeshInstance3D` and attach `dune_terrain_mesh.gd`.
3. In its `height_field` property, create a new `DuneHeightField` resource.
4. Adjust the resource's grid and dune parameters.
5. Check `regenerate_now` on the resource. The mesh node listens to its `changed` signal and rebuilds automatically.
6. Assign a material to `terrain_material`.

The default 257 by 257 field at a 1 meter cell size covers 256 by 256 meters.

## Querying the terrain

```gdscript
var terrain := $DuneTerrainMesh as DuneTerrainMesh
var point_local := terrain.to_local(global_position)
var ground_y := terrain.sample_height_local(point_local.x, point_local.z)
var normal_local := terrain.sample_normal_local(point_local.x, point_local.z)
var ground_global := terrain.to_global(Vector3(point_local.x, ground_y, point_local.z))
var normal_global := (terrain.global_transform.basis * normal_local).normalized()
```

## Seamless chunks

For a chunk at grid coordinate `(chunk_x, chunk_z)`:

```gdscript
var span_x := float(field.width - 1) * field.cell_size
var span_z := float(field.depth - 1) * field.cell_size
field.sample_center = Vector2(chunk_x * span_x, chunk_z * span_z)
terrain.position = Vector3(field.sample_center.x, 0.0, field.sample_center.y)
```

All chunks must use the same seed and procedural parameters. The height resource generates a one-cell halo for matching edge normals. Keep `relaxation_iterations` at zero for independently generated chunks; relaxation should instead be run on a larger field before it is split.

Keep the terrain node at unit scale. Cell spacing is already handled by the generated mesh and collider.
