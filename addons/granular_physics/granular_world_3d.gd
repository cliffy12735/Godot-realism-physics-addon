extends Node3D

enum MaterialType {
	EMPTY,
	SAND,
	WATER,
	SOLID,
	SMOKE,
	STEAM,
	FIRE,
	GRAVEL,
	OIL,
	MAX,
}

const MAX_CELL_COUNT := 1_000_000

@export var grid_size := Vector3i(32, 20, 32)
@export_range(0.01, 2.0, 0.01) var cell_size := 0.1
@export_range(1.0, 60.0, 1.0) var simulation_rate := 10.0
@export_range(0.0, 1.0, 0.01) var water_flow_chance := 0.65
@export_range(0.0, 1.0, 0.01) var gas_flow_chance := 0.45
@export_range(0.1, 60.0, 0.1) var smoke_lifetime_seconds := 8.0
@export_range(0.1, 60.0, 0.1) var steam_lifetime_seconds := 4.0
@export_range(0.1, 60.0, 0.1) var fire_lifetime_seconds := 2.0
@export var sand_material: Material
@export var water_material: Material
@export var solid_material: Material
@export var smoke_material: Material
@export var steam_material: Material
@export var fire_material: Material
@export var gravel_material: Material
@export var oil_material: Material
@export_flags_3d_physics var collision_layer := 1

var _cells := PackedByteArray()
var _ages := PackedFloat32Array()
var _step_accumulator := 0.0
var _initialized := false
var _last_moved_index := -1
var _renderers: Array[MultiMeshInstance3D] = []
var _collision_shape: CollisionShape3D


func _ready() -> void:
	if grid_size.x <= 0 or grid_size.y <= 0 or grid_size.z <= 0:
		push_error("GranularWorld3D grid dimensions must all be greater than zero.")
		set_process(false)
		return
	if cell_size <= 0.0 or simulation_rate <= 0.0:
		push_error("GranularWorld3D cell_size and simulation_rate must be greater than zero.")
		set_process(false)
		return
	var cell_count := grid_size.x * grid_size.y * grid_size.z
	if cell_count > MAX_CELL_COUNT:
		push_error("GranularWorld3D grid exceeds the maximum of %d cells." % MAX_CELL_COUNT)
		set_process(false)
		return

	_cells.resize(cell_count)
	_cells.fill(MaterialType.EMPTY)
	_ages.resize(cell_count)
	_ages.fill(0.0)
	_create_renderers()
	_create_collision_body()
	_initialized = true
	_refresh_world(true)


func _process(delta: float) -> void:
	if not _initialized:
		return
	var step_duration := 1.0 / simulation_rate
	_step_accumulator = minf(_step_accumulator + delta, step_duration * 2.0)
	while _step_accumulator >= step_duration:
		_step_accumulator -= step_duration
		_simulate_step()


func set_cell(grid_position: Vector3i, material_type: MaterialType) -> bool:
	if not _initialized or not _is_inside(grid_position):
		return false
	if material_type < MaterialType.EMPTY or material_type >= MaterialType.MAX:
		push_error("GranularWorld3D received an unsupported material type.")
		return false
	var index := _index(grid_position)
	if _cells[index] == material_type:
		return true
	_cells[index] = material_type
	_ages[index] = 0.0
	_refresh_world(true)
	return true


func get_cell(grid_position: Vector3i) -> MaterialType:
	if not _initialized or not _is_inside(grid_position):
		return MaterialType.EMPTY
	return _cells[_index(grid_position)]


func add_at(world_position: Vector3, material_type: MaterialType) -> bool:
	if not _initialized:
		return false
	var local_position := to_local(world_position)
	var grid_position := Vector3i(
		floori(local_position.x / cell_size),
		floori(local_position.y / cell_size),
		floori(local_position.z / cell_size)
	)
	return set_cell(grid_position, material_type)


