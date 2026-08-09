@tool
class_name DuneHeightField
extends Resource

## Procedural, directional dune heightfield.
## Heights are stored in row-major order: index = x + z * width.

@export_group("Grid")
@export_range(2, 4097, 1) var width: int = 257
@export_range(2, 4097, 1) var depth: int = 257
@export_range(0.1, 100.0, 0.1, "or_greater", "suffix:m") var cell_size: float = 1.0
## World-space XZ coordinate sampled at the center of this heightfield.
## For tiled chunks, set this to each chunk's world-space center.
@export var sample_center: Vector2 = Vector2.ZERO
@export var seed: int = 12345

@export_group("Primary Dunes")
@export_range(-1000.0, 1000.0, 0.1, "or_less", "or_greater", "suffix:m") var base_height: float = 0.0
@export_range(0.0, 500.0, 0.1, "or_greater", "suffix:m") var dune_height: float = 28.0
@export_range(1.0, 2000.0, 0.5, "or_greater", "suffix:m") var dune_wavelength: float = 75.0
@export_range(0.0, 360.0, 0.1, "degrees") var wind_direction_degrees: float = 0.0
## Position of the crest within one dune period. Values above 0.5 create
## a long windward slope and a shorter lee slope.
@export_range(0.50, 0.95, 0.01) var crest_position: float = 0.72
@export_range(0.25, 4.0, 0.05) var crest_sharpness: float = 1.25

@export_group("Primary Variation")
## Maximum sideways displacement of the primary crest pattern.
@export_range(0.0, 500.0, 0.1, "or_greater", "suffix:m") var crest_warp_meters: float = 18.0
@export_range(1.0, 5000.0, 1.0, "or_greater", "suffix:m") var crest_warp_scale: float = 180.0
@export_range(0.0, 1.0, 0.01) var amplitude_variation: float = 0.35
@export_range(1.0, 5000.0, 1.0, "or_greater", "suffix:m") var amplitude_variation_scale: float = 260.0

@export_group("Secondary Dunes")
@export_range(0.0, 200.0, 0.1, "or_greater", "suffix:m") var secondary_height: float = 5.0
@export_range(1.0, 1000.0, 0.5, "or_greater", "suffix:m") var secondary_wavelength: float = 24.0
@export_range(-180.0, 180.0, 0.1, "degrees") var secondary_angle_degrees: float = 55.0
@export_range(0.0, 200.0, 0.1, "or_greater", "suffix:m") var secondary_warp_meters: float = 5.0

@export_group("Broad Shape And Detail")
@export_range(0.0, 200.0, 0.1, "or_greater", "suffix:m") var macro_height: float = 6.0
@export_range(1.0, 10000.0, 1.0, "or_greater", "suffix:m") var macro_scale: float = 450.0
@export_range(0.0, 20.0, 0.05, "or_greater", "suffix:m") var detail_height: float = 0.8
@export_range(0.5, 500.0, 0.5, "or_greater", "suffix:m") var detail_scale: float = 12.0

@export_group("Optional Slope Relaxation")
## Set to zero to disable. This pass moves height from overly steep samples
## to their neighbors, which can keep generated slopes physically navigable.
@export_range(0, 32, 1) var relaxation_iterations: int = 0
@export_range(1.0, 89.0, 0.1, "degrees") var maximum_slope_degrees: float = 36.0

## Stored but hidden from the Inspector. Saving this resource saves the field.
@export_storage var heights: PackedFloat32Array = PackedFloat32Array()
@export_storage var height_min: float = 0.0
@export_storage var height_max: float = 0.0
## One extra generated sample on every side, used for seamless edge normals.
@export_storage var normal_height_halo: PackedFloat32Array = PackedFloat32Array()

@export_group("Editor Action")
## Check this in the Inspector to regenerate the stored samples.
@export var regenerate_now: bool = false:
	set(value):
		regenerate_now = false
		if value:
			generate()


