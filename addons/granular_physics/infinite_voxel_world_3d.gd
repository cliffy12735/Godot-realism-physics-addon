extends Node3D

enum BlockType {
	AIR,
	GRASS,
	DIRT,
	STONE,
	SAND,
	SNOW,
	WATER,
	WOOD,
	LEAVES,
	MUD,
	CLAY,
	MAX,
}

enum Biome {
	PLAINS,
	FOREST,
	DESERT,
	SNOWY,
	TAIGA,
	SWAMP,
	ALPINE,
	BEACH,
	JUNGLE,
	SAVANNA,
	BADLANDS,
}

const MAX_CHUNK_SIZE := 64
const ATLAS_COLUMNS := 4
const ATLAS_ROWS := 3
const ATLAS_TILE_SIZE := 16

enum TextureTile {
	GRASS_TOP,
	GRASS_SIDE,
	DIRT,
	STONE,
	SAND,
	SNOW,
	WATER,
	WOOD_SIDE,
	WOOD_END,
	LEAVES,
	MUD,
	CLAY,
}

@export var target: Node3D
@export_range(8, MAX_CHUNK_SIZE, 1) var chunk_size := 16
@export_range(16, 256, 1) var world_height := 64
@export_range(0, 8, 1) var view_distance_chunks := 2
@export_range(0, 255, 1) var sea_level := 18
@export_range(0.1, 4.0, 0.1) var voxel_size := 1.0
@export var randomize_seed := true
@export var world_seed := 12345
@export_flags_3d_physics var collision_layer := 1

var _height_noise: FastNoiseLite
var _detail_noise: FastNoiseLite
var _temperature_noise: FastNoiseLite
var _moisture_noise: FastNoiseLite
var _chunk_nodes: Dictionary = {}
var _chunk_meshes: Dictionary = {}
var _chunk_collisions: Dictionary = {}
var _chunk_cells: Dictionary = {}
var _chunk_edits: Dictionary = {}
var _current_center := Vector2i.ZERO
var _has_stream_center := false
var _terrain_material: StandardMaterial3D
var _water_material: StandardMaterial3D


func _ready() -> void:
	if target == null:
		push_error("InfiniteVoxelWorld3D requires a target Node3D for chunk streaming.")
		set_process(false)
		return
	if chunk_size <= 0 or world_height < 16 or sea_level >= world_height:
		push_error("InfiniteVoxelWorld3D has invalid chunk dimensions or sea level.")
		set_process(false)
		return
	if voxel_size <= 0.0:
		push_error("InfiniteVoxelWorld3D voxel_size must be greater than zero.")
		set_process(false)
		return
	if randomize_seed:
		world_seed = randi()
	_create_noise_sources()
	_create_terrain_material()
	_update_streaming()


func _process(_delta: float) -> void:
	if is_instance_valid(target):
		_update_streaming()


func set_block(block_position: Vector3i, block_type: BlockType) -> bool:
	if block_position.y < 0 or block_position.y >= world_height:
		return false
	if block_type < BlockType.AIR or block_type >= BlockType.MAX:
		push_error("InfiniteVoxelWorld3D received an unsupported block type.")
		return false
	var chunk_coordinate := _chunk_coordinate(block_position.x, block_position.z)
	var local_position := _local_position(block_position, chunk_coordinate)
	var index := _cell_index(local_position.x, local_position.y, local_position.z)
	var edits: Dictionary = _chunk_edits.get(chunk_coordinate, {})
	edits[index] = block_type
	_chunk_edits[chunk_coordinate] = edits
	if _chunk_cells.has(chunk_coordinate):
		var cells: PackedByteArray = _chunk_cells[chunk_coordinate]
		if cells[index] == block_type:
			return true
		cells[index] = block_type
		_chunk_cells[chunk_coordinate] = cells
		_rebuild_chunk(chunk_coordinate)
	return true


func get_block(block_position: Vector3i) -> BlockType:
	if block_position.y < 0 or block_position.y >= world_height:
		return BlockType.AIR
	var chunk_coordinate := _chunk_coordinate(block_position.x, block_position.z)
	if not _chunk_cells.has(chunk_coordinate):
		return BlockType.AIR
	var local_position := _local_position(block_position, chunk_coordinate)
	var cells: PackedByteArray = _chunk_cells[chunk_coordinate]
	return cells[_cell_index(local_position.x, local_position.y, local_position.z)]