func remove_at(world_position: Vector3, radius: int = 0) -> int:
	if not _initialized or radius < 0:
		return 0
	var local_position := to_local(world_position)
	var center := Vector3i(
		floori(local_position.x / cell_size),
		floori(local_position.y / cell_size),
		floori(local_position.z / cell_size)
	)
	var removed := 0
	var closest_index := -1
	var closest_distance := INF
	var max_distance := (float(radius) + 0.9) * cell_size
	for y in range(center.y - radius - 2, center.y + radius + 3):
		for z in range(center.z - radius - 2, center.z + radius + 3):
			for x in range(center.x - radius - 2, center.x + radius + 3):
				var grid_position := Vector3i(x, y, z)
				if not _is_inside(grid_position):
					continue
				var index := _index(grid_position)
				if _cells[index] == MaterialType.EMPTY:
					continue
				var cell_center := (Vector3(grid_position) + Vector3.ONE * 0.5) * cell_size
				var distance := local_position.distance_to(cell_center)
				if distance > max_distance:
					continue
				if radius == 0:
					if distance < closest_distance:
						closest_distance = distance
						closest_index = index
				else:
					_cells[index] = MaterialType.EMPTY
					removed += 1
	if radius == 0 and closest_index >= 0:
		_cells[closest_index] = MaterialType.EMPTY
		removed = 1
	if removed > 0:
		_refresh_world(true)
	return removed


func _create_renderers() -> void:
	_renderers.resize(MaterialType.MAX)
	_renderers[MaterialType.SAND] = _create_multimesh_instance("Sand", _material_or_default(sand_material, Color(0.76, 0.59, 0.32)))
	_renderers[MaterialType.WATER] = _create_multimesh_instance("Water", _material_or_default(water_material, Color(0.15, 0.48, 0.9, 0.65)))
	_renderers[MaterialType.SOLID] = _create_multimesh_instance("Solid", _material_or_default(solid_material, Color(0.38, 0.4, 0.42)))
	_renderers[MaterialType.SMOKE] = _create_multimesh_instance("Smoke", _material_or_default(smoke_material, Color(0.3, 0.31, 0.34, 0.42)))
	_renderers[MaterialType.STEAM] = _create_multimesh_instance("Steam", _material_or_default(steam_material, Color(0.82, 0.88, 0.92, 0.4)))
	_renderers[MaterialType.FIRE] = _create_multimesh_instance("Fire", _material_or_default(fire_material, Color(1.0, 0.32, 0.04)))
	_renderers[MaterialType.GRAVEL] = _create_multimesh_instance("Gravel", _material_or_default(gravel_material, Color(0.43, 0.4, 0.35)))
	_renderers[MaterialType.OIL] = _create_multimesh_instance("Oil", _material_or_default(oil_material, Color(0.24, 0.18, 0.07, 0.88)))
	for material_type in [MaterialType.WATER, MaterialType.SMOKE, MaterialType.STEAM, MaterialType.FIRE, MaterialType.OIL]:
		_renderers[material_type].cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _create_multimesh_instance(node_name: String, material: Material) -> MultiMeshInstance3D:
	var mesh: Mesh
	if node_name == "Smoke" or node_name == "Steam" or node_name == "Fire":
		var sphere := SphereMesh.new()
		sphere.radius = cell_size * 0.45
		sphere.height = cell_size * 0.9
		sphere.radial_segments = 8
		sphere.rings = 4
		mesh = sphere
	else:
		var box := BoxMesh.new()
		box.size = Vector3.ONE * cell_size
		mesh = box
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = mesh
	var instance := MultiMeshInstance3D.new()
	instance.name = node_name
	instance.multimesh = multimesh
	instance.material_override = material
	add_child(instance)
	return instance


func _material_or_default(material: Material, color: Color) -> Material:
	if material != null:
		return material
	var standard_material := StandardMaterial3D.new()
	standard_material.albedo_color = color
	standard_material.roughness = 0.8
	if color.a < 1.0:
		standard_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		standard_material.roughness = 0.15
	return standard_material