func generate() -> void:
	width = maxi(width, 2)
	depth = maxi(depth, 2)
	cell_size = maxf(cell_size, 0.001)

	var primary_warp := _make_noise(seed + 101, crest_warp_scale, 3)
	var amplitude_noise := _make_noise(seed + 211, amplitude_variation_scale, 3)
	var secondary_warp := _make_noise(seed + 307, crest_warp_scale * 0.55, 2)
	var secondary_amplitude := _make_noise(seed + 401, amplitude_variation_scale * 0.45, 2)
	var macro_noise := _make_noise(seed + 503, macro_scale, 4)
	var detail_noise := _make_noise(seed + 601, detail_scale, 3)

	var wind_angle := deg_to_rad(wind_direction_degrees)
	var wind_direction := Vector2(cos(wind_angle), sin(wind_angle)).normalized()
	var secondary_direction := wind_direction.rotated(
		deg_to_rad(secondary_angle_degrees)
	)

	var half_width := float(width - 1) * 0.5
	var half_depth := float(depth - 1) * 0.5
	var halo_width := width + 2
	var halo_depth := depth + 2

	# Generate one sample outside every edge. Adjacent chunks configured with
	# the same settings therefore calculate identical edge normals.
	normal_height_halo = PackedFloat32Array()
	normal_height_halo.resize(halo_width * halo_depth)

	for halo_z in range(halo_depth):
		var grid_z := halo_z - 1
		var local_z := (float(grid_z) - half_depth) * cell_size

		for halo_x in range(halo_width):
			var grid_x := halo_x - 1
			var local_x := (float(grid_x) - half_width) * cell_size
			var sample_position := sample_center + Vector2(local_x, local_z)
			normal_height_halo[halo_x + halo_z * halo_width] = _evaluate_height(
				sample_position,
				primary_warp,
				amplitude_noise,
				secondary_warp,
				secondary_amplitude,
				macro_noise,
				detail_noise,
				wind_direction,
				secondary_direction
			)

	heights = PackedFloat32Array()
	heights.resize(width * depth)
	for z in range(depth):
		for x in range(width):
			heights[_index(x, z)] = normal_height_halo[_halo_index(x + 1, z + 1)]

	if relaxation_iterations > 0:
		_relax_slopes()

		# Keep the halo's interior synchronized with the relaxed field. The
		# outside ring remains the unrelaxed procedural continuation.
		for z in range(depth):
			for x in range(width):
				normal_height_halo[_halo_index(x + 1, z + 1)] = heights[_index(x, z)]

	_recalculate_height_range()
	emit_changed()


func has_data() -> bool:
	return width >= 2 and depth >= 2 and heights.size() == width * depth


func get_height_at_grid(x: int, z: int) -> float:
	if not has_data():
		return 0.0

	var sample_x := clampi(x, 0, width - 1)
	var sample_z := clampi(z, 0, depth - 1)
	return heights[_index(sample_x, sample_z)]


func get_normal_at_grid(x: int, z: int) -> Vector3:
	if not has_data():
		return Vector3.UP

	var center_x := clampi(x, 0, width - 1)
	var center_z := clampi(z, 0, depth - 1)
	var dh_dx: float
	var dh_dz: float

	if _has_normal_halo():
		var halo_x := center_x + 1
		var halo_z := center_z + 1
		dh_dx = (
			normal_height_halo[_halo_index(halo_x + 1, halo_z)]
			- normal_height_halo[_halo_index(halo_x - 1, halo_z)]
		) / (2.0 * cell_size)
		dh_dz = (
			normal_height_halo[_halo_index(halo_x, halo_z + 1)]
			- normal_height_halo[_halo_index(halo_x, halo_z - 1)]
		) / (2.0 * cell_size)
	else:
		# Fallback for resources created with an older version of this script.
		var left_x := maxi(center_x - 1, 0)
		var right_x := mini(center_x + 1, width - 1)
		var back_z := maxi(center_z - 1, 0)
		var forward_z := mini(center_z + 1, depth - 1)
		var x_distance := maxf(float(right_x - left_x) * cell_size, 0.001)
		var z_distance := maxf(float(forward_z - back_z) * cell_size, 0.001)
		dh_dx = (
			get_height_at_grid(right_x, center_z)
			- get_height_at_grid(left_x, center_z)
		) / x_distance
		dh_dz = (
			get_height_at_grid(center_x, forward_z)
			- get_height_at_grid(center_x, back_z)
		) / z_distance

	return Vector3(-dh_dx, 1.0, -dh_dz).normalized()