func get_surface_height(world_xz: Vector2i) -> int:
	return _terrain_height(world_xz.x, world_xz.y)


func get_biome(world_xz: Vector2i) -> Biome:
	var height := _terrain_height(world_xz.x, world_xz.y)
	return _biome_at(world_xz.x, world_xz.y, height)


func get_loaded_chunk_count() -> int:
	return _chunk_nodes.size()


func add_block_at(world_position: Vector3, block_type: BlockType) -> bool:
	var local_position := to_local(world_position)
	var block_position := Vector3i(
		floori(local_position.x / voxel_size),
		floori(local_position.y / voxel_size),
		floori(local_position.z / voxel_size)
	)
	return set_block(block_position, block_type)


func remove_block_at(world_position: Vector3, radius: int = 0) -> int:
	if radius < 0:
		return 0
	var local_position := to_local(world_position)
	var center := Vector3i(
		floori(local_position.x / voxel_size),
		floori(local_position.y / voxel_size),
		floori(local_position.z / voxel_size)
	)
	var changed_chunks: Dictionary = {}
	var removed := 0
	var closest_position := Vector3i.ZERO
	var closest_distance := INF
	var max_distance := (float(radius) + 0.9) * voxel_size
	for y in range(center.y - radius - 2, center.y + radius + 3):
		for z in range(center.z - radius - 2, center.z + radius + 3):
			for x in range(center.x - radius - 2, center.x + radius + 3):
				var block_position := Vector3i(x, y, z)
				var chunk_coordinate := _chunk_coordinate(x, z)
				if not _chunk_cells.has(chunk_coordinate) or y < 0 or y >= world_height:
					continue
				var local_block := _local_position(block_position, chunk_coordinate)
				var index := _cell_index(local_block.x, local_block.y, local_block.z)
				var cells: PackedByteArray = _chunk_cells[chunk_coordinate]
				if cells[index] == BlockType.AIR:
					continue
				var block_center := (Vector3(block_position) + Vector3.ONE * 0.5) * voxel_size
				var distance := local_position.distance_to(block_center)
				if distance > max_distance:
					continue
				if radius == 0:
					if distance < closest_distance:
						closest_distance = distance
						closest_position = block_position
					continue
				cells[index] = BlockType.AIR
				_chunk_cells[chunk_coordinate] = cells
				var edits: Dictionary = _chunk_edits.get(chunk_coordinate, {})
				edits[index] = BlockType.AIR
				_chunk_edits[chunk_coordinate] = edits
				changed_chunks[chunk_coordinate] = true
				removed += 1
	if radius == 0 and closest_distance < INF:
		_clear_loaded_block(closest_position, changed_chunks)
		removed = 1
	for chunk_coordinate in changed_chunks:
		_rebuild_chunk(chunk_coordinate)
	return removed


func _clear_loaded_block(block_position: Vector3i, changed_chunks: Dictionary) -> void:
	var coordinate := _chunk_coordinate(block_position.x, block_position.z)
	if not _chunk_cells.has(coordinate):
		return
	var local := _local_position(block_position, coordinate)
	var index := _cell_index(local.x, local.y, local.z)
	var cells: PackedByteArray = _chunk_cells[coordinate]
	cells[index] = BlockType.AIR
	_chunk_cells[coordinate] = cells
	var edits: Dictionary = _chunk_edits.get(coordinate, {})
	edits[index] = BlockType.AIR
	_chunk_edits[coordinate] = edits
	changed_chunks[coordinate] = true


func _create_noise_sources() -> void:
	_height_noise = _make_noise(0, 0.0025)
	_detail_noise = _make_noise(101, 0.018)
	_temperature_noise = _make_noise(211, 0.0017)
	_moisture_noise = _make_noise(307, 0.0022)


func _make_noise(seed_offset: int, frequency: float) -> FastNoiseLite:
	var noise := FastNoiseLite.new()
	noise.seed = world_seed + seed_offset
	noise.frequency = frequency
	noise.fractal_octaves = 3
	return noise