func _create_collision_body() -> void:
	var body := StaticBody3D.new()
	body.name = "TerrainCollision"
	body.collision_layer = collision_layer
	body.collision_mask = 0
	add_child(body)
	_collision_shape = CollisionShape3D.new()
	_collision_shape.name = "TerrainShape"
	body.add_child(_collision_shape)


func _simulate_step() -> void:
	var active_cells: Array[int] = []
	var processed := PackedByteArray()
	processed.resize(_cells.size())
	for index in range(_cells.size()):
		if _cells[index] != MaterialType.EMPTY and _cells[index] != MaterialType.SOLID:
			active_cells.append(index)
	active_cells.shuffle()
	var changed := false
	for index in active_cells:
		if processed[index] != 0:
			continue
		var material_type := _cells[index]
		var position := _position_from_index(index)
		var cell_changed := false
		_last_moved_index = -1
		if material_type == MaterialType.SAND:
			cell_changed = _move_granular(position)
		elif material_type == MaterialType.WATER:
			cell_changed = _move_water(position)
		elif material_type == MaterialType.GRAVEL:
			cell_changed = _move_granular(position)
		elif material_type == MaterialType.OIL:
			cell_changed = _move_oil(position)
		elif material_type == MaterialType.SMOKE:
			cell_changed = _advance_gas(position, smoke_lifetime_seconds)
		elif material_type == MaterialType.STEAM:
			cell_changed = _advance_gas(position, steam_lifetime_seconds)
		elif material_type == MaterialType.FIRE:
			cell_changed = _advance_fire(position, processed)
		changed = cell_changed or changed
		if _last_moved_index >= 0:
			processed[index] = 1
			processed[_last_moved_index] = 1
			_last_moved_index = -1
		processed[index] = 1
	if changed:
		_refresh_world(true)


func _move_granular(position: Vector3i) -> bool:
	var down := position + Vector3i.DOWN
	if _is_empty(down) or _is_liquid(down):
		return _move_granular_cell(position, down)
	var diagonals: Array[Vector3i] = [
		Vector3i(-1, -1, 0),
		Vector3i(1, -1, 0),
		Vector3i(0, -1, -1),
		Vector3i(0, -1, 1),
	]
	diagonals.shuffle()
	for offset in diagonals:
		var destination := position + offset
		if _is_empty(destination) or _is_liquid(destination):
			return _move_granular_cell(position, destination)
	return false


func _move_water(position: Vector3i) -> bool:
	return _move_liquid(position, false)


func _move_oil(position: Vector3i) -> bool:
	return _move_liquid(position, true)


func _move_liquid(position: Vector3i, floats_on_water: bool) -> bool:
	var down := position + Vector3i.DOWN
	if _is_empty(down):
		return _move_cell(position, down)
	if floats_on_water and _is_water(down):
		return _swap_cells(position, down)
	var directions: Array[Vector3i] = [
		Vector3i.LEFT,
		Vector3i.RIGHT,
		Vector3i.FORWARD,
		Vector3i.BACK,
	]
	directions.shuffle()
	for direction in directions:
		var destination := position + direction
		if _is_empty(destination) and randf() < water_flow_chance:
			return _move_cell(position, destination)
	return false


func _advance_gas(position: Vector3i, lifetime: float) -> bool:
	var index := _index(position)
	_ages[index] += 1.0 / simulation_rate
	if _ages[index] >= lifetime:
		_cells[index] = MaterialType.EMPTY
		_ages[index] = 0.0
		return true
	return _move_buoyant(position)