func sample_height_local(local_x: float, local_z: float) -> float:
	if not has_data():
		return 0.0

	var grid_x := local_x / cell_size + float(width - 1) * 0.5
	var grid_z := local_z / cell_size + float(depth - 1) * 0.5
	grid_x = clampf(grid_x, 0.0, float(width - 1))
	grid_z = clampf(grid_z, 0.0, float(depth - 1))

	var x0 := mini(int(floor(grid_x)), width - 2)
	var z0 := mini(int(floor(grid_z)), depth - 2)
	var fraction_x := grid_x - float(x0)
	var fraction_z := grid_z - float(z0)

	var height_00 := heights[_index(x0, z0)]
	var height_10 := heights[_index(x0 + 1, z0)]
	var height_01 := heights[_index(x0, z0 + 1)]
	var height_11 := heights[_index(x0 + 1, z0 + 1)]

	# The cell is split along the diagonal joining (x + 1, z) to (x, z + 1).
	if fraction_x + fraction_z <= 1.0:
		return (
			height_00
			+ fraction_x * (height_10 - height_00)
			+ fraction_z * (height_01 - height_00)
		)

	return (
		height_10 * (1.0 - fraction_z)
		+ height_01 * (1.0 - fraction_x)
		+ height_11 * (fraction_x + fraction_z - 1.0)
	)


func sample_normal_local(local_x: float, local_z: float) -> Vector3:
	if not has_data():
		return Vector3.UP

	var grid_x := local_x / cell_size + float(width - 1) * 0.5
	var grid_z := local_z / cell_size + float(depth - 1) * 0.5
	grid_x = clampf(grid_x, 0.0, float(width - 1))
	grid_z = clampf(grid_z, 0.0, float(depth - 1))

	var x0 := mini(int(floor(grid_x)), width - 2)
	var z0 := mini(int(floor(grid_z)), depth - 2)
	var fraction_x := grid_x - float(x0)
	var fraction_z := grid_z - float(z0)

	var normal_00 := get_normal_at_grid(x0, z0)
	var normal_10 := get_normal_at_grid(x0 + 1, z0)
	var normal_01 := get_normal_at_grid(x0, z0 + 1)
	var normal_11 := get_normal_at_grid(x0 + 1, z0 + 1)
	var result: Vector3

	# Match the smooth normal interpolation of the rendered B-C triangles.
	if fraction_x + fraction_z <= 1.0:
		result = (
			normal_00
			+ fraction_x * (normal_10 - normal_00)
			+ fraction_z * (normal_01 - normal_00)
		)
	else:
		result = (
			normal_10 * (1.0 - fraction_z)
			+ normal_01 * (1.0 - fraction_x)
			+ normal_11 * (fraction_x + fraction_z - 1.0)
		)

	return result.normalized()


func get_local_xz_at_grid(x: int, z: int) -> Vector2:
	return Vector2(
		(float(x) - float(width - 1) * 0.5) * cell_size,
		(float(z) - float(depth - 1) * 0.5) * cell_size
	)


func _index(x: int, z: int) -> int:
	return x + z * width


func _halo_index(x: int, z: int) -> int:
	return x + z * (width + 2)


func _has_normal_halo() -> bool:
	return normal_height_halo.size() == (width + 2) * (depth + 2)