func _create_terrain_material() -> void:
	_terrain_material = StandardMaterial3D.new()
	_terrain_material.albedo_texture = _create_block_atlas()
	_terrain_material.roughness = 0.9
	_terrain_material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	_water_material = _terrain_material.duplicate()
	_water_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA


func _create_block_atlas() -> Texture2D:
	var atlas_width := ATLAS_COLUMNS * ATLAS_TILE_SIZE
	var atlas_height := ATLAS_ROWS * ATLAS_TILE_SIZE
	var image := Image.create(atlas_width, atlas_height, false, Image.FORMAT_RGBA8)
	for tile in range(TextureTile.CLAY + 1):
		var rng := RandomNumberGenerator.new()
		rng.seed = world_seed + tile * 7919
		var tile_x := tile % ATLAS_COLUMNS
		var tile_y := floori(float(tile) / ATLAS_COLUMNS)
		for y in range(ATLAS_TILE_SIZE):
			for x in range(ATLAS_TILE_SIZE):
				var color := _texture_pixel(tile, x, y, rng)
				image.set_pixel(
					tile_x * ATLAS_TILE_SIZE + x,
					tile_y * ATLAS_TILE_SIZE + y,
					color
				)
	return ImageTexture.create_from_image(image)


func _texture_pixel(tile: int, x: int, y: int, rng: RandomNumberGenerator) -> Color:
	var variation := rng.randf_range(-0.07, 0.07)
	match tile:
		TextureTile.GRASS_TOP:
			return Color(0.23 + variation, 0.48 + variation, 0.16 + variation)
		TextureTile.GRASS_SIDE:
			if y < 3 or (y == 3 and rng.randf() < 0.35):
				return Color(0.25 + variation, 0.5 + variation, 0.17 + variation)
			return Color(0.37 + variation, 0.24 + variation, 0.13 + variation)
		TextureTile.DIRT:
			return Color(0.37 + variation, 0.24 + variation, 0.13 + variation)
		TextureTile.STONE:
			var fleck := 0.12 if rng.randf() < 0.12 else 0.0
			return Color(0.42 + variation + fleck, 0.44 + variation + fleck, 0.46 + variation + fleck)
		TextureTile.SAND:
			var grain := 0.08 if rng.randf() < 0.15 else 0.0
			return Color(0.77 + variation + grain, 0.68 + variation + grain, 0.46 + variation)
		TextureTile.SNOW:
			return Color(0.86 + variation, 0.92 + variation, 0.98)
		TextureTile.WATER:
			var ripple := 0.08 if (y + int(x / 4)) % 5 == 0 else variation * 0.35
			return Color(0.12 + ripple, 0.37 + ripple, 0.72 + ripple, 0.76)
		TextureTile.WOOD_SIDE:
			var bark := -0.13 if x % 5 == 0 else 0.0
			return Color(0.39 + variation + bark, 0.24 + variation + bark, 0.11 + variation + bark)
		TextureTile.WOOD_END:
			var distance := Vector2(x - 7.5, y - 7.5).length()
			var ring := -0.12 if int(distance * 1.6) % 2 == 0 else 0.02
			return Color(0.56 + variation + ring, 0.36 + variation + ring, 0.17 + variation + ring)
		TextureTile.LEAVES:
			var leaf := 0.1 if rng.randf() < 0.18 else 0.0
			return Color(0.18 + variation + leaf, 0.4 + variation + leaf, 0.13 + variation)
		TextureTile.MUD:
			return Color(0.29 + variation, 0.25 + variation, 0.16 + variation)
		TextureTile.CLAY:
			var band := 0.1 if y % 5 < 2 else 0.0
			return Color(0.62 + variation + band, 0.3 + variation + band, 0.2 + variation + band)
	return Color.MAGENTA


func _update_streaming() -> void:
	var local_target := to_local(target.global_position)
	var center := _chunk_coordinate(
		floori(local_target.x / voxel_size),
		floori(local_target.z / voxel_size)
	)
	if _has_stream_center and center == _current_center:
		return
	_current_center = center
	_has_stream_center = true
	var required: Dictionary = {}
	for z in range(center.y - view_distance_chunks, center.y + view_distance_chunks + 1):
		for x in range(center.x - view_distance_chunks, center.x + view_distance_chunks + 1):
			var coordinate := Vector2i(x, z)
			required[coordinate] = true
			if not _chunk_nodes.has(coordinate):
				_generate_chunk(coordinate)
	for coordinate in _chunk_nodes.keys():
		if required.has(coordinate):
			continue
		_chunk_nodes[coordinate].queue_free()
		_chunk_nodes.erase(coordinate)
		_chunk_meshes.erase(coordinate)
		_chunk_collisions.erase(coordinate)
		_chunk_cells.erase(coordinate)


