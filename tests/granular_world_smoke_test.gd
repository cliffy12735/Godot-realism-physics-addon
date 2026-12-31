extends SceneTree

const WorldScript = preload("res://addons/granular_physics/granular_world_3d.gd")


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var world = WorldScript.new()
	world.grid_size = Vector3i(8, 8, 8)
	world.cell_size = 1.0
	world.simulation_rate = 10.0
	world.water_flow_chance = 0.0
	world.gas_flow_chance = 0.0
	world.smoke_lifetime_seconds = 1.0
	root.add_child(world)
	await process_frame

	assert(world.set_cell(Vector3i(2, 3, 2), WorldScript.MaterialType.SAND))
	world._simulate_step()
	assert(world.get_cell(Vector3i(2, 2, 2)) == WorldScript.MaterialType.SAND)
	assert(world.get_cell(Vector3i(2, 3, 2)) == WorldScript.MaterialType.EMPTY)

	assert(world.set_cell(Vector3i(4, 0, 4), WorldScript.MaterialType.SOLID))
	assert(world.set_cell(Vector3i(4, 1, 4), WorldScript.MaterialType.WATER))
	assert(world.set_cell(Vector3i(4, 2, 4), WorldScript.MaterialType.SAND))
	world._simulate_step()
	assert(world.get_cell(Vector3i(4, 1, 4)) == WorldScript.MaterialType.SAND)
	assert(world.get_cell(Vector3i(4, 2, 4)) == WorldScript.MaterialType.WATER)

	assert(world.set_cell(Vector3i(1, 1, 1), WorldScript.MaterialType.SMOKE))
	world._simulate_step()
	assert(world.get_cell(Vector3i(1, 2, 1)) == WorldScript.MaterialType.SMOKE)

	assert(world.set_cell(Vector3i(3, 3, 3), WorldScript.MaterialType.GRAVEL))
	world._simulate_step()
	assert(world.get_cell(Vector3i(3, 2, 3)) == WorldScript.MaterialType.GRAVEL)

	assert(world.set_cell(Vector3i(5, 0, 5), WorldScript.MaterialType.SOLID))
	assert(world.set_cell(Vector3i(5, 1, 5), WorldScript.MaterialType.WATER))
	assert(world.set_cell(Vector3i(5, 2, 5), WorldScript.MaterialType.OIL))
	world._simulate_step()
	assert(world.get_cell(Vector3i(5, 1, 5)) == WorldScript.MaterialType.OIL)
	assert(world.get_cell(Vector3i(5, 2, 5)) == WorldScript.MaterialType.WATER)

	assert(world.set_cell(Vector3i(6, 0, 6), WorldScript.MaterialType.SOLID))
	assert(world.set_cell(Vector3i(6, 1, 6), WorldScript.MaterialType.WATER))
	assert(world.set_cell(Vector3i(6, 2, 6), WorldScript.MaterialType.FIRE))
	world._simulate_step()
	assert(world.get_cell(Vector3i(6, 1, 6)) == WorldScript.MaterialType.STEAM)
	assert(world.get_cell(Vector3i(6, 2, 6)) == WorldScript.MaterialType.SMOKE)

	assert(world.set_cell(Vector3i(1, 0, 5), WorldScript.MaterialType.SOLID))
	assert(world.set_cell(Vector3i(1, 1, 5), WorldScript.MaterialType.OIL))
	assert(world.set_cell(Vector3i(2, 1, 5), WorldScript.MaterialType.FIRE))
	world._simulate_step()
	assert(world.get_cell(Vector3i(1, 1, 5)) == WorldScript.MaterialType.FIRE)

	world.smoke_lifetime_seconds = 0.1
	assert(world.set_cell(Vector3i(3, 3, 6), WorldScript.MaterialType.SMOKE))
	world._simulate_step()
	assert(world.get_cell(Vector3i(3, 3, 6)) == WorldScript.MaterialType.EMPTY)

	assert(world.set_cell(Vector3i(1, 1, 1), WorldScript.MaterialType.SOLID))
	assert(world.remove_at(Vector3(2.0, 1.5, 1.5)) == 1)
	assert(world.get_cell(Vector3i(1, 1, 1)) == WorldScript.MaterialType.EMPTY)
	assert(world.add_at(Vector3(2.01, 1.5, 1.5), WorldScript.MaterialType.SAND))
	assert(world.get_cell(Vector3i(2, 1, 1)) == WorldScript.MaterialType.SAND)

	world.queue_free()
	print("GranularWorld3D smoke tests passed.")
	quit()