func _evaluate_height(
		sample_position: Vector2,
		primary_warp: FastNoiseLite,
		amplitude_noise: FastNoiseLite,
		secondary_warp: FastNoiseLite,
		secondary_amplitude: FastNoiseLite,
		macro_noise: FastNoiseLite,
		detail_noise: FastNoiseLite,
		wind_direction: Vector2,
		secondary_direction: Vector2
	) -> float:
	var primary_offset := primary_warp.get_noise_2d(
		sample_position.x,
		sample_position.y
	) * crest_warp_meters
	var primary_distance := sample_position.dot(wind_direction) + primary_offset
	var primary_phase := fposmod(
		primary_distance / maxf(dune_wavelength, 0.001),
		1.0
	)
	var primary_profile := _dune_profile(
		primary_phase,
		crest_position,
		crest_sharpness
	)

	var amplitude_sample := amplitude_noise.get_noise_2d(
		sample_position.x,
		sample_position.y
	)
	var primary_amplitude := dune_height * maxf(
		0.0,
		1.0 + amplitude_sample * amplitude_variation
	)
	var height := base_height + primary_profile * primary_amplitude

	if secondary_height > 0.0:
		var secondary_offset := secondary_warp.get_noise_2d(
			sample_position.x,
			sample_position.y
		) * secondary_warp_meters
		var secondary_distance := (
			sample_position.dot(secondary_direction) + secondary_offset
		)
		var secondary_phase := fposmod(
			secondary_distance / maxf(secondary_wavelength, 0.001),
			1.0
		)
		var secondary_profile := _dune_profile(secondary_phase, 0.66, 1.4)
		var secondary_envelope := (
			0.75
			+ 0.25 * secondary_amplitude.get_noise_2d(
				sample_position.x,
				sample_position.y
			)
		)
		height += secondary_profile * secondary_height * secondary_envelope

	if macro_height > 0.0:
		height += macro_noise.get_noise_2d(
			sample_position.x,
			sample_position.y
		) * macro_height

	if detail_height > 0.0:
		height += detail_noise.get_noise_2d(
			sample_position.x,
			sample_position.y
		) * detail_height

	return height


func _dune_profile(phase: float, crest: float, sharpness: float) -> float:
	var wrapped_phase := fposmod(phase, 1.0)
	var clamped_crest := clampf(crest, 0.05, 0.95)
	var profile: float

	if wrapped_phase < clamped_crest:
		var t := wrapped_phase / clamped_crest
		profile = 0.5 - 0.5 * cos(PI * t)
	else:
		var t := (wrapped_phase - clamped_crest) / (1.0 - clamped_crest)
		profile = 0.5 + 0.5 * cos(PI * t)

	return pow(clampf(profile, 0.0, 1.0), maxf(sharpness, 0.01))


func _make_noise(noise_seed: int, feature_scale: float, octaves: int) -> FastNoiseLite:
	var noise := FastNoiseLite.new()
	noise.seed = noise_seed
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 1.0 / maxf(feature_scale, 0.001)

	if octaves > 1:
		noise.fractal_type = FastNoiseLite.FRACTAL_FBM
		noise.fractal_octaves = octaves
		noise.fractal_gain = 0.5
		noise.fractal_lacunarity = 2.0
	else:
		noise.fractal_type = FastNoiseLite.FRACTAL_NONE

	return noise


func _relax_slopes() -> void:
	var maximum_height_delta := tan(deg_to_rad(maximum_slope_degrees)) * cell_size
	if maximum_height_delta <= 0.0:
		return

	for _iteration in range(relaxation_iterations):
		var changes := PackedFloat32Array()
		changes.resize(heights.size())

		for z in range(depth):
			for x in range(width):
				var current_index := _index(x, z)

				if x + 1 < width:
					_accumulate_relaxation(
						current_index,
						_index(x + 1, z),
						maximum_height_delta,
						changes
					)

				if z + 1 < depth:
					_accumulate_relaxation(
						current_index,
						_index(x, z + 1),
						maximum_height_delta,
						changes
					)

		for i in range(heights.size()):
			heights[i] += changes[i]


func _accumulate_relaxation(
		first_index: int,
		second_index: int,
		maximum_delta: float,
		changes: PackedFloat32Array
	) -> void:
	var difference := heights[first_index] - heights[second_index]
	var excess := absf(difference) - maximum_delta
	if excess <= 0.0:
		return

	var transfer := excess * 0.5
	if difference > 0.0:
		changes[first_index] -= transfer
		changes[second_index] += transfer
	else:
		changes[first_index] += transfer
		changes[second_index] -= transfer


func _recalculate_height_range() -> void:
	if heights.is_empty():
		height_min = 0.0
		height_max = 0.0
		return

	height_min = heights[0]
	height_max = heights[0]
	for height in heights:
		height_min = minf(height_min, height)
		height_max = maxf(height_max, height)
