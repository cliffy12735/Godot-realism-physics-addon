extends SceneTree

const WorldScript = preload("res://addons/granular_physics/infinite_voxel_world_3d.gd")


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var target := Node3D.new()
	root.add_child(target)
	var world = WorldScript.new()
	world.target = target
	world.chunk_size = 8
	world.world_height = 32
	world.sea_level = 8
	world.view_distance_chunks = 1
	world.randomize_seed = false
	world.world_seed = 12345
	root.add_child(world)
	await process_frame

	assert(world.get_loaded_chunk_count() == 9)
	var height: int = world.get_surface_height(Vector2i(2, 2))
	assert(height >= 3 and height < world.world_height)
	assert(world.get_block(Vector3i(2, height, 2)) != WorldScript.BlockType.AIR)
	assert(world.get_biome(Vector2i(2, 2)) >= WorldScript.Biome.PLAINS)
	var generated_tree_blocks := 0
	for x in range(-8, 16):
		for z in range(-8, 16):
			for y in range(world.world_height):
				var block_type = world.get_block(Vector3i(x, y, z))
				if block_type == WorldScript.BlockType.WOOD or block_type == WorldScript.BlockType.LEAVES:
					generated_tree_blocks += 1
	assert(generated_tree_blocks > 0)

	var edited_position := Vector3i(2, height + 1, 2)
	assert(world.set_block(edited_position, WorldScript.BlockType.WOOD))
	assert(world.get_block(edited_position) == WorldScript.BlockType.WOOD)
	var hit_position := Vector3(
		(edited_position.x + 1) * world.voxel_size,
		(edited_position.y + 0.5) * world.voxel_size,
		(edited_position.z + 0.5) * world.voxel_size
	)
	assert(world.remove_block_at(hit_position) == 1)
	assert(world.get_block(edited_position) == WorldScript.BlockType.AIR)
	assert(world.add_block_at(hit_position + Vector3.RIGHT * world.voxel_size * 0.01, WorldScript.BlockType.STONE))
	assert(world.get_block(Vector3i(edited_position.x + 1, edited_position.y, edited_position.z)) == WorldScript.BlockType.STONE)
	assert(world.set_block(edited_position, WorldScript.BlockType.LEAVES))

	var water_position := Vector3i(4, world.world_height - 1, 4)
	assert(world.set_block(water_position, WorldScript.BlockType.WATER))
	var chunk_coordinate: Vector2i = world._chunk_coordinate(water_position.x, water_position.z)
	var chunk_mesh: ArrayMesh = world._chunk_meshes[chunk_coordinate].mesh
	assert(chunk_mesh.get_surface_count() == 2)
	var texture_uvs: PackedVector2Array = chunk_mesh.surface_get_arrays(0)[Mesh.ARRAY_TEX_UV]
	assert(not texture_uvs.is_empty())
	assert(world._terrain_material.albedo_texture is ImageTexture)

	target.position = Vector3(1000.0, 0.0, 0.0)
	world._update_streaming()
	assert(world.get_loaded_chunk_count() == 9)
	target.position = Vector3.ZERO
	world._update_streaming()
	assert(world.get_block(edited_position) == WorldScript.BlockType.LEAVES)

	world.queue_free()
	target.queue_free()
	print("InfiniteVoxelWorld3D smoke tests passed.")
	quit()
