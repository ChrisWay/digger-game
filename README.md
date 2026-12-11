# Digger Game

A 3D game about driving diggers (mini digger, backhoe loader, big excavator)
and reshaping realistic, deformable ground: dig holes and trenches, build piles
of dirt and sand, and watch the material slump the way real spoil does.

Built with **Godot 4** (GDScript). The project targets Godot 4.3 or newer and
has been checked on 4.3; newer 4.x versions will offer to upgrade the project
file when you open it.

## Status

Early prototype. There is no digger yet: a debug "bucket" tool controlled with
the mouse lets you dig and dump material so the terrain can be tuned first.

## Running

1. Install Godot 4.3+ (standard build, not .NET) from https://godotengine.org/download
2. Open Godot, choose **Import**, and pick this folder's `project.godot`.
3. Press **F5** (Run Project).

### Controls

| Input | Action |
|---|---|
| Left mouse (hold) | Dig into the bucket |
| Right mouse (hold) | Dump the bucket |
| `[` / `]` | Smaller / larger brush |
| `I` | Toggle infinite bucket (debug) |
| `R` | Reset the terrain |
| Middle mouse drag | Orbit camera |
| Shift + middle mouse drag | Pan camera |
| Mouse wheel | Zoom |
| `WASD` / arrows | Pan |
| `Q` / `E` | Rotate |

## How the ground works

`scripts/terrain/dig_terrain.gd` (`DigTerrain`) is a heightfield: a grid of
columns, 0.25 m apart by default. Each column stores its surface height and how
much of that is **loose** material sitting on **compacted** native ground.

- **Loose material** (anything you dump, or that breaks off a wall) slides
  downhill until no slope is steeper than its angle of repose
  (`loose_repose_deg`, default 34°).
- **Compacted ground** can stand much steeper (`solid_repose_deg`, default 70°),
  so freshly dug trench walls hold their shape. Anything steeper collapses into
  loose material, which then slumps.
- **Volume is conserved.** The bucket can only dump what it dug, and settling
  only moves material around.

Settling is a relaxation pass over neighbouring columns (including diagonals)
that only runs over the area that is still moving, so it costs nothing once the
ground is at rest. The mesh is split into chunks and only the touched chunks
are rebuilt; collision is a `HeightMapShape3D` fed from the same height array.

Tuning knobs are exported on the `Terrain` node in `scenes/main.tscn`.

## Tests

Headless checks for volume conservation and slope behaviour:

```sh
godot --headless --path . -s res://tests/test_terrain.gd
```

It prints `ALL TESTS PASSED` and exits with code 0 on success. (On the headless
renderer you may also see harmless `mesh_get_surface_count` errors.)

## Layout

```
project.godot            Godot project settings
scenes/main.tscn         Main scene: terrain, camera, light, debug tool, HUD
scripts/terrain/         Deformable terrain simulation and rendering
scripts/camera/          Orbit camera
scripts/tools/           Debug dig/dump bucket
scripts/ui/              On-screen help
tests/                   Headless tests
```

## Ideas for next steps

- A first drivable digger (tracked mini digger with boom, arm and bucket)
  whose bucket uses `DigTerrain.dig()` / `deposit()`.
- Several materials (topsoil, clay, sand, gravel) with their own repose angles.
- A larger world with terrain streaming, and a GPU (compute shader) version of
  the settling pass if the GDScript one becomes a bottleneck.