func _advance_fire(position: Vector3i, processed: PackedByteArray) -> bool:
	var index := _index(position)
	var changed := false
	var neighbors: Array[Vector3i] = [
		Vector3i.LEFT,
		Vector3i.RIGHT,
		Vector3i.UP,
		Vector3i.DOWN,
		Vector3i.FORWARD,
		Vector3i.BACK,
	]
	for offset in neighbors:
		var neighbor := position + offset
		if not _is_inside(neighbor):
			continue
		var neighbor_index := _index(neighbor)
		if _cells[neighbor_index] == MaterialType.WATER:
			_cells[neighbor_index] = MaterialType.STEAM
			_ages[neighbor_index] = 0.0
			_cells[index] = MaterialType.SMOKE
			_ages[index] = 0.0
			processed[neighbor_index] = 1
			return true
		if _cells[neighbor_index] == MaterialType.OIL:
			_cells[neighbor_index] = MaterialType.FIRE
			_ages[neighbor_index] = 0.0
			processed[neighbor_index] = 1
			changed = true

	_ages[index] += 1.0 / simulation_rate
	if _ages[index] >= fire_lifetime_seconds:
		_cells[index] = MaterialType.SMOKE
		_ages[index] = 0.0
		return true
	if _move_buoyant(position):
		_cells[index] = MaterialType.SMOKE
		_ages[index] = 0.0
		return true
	return changed


func _move_buoyant(position: Vector3i) -> bool:
	var up := position + Vector3i.UP
	if _is_empty(up):
		return _move_cell(position, up)
	var diagonals: Array[Vector3i] = [
		Vector3i(-1, 1, 0),
		Vector3i(1, 1, 0),
		Vector3i(0, 1, -1),
		Vector3i(0, 1, 1),
	]
	diagonals.shuffle()
	for offset in diagonals:
		var destination := position + offset
		if _is_empty(destination) and randf() < gas_flow_chance:
			return _move_cell(position, destination)
	var directions: Array[Vector3i] = [
		Vector3i.LEFT,
		Vector3i.RIGHT,
		Vector3i.FORWARD,
		Vector3i.BACK,
	]
	directions.shuffle()
	for direction in directions:
		var destination := position + direction
		if _is_empty(destination) and randf() < gas_flow_chance:
			return _move_cell(position, destination)
	return false


func _move_cell(from: Vector3i, to: Vector3i) -> bool:
	if not _is_inside(to) or not _is_empty(to):
		return false
	var from_index := _index(from)
	var to_index := _index(to)
	_cells[to_index] = _cells[from_index]
	_ages[to_index] = _ages[from_index]
	_cells[from_index] = MaterialType.EMPTY
	_ages[from_index] = 0.0
	_last_moved_index = to_index
	return true


func _move_granular_cell(from: Vector3i, to: Vector3i) -> bool:
	if not _is_inside(to):
		return false
	var from_index := _index(from)
	var to_index := _index(to)
	var grain_type := _cells[from_index]
	if _is_liquid(to):
		_cells[from_index] = _cells[to_index]
		_ages[from_index] = _ages[to_index]
	else:
		_cells[from_index] = MaterialType.EMPTY
		_ages[from_index] = 0.0
	_cells[to_index] = grain_type
	_ages[to_index] = 0.0
	_last_moved_index = to_index
	return true


func _swap_cells(first: Vector3i, second: Vector3i) -> bool:
	var first_index := _index(first)
	var second_index := _index(second)
	var first_type := _cells[first_index]
	var first_age := _ages[first_index]
	_cells[first_index] = _cells[second_index]
	_ages[first_index] = _ages[second_index]
	_cells[second_index] = first_type
	_ages[second_index] = first_age
	_last_moved_index = second_index
	return true


func _refresh_world(rebuild_collision: bool) -> void:
	var transforms_by_type: Dictionary = {}
	for material_type in range(MaterialType.MAX):
		transforms_by_type[material_type] = []
	for index in range(_cells.size()):
		var material_type := _cells[index]
		if material_type == MaterialType.EMPTY:
			continue
		var position := _position_from_index(index)
		var origin := (Vector3(position) + Vector3.ONE * 0.5) * cell_size
		var instance_transform := Transform3D(Basis.IDENTITY, origin)
		transforms_by_type[material_type].append(instance_transform)
	for material_type in range(1, MaterialType.MAX):
		_set_instance_transforms(_renderers[material_type], transforms_by_type[material_type])
	if rebuild_collision:
		_rebuild_collision()