func _generate_chunk(coordinate: Vector2i) -> void:
	var cells := PackedByteArray()
	cells.resize(chunk_size * world_height * chunk_size)
	cells.fill(BlockType.AIR)
	for z in range(chunk_size):
		for x in range(chunk_size):
			var world_x := coordinate.x * chunk_size + x
			var world_z := coordinate.y * chunk_size + z
			var height := _terrain_height(world_x, world_z)
			var biome := _biome_at(world_x, world_z, height)
			for y in range(height + 1):
				var block_type := _terrain_block_at_height(y, height, biome)
				cells[_cell_index(x, y, z)] = block_type
			for y in range(height + 1, sea_level + 1):
				if y < world_height:
					cells[_cell_index(x, y, z)] = BlockType.WATER
	_generate_neighbor_trees(coordinate, cells)
	var edits: Dictionary = _chunk_edits.get(coordinate, {})
	for index in edits:
		cells[index] = edits[index]
	_chunk_cells[coordinate] = cells
	_create_chunk_nodes(coordinate)
	_rebuild_chunk(coordinate)


func _generate_neighbor_trees(coordinate: Vector2i, cells: PackedByteArray) -> void:
	for source_z in range(coordinate.y - 1, coordinate.y + 2):
		for source_x in range(coordinate.x - 1, coordinate.x + 2):
			var source_chunk := Vector2i(source_x, source_z)
			var rng := RandomNumberGenerator.new()
			rng.seed = int(hash(source_chunk) ^ world_seed)
			var tree_attempts := rng.randi_range(3, 7)
			for _attempt in range(tree_attempts):
				var local_x := rng.randi_range(0, chunk_size - 1)
				var local_z := rng.randi_range(0, chunk_size - 1)
				var world_x := source_x * chunk_size + local_x
				var world_z := source_z * chunk_size + local_z
				var height := _terrain_height(world_x, world_z)
				var biome := _biome_at(world_x, world_z, height)
				if not _biome_has_trees(biome):
					continue
				if biome == Biome.PLAINS and rng.randf() > 0.18:
					continue
				if biome == Biome.SAVANNA and rng.randf() > 0.12:
					continue
				if height <= sea_level + 1:
					continue
				var tree_height := rng.randi_range(4, 7)
				if biome == Biome.TAIGA or biome == Biome.JUNGLE:
					tree_height += 2
				if biome == Biome.SWAMP:
					tree_height -= 1
				for trunk_y in range(1, tree_height + 1):
					_write_generated_block(
						cells,
						coordinate,
						Vector3i(world_x, height + trunk_y, world_z),
						BlockType.WOOD
					)
				var canopy_layers := 5 if biome == Biome.JUNGLE else 4 if biome == Biome.TAIGA else 3
				for canopy_layer in range(canopy_layers):
					var radius := 2 if canopy_layer == 0 else 1
					if biome == Biome.JUNGLE:
						radius = 3 if canopy_layer == 0 else 2 if canopy_layer < 3 else 1
					elif biome == Biome.TAIGA:
						radius = 0 if canopy_layer == canopy_layers - 1 else 1
					var canopy_y := height + tree_height - 1 + canopy_layer
					for dz in range(-radius, radius + 1):
						for dx in range(-radius, radius + 1):
							if abs(dx) + abs(dz) > radius + 1:
								continue
							_write_generated_block(
								cells,
								coordinate,
								Vector3i(world_x + dx, canopy_y, world_z + dz),
								BlockType.LEAVES
							)


func _write_generated_block(
	cells: PackedByteArray,
	coordinate: Vector2i,
	world_position: Vector3i,
	block_type: BlockType
) -> void:
	if world_position.y < 0 or world_position.y >= world_height:
		return
	var local_position := _local_position(world_position, coordinate)
	if local_position.x < 0 or local_position.x >= chunk_size:
		return
	if local_position.z < 0 or local_position.z >= chunk_size:
		return
	var index := _cell_index(local_position.x, local_position.y, local_position.z)
	if block_type == BlockType.WOOD or cells[index] == BlockType.AIR:
		cells[index] = block_type


