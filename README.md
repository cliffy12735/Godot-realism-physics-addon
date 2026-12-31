# Granular Physics for Godot

A small Godot 4.8 addon prototype for interactive 3D material simulation. It uses a voxel grid: sand and gravel fall and pile up, water flows, oil floats on water, smoke and steam rise and fade, and fire rises, ignites oil, and turns adjacent water into steam. The world has static collision for sand, gravel, and solid cells, making it usable with standard desktop or XR physics bodies.

This is a real-time game simulation, not a fluid-dynamics or geotechnical solver. It is intended as a foundation for gameplay and visual experimentation.

## Install

Open this repository as a Godot project to try the addon; the plugin is enabled in the included project settings. To use it in another project, copy `addons/granular_physics` into that project's `addons` folder, then enable **Granular Physics** in **Project > Project Settings > Plugins**. The plugin adds `GranularWorld3D` and `InfiniteVoxelWorld3D` nodes.

The addon needs no XR-specific plugin or controller implementation. XR controller raycasts can call the same world-editing methods used by desktop interactions.

## Infinite generated terrain

Add an `InfiniteVoxelWorld3D` node and assign the player or camera to its `target` property. It streams square chunks around that node as it moves, using a random seed by default. Turn off `randomize_seed` and set `world_seed` to make a world repeatable. Generation includes plains, forests, deserts, beaches, badlands, snowy regions, taiga, swamps, savannas, jungles, alpine terrain, water, and biome-shaped tree canopies.

Generated terrain uses a procedural pixel-texture atlas for grass tops/sides, dirt, stone, sand, snow, water, wood ends/bark, leaves, mud, and clay. Texture and terrain patterns both use the world seed.

The terrain supports block edits through `set_block()` / `get_block()` using grid coordinates, plus `add_block_at()` / `remove_block_at()` for world-space raycast interactions. `get_block()` returns air for unloaded chunks; edits survive chunk unload/reload during the current run, but are not saved between game sessions. The world is horizontally streamed and has a fixed `world_height`; chunk generation currently happens on the main thread.

```gdscript
if raycast.is_colliding():
    var hit_position: Vector3 = raycast.get_collision_point()
    var hit_normal: Vector3 = raycast.get_collision_normal()
    world.remove_block_at(hit_position)
    world.add_block_at(hit_position + hit_normal * world.voxel_size * 0.01, InfiniteVoxelWorldScript.BlockType.STONE)
```

This generator is a separate node from `GranularWorld3D`: generated terrain is static voxel terrain, while the sand, water, smoke, fire, gravel, and oil simulation remains in the bounded granular sandbox.

## Use

Cells are addressed in grid coordinates, with Y as the vertical axis:

```gdscript
const GranularWorldScript = preload("res://addons/granular_physics/granular_world_3d.gd")

world.set_cell(Vector3i(12, 12, 12), GranularWorldScript.MaterialType.SAND)
world.set_cell(Vector3i(12, 15, 12), GranularWorldScript.MaterialType.WATER)
world.set_cell(Vector3i(14, 16, 12), GranularWorldScript.MaterialType.FIRE)
```

For a raycast-based controller interaction:

```gdscript
if raycast.is_colliding():
    var hit_position: Vector3 = raycast.get_collision_point()
    var hit_normal: Vector3 = raycast.get_collision_normal()
    world.remove_at(hit_position)
    world.add_at(hit_position + hit_normal * world.cell_size * 0.01, GranularWorldScript.MaterialType.SAND)
```

`add_at()` accepts a world-space position and returns `false` if the target cell is outside the grid or occupied. `remove_at()` removes material near a world-space point and returns the number of cells removed; its optional radius is measured in cells. `set_cell()` and `get_cell()` use grid-space coordinates.

The grid defaults to 32 x 20 x 32 cells at 10 cm per cell. Adjust `grid_size`, `cell_size`, `simulation_rate`, flow chances, gas/fire lifetimes, and the material resources in the Inspector. Place and orient the node to position the simulation volume in the scene. Add a floor or container around it if you need a basin; cells outside the grid are treated as blocked by the simulation.

## XR notes

The simulation is independent of input devices, so it can be used in an OpenXR scene. Point an XR controller's `RayCast3D` at the terrain and call `remove_at()` / `add_at()` as shown above. Ensure the XR player collision mask includes the world's `collision_layer`. Sand, gravel, and solid cells collide; liquids, gases, and fire do not block the player. Test performance on the target headset: rebuilding terrain collision after changes is relatively expensive.

## Current limitations

- The simulation uses discrete cubic cells, not smooth meshes or real fluid equations.
- The granular material simulation is limited to one million cells; larger dynamic sand/water simulations need localized chunk updates.
- Water and oil do not conserve pressure like a full fluid solver and may spread unevenly; smoke and steam use simple buoyancy and timed fading.
- Fire only ignites oil and evaporates adjacent water; there is no temperature field or general combustion system.
- Infinite terrain chunk generation is synchronous and can cause frame spikes; optimize or move generation off-thread before targeting standalone VR.
- Rendering and collision are rebuilt after simulation steps; large grids may not be suitable for standalone VR without further optimization.