func _set_instance_transforms(instance: MultiMeshInstance3D, transforms: Array) -> void:
	var multimesh := instance.multimesh
	multimesh.instance_count = transforms.size()
	for index in range(transforms.size()):
		var instance_transform: Transform3D = transforms[index]
		multimesh.set_instance_transform(index, instance_transform)


func _rebuild_collision() -> void:
	var faces := PackedVector3Array()
	for index in range(_cells.size()):
		var material_type := _cells[index]
		if not _blocks_collision(material_type):
			continue
		var position := _position_from_index(index)
		var base := Vector3(position) * cell_size
		var low := base
		var high := base + Vector3.ONE * cell_size
		if _is_non_colliding(position + Vector3i.LEFT):
			_append_face(faces, Vector3(low.x, low.y, low.z), Vector3(low.x, low.y, high.z), Vector3(low.x, high.y, high.z), Vector3(low.x, high.y, low.z))
		if _is_non_colliding(position + Vector3i.RIGHT):
			_append_face(faces, Vector3(high.x, low.y, high.z), Vector3(high.x, low.y, low.z), Vector3(high.x, high.y, low.z), Vector3(high.x, high.y, high.z))
		if _is_non_colliding(position + Vector3i.DOWN):
			_append_face(faces, Vector3(low.x, low.y, high.z), Vector3(low.x, low.y, low.z), Vector3(high.x, low.y, low.z), Vector3(high.x, low.y, high.z))
		if _is_non_colliding(position + Vector3i.UP):
			_append_face(faces, Vector3(low.x, high.y, low.z), Vector3(low.x, high.y, high.z), Vector3(high.x, high.y, high.z), Vector3(high.x, high.y, low.z))
		if _is_non_colliding(position + Vector3i.FORWARD):
			_append_face(faces, Vector3(low.x, low.y, low.z), Vector3(low.x, high.y, low.z), Vector3(high.x, high.y, low.z), Vector3(high.x, low.y, low.z))
		if _is_non_colliding(position + Vector3i.BACK):
			_append_face(faces, Vector3(high.x, low.y, high.z), Vector3(high.x, high.y, high.z), Vector3(low.x, high.y, high.z), Vector3(low.x, low.y, high.z))
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(faces)
	_collision_shape.shape = shape
	_collision_shape.disabled = faces.is_empty()


func _append_face(faces: PackedVector3Array, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	faces.append_array(PackedVector3Array([a, b, c, a, c, d]))


func _is_empty(position: Vector3i) -> bool:
	return _is_inside(position) and _cells[_index(position)] == MaterialType.EMPTY


func _is_water(position: Vector3i) -> bool:
	return _is_inside(position) and _cells[_index(position)] == MaterialType.WATER


func _is_liquid(position: Vector3i) -> bool:
	return _is_inside(position) and (
		_cells[_index(position)] == MaterialType.WATER
		or _cells[_index(position)] == MaterialType.OIL
	)


func _blocks_collision(material_type: int) -> bool:
	return (
		material_type == MaterialType.SAND
		or material_type == MaterialType.GRAVEL
		or material_type == MaterialType.SOLID
	)


func _is_non_colliding(position: Vector3i) -> bool:
	return not _is_inside(position) or not _blocks_collision(_cells[_index(position)])


func _is_inside(position: Vector3i) -> bool:
	return (
		position.x >= 0 and position.x < grid_size.x
		and position.y >= 0 and position.y < grid_size.y
		and position.z >= 0 and position.z < grid_size.z
	)


func _index(position: Vector3i) -> int:
	return position.x + grid_size.x * (position.z + grid_size.z * position.y)


func _position_from_index(index: int) -> Vector3i:
	var plane_size := grid_size.x * grid_size.z
	var y := int(index / plane_size)
	var remainder := index - y * plane_size
	var z := int(remainder / grid_size.x)
	var x := remainder - z * grid_size.x
	return Vector3i(x, y, z)