func _terrain_height(world_x: int, world_z: int) -> int:
	var broad := _height_noise.get_noise_2d(world_x, world_z)
	var detail := _detail_noise.get_noise_2d(world_x, world_z)
	return clampi(sea_level + roundi(broad * 13.0 + detail * 3.0), 3, world_height - 10)


func _biome_at(world_x: int, world_z: int, height: int) -> Biome:
	var temperature := _temperature_noise.get_noise_2d(world_x, world_z)
	var moisture := _moisture_noise.get_noise_2d(world_x, world_z)
	if height >= sea_level + 12:
		return Biome.ALPINE
	if height <= sea_level + 1 and temperature > -0.2 and moisture < 0.6:
		return Biome.BEACH
	if temperature < -0.38:
		return Biome.SNOWY
	if temperature < -0.1 and moisture > -0.1:
		return Biome.TAIGA
	if moisture > 0.62 and height <= sea_level + 5:
		return Biome.SWAMP
	if temperature > 0.5 and moisture > 0.35:
		return Biome.JUNGLE
	if temperature > 0.35 and moisture > -0.1 and moisture <= 0.35:
		return Biome.SAVANNA
	if temperature > 0.15 and moisture < -0.68:
		return Biome.BADLANDS
	if temperature > 0.15 and moisture < -0.34:
		return Biome.DESERT
	if moisture > 0.12:
		return Biome.FOREST
	return Biome.PLAINS


func _terrain_block_at_height(y: int, height: int, biome: Biome) -> BlockType:
	if y == height:
		match biome:
			Biome.DESERT:
				return BlockType.SAND
			Biome.BEACH:
				return BlockType.SAND
			Biome.BADLANDS:
				return BlockType.CLAY
			Biome.SNOWY:
				return BlockType.SNOW
			Biome.ALPINE:
				return BlockType.STONE
			Biome.SWAMP:
				return BlockType.MUD
			_:
				return BlockType.GRASS
	if y >= height - 3:
		if biome == Biome.DESERT or biome == Biome.BEACH:
			return BlockType.SAND
		if biome == Biome.SWAMP:
			return BlockType.MUD
		if biome == Biome.BADLANDS:
			return BlockType.CLAY
		return BlockType.DIRT
	return BlockType.STONE


func _biome_has_trees(biome: Biome) -> bool:
	return (
		biome == Biome.FOREST
		or biome == Biome.TAIGA
		or biome == Biome.SWAMP
		or biome == Biome.PLAINS
		or biome == Biome.JUNGLE
		or biome == Biome.SAVANNA
	)


func _chunk_coordinate(world_x: int, world_z: int) -> Vector2i:
	return Vector2i(floori(float(world_x) / chunk_size), floori(float(world_z) / chunk_size))


func _local_position(world_position: Vector3i, chunk_coordinate: Vector2i) -> Vector3i:
	return Vector3i(
		world_position.x - chunk_coordinate.x * chunk_size,
		world_position.y,
		world_position.z - chunk_coordinate.y * chunk_size
	)


func _cell_index(x: int, y: int, z: int) -> int:
	return x + chunk_size * (z + chunk_size * y)


func _create_chunk_nodes(coordinate: Vector2i) -> void:
	var chunk := Node3D.new()
	chunk.name = "Chunk_%d_%d" % [coordinate.x, coordinate.y]
	chunk.position = Vector3(
		coordinate.x * chunk_size * voxel_size,
		0.0,
		coordinate.y * chunk_size * voxel_size
	)
	add_child(chunk)
	var mesh_instance := MeshInstance3D.new()
	mesh_instance.name = "Terrain"
	chunk.add_child(mesh_instance)
	var body := StaticBody3D.new()
	body.name = "TerrainCollision"
	body.collision_layer = collision_layer
	body.collision_mask = 0
	chunk.add_child(body)
	var collision := CollisionShape3D.new()
	collision.name = "TerrainShape"
	body.add_child(collision)
	_chunk_nodes[coordinate] = chunk
	_chunk_meshes[coordinate] = mesh_instance
	_chunk_collisions[coordinate] = collision


