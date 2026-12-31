@tool
extends EditorPlugin

const WORLD_SCRIPT = preload("res://addons/granular_physics/granular_world_3d.gd")
const INFINITE_WORLD_SCRIPT = preload("res://addons/granular_physics/infinite_voxel_world_3d.gd")


func _enter_tree() -> void:
	add_custom_type("GranularWorld3D", "Node3D", WORLD_SCRIPT, null)
	add_custom_type("InfiniteVoxelWorld3D", "Node3D", INFINITE_WORLD_SCRIPT, null)


func _exit_tree() -> void:
	remove_custom_type("InfiniteVoxelWorld3D")
	remove_custom_type("GranularWorld3D")