func _rebuild_chunk(coordinate: Vector2i) -> void:
	var cells: PackedByteArray = _chunk_cells[coordinate]
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var water_vertices := PackedVector3Array()
	var water_normals := PackedVector3Array()
	var water_uvs := PackedVector2Array()
	var collision_faces := PackedVector3Array()
	var neighbors: Array[Vector3i] = [
		Vector3i.LEFT,
		Vector3i.RIGHT,
		Vector3i.DOWN,
		Vector3i.UP,
		Vector3i.FORWARD,
		Vector3i.BACK,
	]
	for y in range(world_height):
		for z in range(chunk_size):
			for x in range(chunk_size):
				var block_type := cells[_cell_index(x, y, z)]
				if block_type == BlockType.AIR:
					continue
				var world_position := Vector3i(coordinate.x * chunk_size + x, y, coordinate.y * chunk_size + z)
				var low := Vector3(x, y, z) * voxel_size
				var high := low + Vector3.ONE * voxel_size
				for face in range(neighbors.size()):
					var neighbor_position := world_position + neighbors[face]
					var neighbor_type := _neighbor_block_type(coordinate, cells, neighbor_position)
					if not _face_is_visible(block_type, neighbor_type):
						continue
					var tile := _texture_tile_for_face(block_type, face)
					if block_type == BlockType.WATER:
						_append_voxel_face(
							water_vertices,
							water_normals,
							water_uvs,
							collision_faces,
							low,
							high,
							face,
							tile,
							false
						)
					else:
						_append_voxel_face(
							vertices,
							normals,
							uvs,
							collision_faces,
							low,
							high,
							face,
							tile,
							_block_has_collision(block_type)
						)
	var mesh := ArrayMesh.new()
	if not vertices.is_empty():
		_add_mesh_surface(mesh, vertices, normals, uvs, _terrain_material)
	if not water_vertices.is_empty():
		_add_mesh_surface(mesh, water_vertices, water_normals, water_uvs, _water_material)
	_chunk_meshes[coordinate].mesh = mesh if not vertices.is_empty() or not water_vertices.is_empty() else null
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(collision_faces)
	_chunk_collisions[coordinate].shape = shape
	_chunk_collisions[coordinate].disabled = collision_faces.is_empty()


func _add_mesh_surface(
	mesh: ArrayMesh,
	vertices: PackedVector3Array,
	normals: PackedVector3Array,
	uvs: PackedVector2Array,
	material: Material
) -> void:
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(mesh.get_surface_count() - 1, material)


func _neighbor_block_type(coordinate: Vector2i, cells: PackedByteArray, world_position: Vector3i) -> int:
	if world_position.y < 0 or world_position.y >= world_height:
		return BlockType.AIR
	var neighbor_coordinate := _chunk_coordinate(world_position.x, world_position.z)
	if neighbor_coordinate == coordinate:
		var local := _local_position(world_position, coordinate)
		return cells[_cell_index(local.x, local.y, local.z)]
	if _chunk_cells.has(neighbor_coordinate):
		var neighbor_cells: PackedByteArray = _chunk_cells[neighbor_coordinate]
		var neighbor_local := _local_position(world_position, neighbor_coordinate)
		return neighbor_cells[_cell_index(neighbor_local.x, neighbor_local.y, neighbor_local.z)]
	return _base_block_at(world_position.x, world_position.y, world_position.z)


func _base_block_at(world_x: int, y: int, world_z: int) -> BlockType:
	var height := _terrain_height(world_x, world_z)
	if y > height:
		return BlockType.WATER if y <= sea_level else BlockType.AIR
	return _terrain_block_at_height(y, height, _biome_at(world_x, world_z, height))


func _face_is_visible(block_type: int, neighbor_type: int) -> bool:
	if neighbor_type == BlockType.AIR:
		return true
	return neighbor_type == BlockType.WATER and block_type != BlockType.WATER


func _block_has_collision(block_type: int) -> bool:
	return block_type != BlockType.AIR and block_type != BlockType.WATER and block_type != BlockType.LEAVES


func _texture_tile_for_face(block_type: int, face: int) -> int:
	match block_type:
		BlockType.GRASS:
			return TextureTile.GRASS_TOP if face == 3 else TextureTile.GRASS_SIDE
		BlockType.DIRT:
			return TextureTile.DIRT
		BlockType.STONE:
			return TextureTile.STONE
		BlockType.SAND:
			return TextureTile.SAND
		BlockType.SNOW:
			return TextureTile.SNOW
		BlockType.WATER:
			return TextureTile.WATER
		BlockType.WOOD:
			return TextureTile.WOOD_END if face == 2 or face == 3 else TextureTile.WOOD_SIDE
		BlockType.LEAVES:
			return TextureTile.LEAVES
		BlockType.MUD:
			return TextureTile.MUD
		BlockType.CLAY:
			return TextureTile.CLAY
	return TextureTile.STONE


func _append_voxel_face(
	vertices: PackedVector3Array,
	normals: PackedVector3Array,
	uvs: PackedVector2Array,
	collision_faces: PackedVector3Array,
	low: Vector3,
	high: Vector3,
	face: int,
	tile: int,
	collidable: bool
) -> void:
	var a: Vector3
	var b: Vector3
	var c: Vector3
	var d: Vector3
	var normal: Vector3
	match face:
		0:
			a = Vector3(low.x, low.y, low.z)
			b = Vector3(low.x, low.y, high.z)
			c = Vector3(low.x, high.y, high.z)
			d = Vector3(low.x, high.y, low.z)
			normal = Vector3.LEFT
		1:
			a = Vector3(high.x, low.y, high.z)
			b = Vector3(high.x, low.y, low.z)
			c = Vector3(high.x, high.y, low.z)
			d = Vector3(high.x, high.y, high.z)
			normal = Vector3.RIGHT
		2:
			a = Vector3(low.x, low.y, high.z)
			b = Vector3(low.x, low.y, low.z)
			c = Vector3(high.x, low.y, low.z)
			d = Vector3(high.x, low.y, high.z)
			normal = Vector3.DOWN
		3:
			a = Vector3(low.x, high.y, low.z)
			b = Vector3(low.x, high.y, high.z)
			c = Vector3(high.x, high.y, high.z)
			d = Vector3(high.x, high.y, low.z)
			normal = Vector3.UP
		4:
			a = Vector3(low.x, low.y, low.z)
			b = Vector3(low.x, high.y, low.z)
			c = Vector3(high.x, high.y, low.z)
			d = Vector3(high.x, low.y, low.z)
			normal = Vector3.FORWARD
		5:
			a = Vector3(high.x, low.y, high.z)
			b = Vector3(high.x, high.y, high.z)
			c = Vector3(low.x, high.y, high.z)
			d = Vector3(low.x, low.y, high.z)
			normal = Vector3.BACK
	var triangles: Array[Vector3] = [a, b, c, a, c, d]
	var texture_coordinates: Array[Vector2] = [
		Vector2(0.0, 0.0),
		Vector2(1.0, 0.0),
		Vector2(1.0, 1.0),
		Vector2(0.0, 0.0),
		Vector2(1.0, 1.0),
		Vector2(0.0, 1.0),
	]
	for index in range(triangles.size()):
		var vertex := triangles[index]
		vertices.append(vertex)
		normals.append(normal)
		uvs.append(_atlas_uv(tile, texture_coordinates[index]))
		if collidable:
			collision_faces.append(vertex)


func _atlas_uv(tile: int, tile_coordinate: Vector2) -> Vector2:
	var atlas_width := float(ATLAS_COLUMNS * ATLAS_TILE_SIZE)
	var atlas_height := float(ATLAS_ROWS * ATLAS_TILE_SIZE)
	var tile_x := tile % ATLAS_COLUMNS
	var tile_y := floori(float(tile) / ATLAS_COLUMNS)
	var inset := Vector2(0.5 / atlas_width, 0.5 / atlas_height)
	var minimum := Vector2(
		float(tile_x) / ATLAS_COLUMNS,
		float(tile_y) / ATLAS_ROWS
	) + inset
	var maximum := Vector2(
		float(tile_x + 1) / ATLAS_COLUMNS,
		float(tile_y + 1) / ATLAS_ROWS
	) - inset
	return Vector2(
		lerpf(minimum.x, maximum.x, tile_coordinate.x),
		lerpf(minimum.y, maximum.y, tile_coordinate.y)
	)
