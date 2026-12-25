# Digger Game

A 3D game about driving diggers (mini digger, backhoe loader, big excavator)
and reshaping realistic, deformable ground: dig holes and trenches, build piles
of dirt and sand, and watch the material slump the way real spoil does.

Built with **Godot 4.8 .NET**: GDScript, with C# for the heavy work on the ground and the sound.

## Status

Playable prototype on a 128 m fenced site with four machines (press `Tab` to switch):

- **Mini digger** (~2.5 t, 60 L bucket, dozer blade)
- **Backhoe loader** (~8 t, 1 m³ front loader bucket and 0.2 m³ backhoe).
  Press `V` to swivel the seat between the loader and the backhoe.
- **20 t excavator** (1 m³ bucket)
- **Roller** (single smooth drum). Press `V` to switch the vibration on.

Dig, dump spoil, build piles and push soil around. No soil is made or lost,
but it bulks up when you dig it and packs down when you roll it.

### Levels

The game opens on the menu (`Esc`, or Start on a gamepad, brings it back
at any time). There are nine training levels, each teaching one skill, and the
five site jobs below:

| Training | Machine | Teaches |
|---|---|---|
| 1. First drive | Mini digger | Tracks, turning on the spot, cameras |
| 2. Know your levers | Mini digger | Boom, stick, bucket and swing, one at a time and then together |
| 3. Dig and dump | Mini digger | The dig cycle: reach, bite, fill, lift, swing, dump |
| 4. Dig to a depth | Mini digger | The level colours and the depth readout |
| 5. Push with the blade | Mini digger | The dozer blade |
| 6. Use the front bucket | Backhoe loader | Steering, loading from a pile, carrying |
| 7. Dig with the backhoe | Backhoe loader | Swivelling the seat, stabilisers, the rear arm |
| 8. Load a truck | 20 t excavator | Stopping a heavy swing, loading a tipper |
| 9. Roll it firm | Roller | Vibration and compacting |

During training a panel at the bottom says what to do next and shows the
machine's joysticks and levers. The ones you need pulse amber, and whatever you
push lights up green. The prompts switch between keyboard and gamepad
names depending on which you last touched. If you're on a step for a while, a
tip appears.

Finishing a level unlocks the ones that build on it: each site job needs the
training for its machine. Every level has three stars: finish it, finish it
in time, and do it cleanly (don't tip over, and don't over-dig where depth
matters). A star is kept once earned, and stars add up to a rank. Progress is
saved in `user://career.cfg`. The menu can also unlock every level at once.

**Free dig** is the open site: every machine, every job and the terrain brush,
nothing locked and nothing scored. There are five sites in the menu, and each
one is kept: the holes and heaps, water and pumps, the machines and what is in
their buckets, the truck, the weather and how far you got with the jobs. A site saves itself every
minute, and whenever you open the menu, switch to another window or quit, so
there is no save button. **Clear this site** in the menu (or `F5` twice on the
site) starts it afresh.

### Jobs

The panel at the top right shows the current job. In free dig, press `M` for the next one.
Progress is measured from the ground itself:

1. **Dig the footings**: a pegged-out 4 m × 3 m pit with a flat bottom 1 m
   below the average original ground (mini digger). Over-digging is flagged.
2. **Move the sand**: shift 8 m³ of delivered sand into a roped-off bay
   (backhoe loader).
3. **Level the pad**: grade 6 m × 6 m to a laser level within ±6 cm (blade).
4. **Load the trucks**: fill three 4 m³ tippers (20 t excavator). Soil that
   falls into the body is caught. A full truck drives off, and the next one
   reverses in.
5. **Roll the fill**: a 30 cm layer of fill is spread on a 6 m × 4 m pad.
   Roll it until at least 90% of it is compacted (roller).

On the footings and the pad the target level is painted onto the ground
inside the footprint. White contour lines mark every 25 cm above the level,
so you can count them down. The ground turns amber over the last half metre,
green within tolerance, orange when it is a little low and red when it is
over-dug (on the pad, red means it needs filling). While your bucket is over
the job, a panel at the bottom of the screen shows how far its cutting edge,
and the ground under it, are from the level, like a machine-control display.

## Playing on Windows

You don't need Godot to play. GitHub builds a Windows version of every pull
request and every change to `main`:

1. Open [the latest builds](https://github.com/ChrisWay/digger-game/actions/workflows/windows-build.yml?query=branch%3Amain)
   (sign in to GitHub first) and pick the newest one with a green tick.
2. Download **DiggerGame-windows** at the bottom of its page.
3. Extract the whole zip and run `DiggerGame.exe`. It needs the
   `data_DiggerGame_windows_x86_64` folder beside it.

The game isn't signed, so Windows may say it "protected your PC" the first time.
Choose **More info**, then **Run anyway**. It needs 64-bit Windows and a graphics
card with Vulkan or Direct3D 12.

Builds are deleted after 90 days. To publish one for good, push a version tag. It
appears under [Releases](https://github.com/ChrisWay/digger-game/releases), where
anyone can download it without signing in:

```sh
git tag v0.1.0
git push origin v0.1.0
```

The build is described in `.github/workflows/windows-build.yml` and uses the **Windows**
preset in `export_presets.cfg`. When you move to a newer Godot, change
`GODOT_VERSION` in the first and in `tests.yml`, and the `Godot.NET.Sdk` version in `DiggerGame.csproj`.

## Running from source

1. Install the **.NET** build of Godot 4.8 from https://godotengine.org/download
   (the standard build can't run the game's C#) and the
   [.NET 10 SDK](https://dotnet.microsoft.com/download).
2. Open Godot, choose **Import**, and pick this folder's `project.godot`.
3. Press **F5** (Run Project). Godot builds the C# part first.

### Controls

The arm uses the ISO layout found on most real excavators. On a keyboard the
left joystick is the arrow keys and the right joystick is IJKL.

| Input | Keyboard | Gamepad |
|---|---|---|
| Drive forward / back | `W` / `S` | Tracked: LT / RT drive the left / right track forward, LB / RB backward. Wheeled: RT go, LT brake / reverse |
| Turn | `A` / `D` | Tracked: run the tracks at different speeds. Wheeled: left stick or D-pad |
| Slew (swing the house) | `←` / `→` | Left stick X |
| Stick out / in | `↑` / `↓` | Left stick Y |
| Boom up / down | `I` / `K` | Right stick Y (push = down) |
| Bucket curl (dig) / dump | `J` / `L` | Right stick X |
| Dozer blade up / down | `T` / `G` | D-pad up / down |
| Switch machine | `Tab` | Y |
| Backhoe loader: swivel seat (loader / backhoe). Roller: vibration | `V` | X |
| Level menu | `Esc` | Start |
| Choose / go back in the menu | `Enter` / `Esc` | A / B |
| Next job (free dig) | `M` | |
| Rain on / off | `R` | |
| Put a pump in the nearest water, or pick it up | `P` | B |
| Cycle camera (follow, cab, free) | `C` | Back |
| Look / orbit | Middle mouse drag | |
| Zoom | Mouse wheel | |
| Right a tipped machine | `Backspace` | |
| Reset the site, or start the level again | `F5` | |
| Fullscreen on / off (or drag the window edges to resize) | `F11` | |
| Timing overlay (where the frame time goes) | `F3` | |
| Quieter / louder (or the slider in the menu) | `-` / `=` | |
| Sound off / on | `N` | |
| Hide help | `H` | |

In **free camera** mode the machine is parked and a debug terrain brush is
active: left mouse digs, right mouse dumps, `[` `]` resize, `I` toggles an
infinite bucket, `1`-`4` pick its material (topsoil, clay, sand, gravel), `WASD` / `Q` `E` move the camera. On a gamepad, the left stick pans, the right stick orbits, and RT / LT zoom in and out.

On the backhoe loader facing front, `W`/`S` are throttle and brake/reverse,
`A`/`D` steer, `I`/`K` lift the loader arms and `J`/`L` curl and dump the
bucket. Facing rear, the stabilisers go down and the backhoe uses the same
layout as the excavators.

### Digging tips

Lower the boom until the teeth touch the ground, then pull the stick in while
curling the bucket. Lift with the boom, swing, and open the bucket (`L`) to
dump. A full bucket can't take more soil, so it shoves it along instead. Hard,
undisturbed ground slows the hydraulics down. Loose spoil digs easily.

With the loader, lower the bucket flat on the ground and drive into a pile,
then curl back (`J`) and lift (`I`) before driving off.

## How the ground works

`scripts/terrain/dig_terrain.gd` (`DigTerrain`) is a heightfield: a grid of
columns, 6.25 cm apart (a 128 m square site, about four million columns). Each column stores its surface
height and how much of that is **loose** material, broken down by material,
sitting on **undisturbed** native ground.

- **Materials** (`scripts/terrain/soil.gd`): topsoil, clay, sand and gravel.
  Each has its own loose angle of repose, the steepest face it holds when
  undisturbed, a colour and a density. Sand spreads wide and low (31°) and
  sand trench walls cave in. Clay spoil stands at 42° and a clay trench wall
  holds almost vertical. All of these numbers are guesses to tune by feel.
- **Strata**: native ground is topsoil (35 cm) over clay, with pockets of sand
  between 0.35 and 1.8 m deep and gravel below 2.2 m. What comes out in the
  bucket depends on where and how deep you dig. The HUD shows the bucket's mix.
- **Loose material** slides downhill until no slope is steeper than the angle
  of repose of what it's made of. Mixed soil uses a blend.
- **Loose material lies in layers**, in the order it was tipped: clay tipped on a
  sand heap covers the sand, slides over it and is dug off first. The slope
  depends on the top 10 cm. A column has up to four layers (`LAYERS`). When it needs
  more, the two that differ least are mixed. A skim under 4 cm (`LAYER_THIN`)
  mixes with what lands on it. A bucket or truck still mixes what is in it, so a
  load of two soils makes one layer of the mix.
- **Slides take time.** Soil that starts to move picks up speed, and what it
  lands on is carried along, so a 1.7 m sand pit caves in over about a second
  and a half while a bucketful settles almost at once. Tune it with
  `slide_accel`, `slide_start`, `slide_max` and `slide_layer` on the `Terrain`
  node (guesses).
- **Dug soil bulks up** (`Soil.SWELL`): 1 m³ of clay in the ground makes 1.3 m³
  of spoil, topsoil 1.25 m³, sand and gravel 1.12 m³ (guesses from typical
  earthmoving figures). So a spoil heap is bigger than its hole, the spoil
  doesn't all fit back in, and a pit fills more trucks than it measures. Buckets
  and trucks hold loose soil.
- **Rain** (`R`) soaks the ground over about a minute and it dries over a
  few minutes. Wet clay and topsoil slump (clay trench walls cave in), while
  damp sand stands steeper than dry sand. Gravel barely changes. Wet ground
  looks darker and shinier.
- **Water** collects in pits, trenches and ruts while it rains: see
  "How the water works" below.
- **Tracks and tyres** sink into loose material (up to 25 cm) and shove it
  out to the sides, leaving ruts. Native ground is firm, so there they only
  leave marks: see "Track and tyre marks" below.
- **Compaction**: every loose column also stores how compacted it is (0 to
  1). Each pass of a track, tyre or roller drum adds a bit (tracks 0.15,
  tyres 0.22, the roller 0.2 static or 0.5 vibrating). Compacted fill stands
  at nearly the angle of the native ground, carries machines without rutting
  and looks darker. Fresh spoil tipped on top is uncompacted, so a column's
  compaction is diluted by whatever lands on it. A smooth drum squeezes fill
  in place instead of shoving it aside. Compacting squeezes out the room the
  soil gained when it was dug: fully rolled fill takes up as much as it did in
  the ground, so a rolled layer sinks by up to a fifth. Packing reaches about
  40 cm down (`compact_reach`), so thicker fill takes more passes.
- **Native ground** stands steeper. An over-steep face collapses into loose
  material of whatever it was made of, which then slumps.
- **Soil is conserved per material.** Each column stores its loose soil as the
  thickness it had in the ground, and how much room it takes up now follows from
  that and its compaction (`DigTerrain.soil_volume`, `Soil.in_ground`).

### What it looks like close up

There are no image files: `SoilLook` generates two tiling detail textures
(lumps and fine grain) when the game starts, and the ground shader
(`shaders/terrain.gdshader`) uses them for crumbs, grain and grass blades. Chunks
near the camera also hand the shader their soil as a texture, so the edges
between grass and different soils are ragged instead of following the grid.

Clods and stones lie on loose soil within 18 m of the camera
(`shaders/clods.gdshader`): big ones on clay, crumbs on topsoil, none on sand or
rolled fill. The graphics card places them, and they tumble when the soil under
them moves. `clods_per_cell` on the `Terrain` node sets how many there are (0
turns them off). Dry soil throws up dust where it lands or slides
(`SoilDust`; `strength` 0 turns it off), and damp soil doesn't.

### Track and tyre marks

Everything that drives leaves the print of its own tread: the bars of a rubber
track, the grousers of a steel one, the chevrons of a tyre. On grass one pass
flattens a pale strip with dents in it. More passes wear it down to the soil, and
turning on the spot tears it up at once. Wet and loose ground takes a deeper
print, and the roller's drum irons prints out. The dump truck leaves them too.

`GroundMarks` (`scripts/world/ground_marks.gd`) splits the site into 4 m tiles and
gives a tile a picture (1.7 cm per texel) when something first drives over it. It
holds how deep the tread pressed and how worn the surface is. The ground
shader turns that into slopes, flattened grass and bare soil
(`shaders/marks.gdshaderinc`), and clods that were driven over are left out. A
print is made where a track or tyre has just left the ground. Marks are only for show:
they don't move soil or change how the ground behaves.

Marks go where the ground has risen or fallen by about 2 cm since (`buried_at`), so
digging, tipping and slides wipe them. They are kept with a saved site. At most
256 tiles (`MAX_TILES`, a quarter of the site) have marks, and then the ones driven
over longest ago go. `strength` on the `Marks` node sets how strong they are (0 turns them
off). How fast grass wears is a guess.

Settling is a relaxation pass over neighbouring columns (including diagonals)
that only runs over the area that is still moving, so it costs nothing once the
ground is at rest. The mesh is split into 4 m chunks and only the touched chunks
are rebuilt. Chunks further from the camera are drawn at 1/2, 1/4 or 1/8 detail,
with skirts hiding the seams. Each chunk has its own `HeightMapShape3D` for
collision, so digging only updates a small shape.

### The C# part

GDScript is too slow to go over every column of moving ground each frame, or to work
out every sample of sound (see [Sound](#sound)), so those loops are in C#. The ground
itself is kept there too. `DigTerrain` is what the rest of the game talks to, and it
passes everything on to `Ground.cs`, which has the parts:

- `SoilGrid.cs`: the columns and their layers of loose soil.
- `Digging.cs`: digging, tipping, and pressing on the ground.
- `SettleCore.cs`: the settling passes. `SettleQueue.cs` decides where, and how many
  fit in a frame.
- `ChunkCore.cs`: the chunks' meshes. `ChunkQueue.cs` knows which have to be redrawn.
  `terrain_chunks.gd` (`TerrainChunks`) puts them on screen, and has the collision.
- `GroundCopy.cs` and `GroundFile.cs`: resetting and saving.

Scripts can ask for one place (`get_height_at`, `cover_at`) or for many columns at once
(`heights`, `read`). Each call copies what it returns, so ask for many at once instead
of one by one.

The cells are 6.25 cm wide, for crisp piles, ruts and trench walls. On a slow computer
untick `fine_cells` on the `Terrain` node for cells of 12.5 cm: a quarter of the columns
to dig, draw and keep in memory. Sites saved with those open with the small cells as
well (`SoilGrid.TakeOver` fills in the columns between), but not the other way round.

### Around the site

`scripts/world/scenery.gd` builds what's beyond the diggable area: the
landscape out to 900 m, which meets the site at the fence and rises into wooded
hills, plus a site fence with a gate and a stone road on the east side for the
tipper trucks. On site there's a welfare cabin by the gate, plus 14 m³ gravel
and sand stockpiles. The stockpiles are real loose material you can load, and
they are put back by a reset. None of the scenery is deformable.

Settling gets a time budget each physics step (`settle_budget_ms`, 4 ms) and chunk
rebuilds one each drawn frame (`mesh_budget_ms`, 3 ms). A big slump is then worked out
in fewer, coarser passes instead of dropping the frame rate. Meshes and track marks are
only updated once per drawn frame, however many physics steps it has, or a slow frame
would make the next one slower still. Each edit queues only the
chunks it touched, and the chunk that has waited longest is rebuilt first
(nearest the camera breaks ties), so no edit waits more than a frame or two. Distant chunks don't cast shadows, and each machine's static parts are merged into one mesh per material when it is built, so a machine costs a few draw calls instead of dozens. Press `F3` for a
timing overlay.

Settling work is kept as separate regions (a pit here, a spoil heap over
there) rather than one rectangle spanning everything between them, and the
regions take turns. When settling costs more than its budget, the next frames skip it
and the one after covers their time too. When rain or drying changes the
moisture, the worked area is re-checked a few rows per frame
(`moisture_budget_ms`). Only the slopes that the new angles no longer allow
start settling. `max_physics_steps_per_frame` is 3, so a slow frame can't
snowball into running physics 8 times the next frame.

The F3 overlay shows:
- frame, process and physics time, and how many physics steps ran that frame;
- machine and soil clump time;
- settling time, passes, regions and cells;
- rain re-check time;
- mesh rebuilds;
- track marks: time and tiles;
- water: time, tiles moving, and how fast it runs compared with real time.

Tuning knobs are exported on the `Terrain` node in `scenes/main.tscn`.

## How the water works

Rain doesn't only wet the ground. What falls on worked ground runs downhill and
collects in pits, trenches and ruts, and a 1 m deep pit is full after two or three
minutes. A pit that is full runs over onto the grass, which soaks it up. To get
rid of the water:

- **Dig it a way out.** Cut a trench from the pit to somewhere lower and it runs
  off, as fast as the trench lets it.
- **Pump it.** `P` stands a pump in the deepest water within 8 m of your
  machine (or of the brush, in the free camera), with a hose to the side of the
  site. It stops when only a puddle is left and starts again when more comes in.
  `P` near a pump picks it up. You can have four.
- **Wait.** Sand and gravel drain by themselves over some minutes. Clay hardly does.

Soil tipped into water pushes it up. Machines wade slowly and won't be driven into
water over their engines (`max_wade`: 50 cm for the mini digger, 1.2 m for the
20 t excavator), but can always get back out. Resetting the site or starting a level
dries it.

`SiteWater` (`scripts/world/site_water.gd`) is a grid of columns like the ground,
but 25 cm apart. Each stores the depth of its water, and each side between two
columns how fast water flows through it. That flow speeds up down the slope of
the water's surface and is slowed by the ground (the shallow water equations in
their "local inertial" form), so levels even out, waves slosh and trenches run
without any special cases. Water only ever moves from one column to the next,
and rain, soaking away and pumping are added up separately (`added`, `soaked`,
`pumped`), so the tests can check that none goes missing. Rainfall, soaking rates and the pump
are sped up a great deal to suit a game, and are guesses to tune (`rain_rate`,
`pump_rate`, `SOAK`).

Only 4 m tiles where water is moving are worked on, within `budget_ms` a frame.
A flooded 12 m pit takes about 2 ms, a still pond and a dry site nothing. With
more than fits in the budget the water runs slower instead of dropping the frame rate. The
F3 overlay shows its time, tiles and speed. `WaterSurface` hands the depths to the
graphics card, which shapes and shades the surface (`shaders/water.gdshader`).

The water and the pumps are kept with a saved site (see "How sites are saved").

## How the machines work

All machines extend `Machine` (`scripts/vehicles/machine.gd`) and are built
by code when the game starts, so there are no model files, and dimensions,
speeds and joint limits are numbers in the scripts. The excavator script has
`MINI` and `LARGE` presets.

- **Models.** `Rig` (`scripts/vehicles/rig.gd`) makes the parts: bevelled
  blocks, plates cut to a side profile, tapering booms, wheels, cabs and seats.
  A `HydraulicRam` runs between two pins; its barrel and rod are cut to length
  from the joint's whole range, so they never stretch or come apart.
  `BucketLinkage` is the rocker and link that turn a bucket. These are only
  for show: they follow the joint angles.

- Machines are kinematic. They sit on the ground by sampling it under their
  tracks or wheels and refuse slopes steeper than `max_climb_deg`. The
  backhoe loader drives with front-wheel (bicycle model) steering and builds
  up speed gradually.
- Every bucket uses `BucketSoil` (`scripts/vehicles/bucket_soil.gd`). The
  cutting edge carves away everything above it (`DigTerrain.carve`). While
  there is room, the soil goes into the bucket (heaped up to 15% over its
  rim). Once it is full it stops scooping: pulled on along the ground, it
  ploughs, and soil heaps up ahead of it. While the bucket is buried, the
  ground holds its load in. Out of the ground, it pours off whatever its tilt
  can't hold. Dragged heel-first along the ground, the bucket pushes soil
  ahead of it in a ridge as wide as itself, clear of its next cut, and never
  more than it sweeps through. That heap stands no steeper than loose soil can:
  once it is high against the bucket, more runs down its front and out past its
  ends (`BucketSoil._heap_against`). The back of a bucket levels loose soil: it
  strikes off what it moves into, heaps that up ahead of itself and packs down
  what it rides over (`BucketSoil._push_soil`, `DigTerrain.strike_off`). Loose
  soil under it takes the weight bit by bit as it packs
  (`BucketSoil.rest_give`), so the machine isn't dropped and caught. Soil that lands on a steep
  side rolls to the bottom of it (`DigTerrain.roll`).
- **Things on site are solid** (`SolidBox`, `scripts/world/solid_box.gd`).
  Machines, the dump truck, the cabin and the fence are each a handful of
  boxes. A machine checks its own before it drives or moves its arm, and only
  a move that would push further into something is stopped, joint by joint, so
  it can always back away. Its own body counts too: a digger can't curl its
  bucket through its blade or tracks. The truck's body is open on top, so a bucket can
  reach in. The truck checks its way too: it waits for a machine that is in
  it. A machine's own arm and body don't stop each other, and the job
  pegs and trees aren't solid.
- **The ground resists a buried bucket** (`BucketSoil.freedom`). Every arm
  joint, the swing and the tracks are slowed by how hard it is to push the
  bucket through the ground in the direction that motion would move it. Teeth
  first or mouth first, it cuts. Dragged sideways or heel first, it has to
  shove solid ground and stalls. Resistance grows with buried depth (relative
  to bucket size), with soil strength (`Soil.DIG_STRENGTH`: clay hardest, sand
  softest, loose spoil weak until it is compacted, wet clay softer) and with
  how full the bucket already is. Lifting straight up always works, slowly.
  The numbers are guesses to tune.
- How much a bucket holds depends on how far its mouth is tipped. Anything
  over that pours out over the lip as soil clumps (`SoilParticles`). The clumps
  fall, land, and become loose material of the same mix.
- The mini digger's dozer blade carves anything above its edge and pushes it
  ahead. It resists like a bucket does (`Excavator._blade_freedom`): the
  deeper its edge is below the ground ahead and the stronger that ground, the
  more it slows driving, turning and lowering the blade. With the blade fully
  down in native ground the machine barely creeps. Raising it is always free.
- **Machines have weight.** Arm joints and the swing ramp up to speed and coast
  to a stop (`ArmJoint`, `Machine._move_joint`). A full bucket at full reach
  makes the swing slower to start and stop, so let go early. When the ground
  under the bucket bears more than it takes to lift the machine
  (`BucketSoil.bearing`), pushing down lifts it off its tracks instead of
  forcing the bucket in: the flat of a bucket holds it up on firm ground,
  while teeth sink into loose spoil. The curved back of a bucket never goes
  through the surface: it rests on firm ground, and packs a loose heap down
  a little before that holds it too (`BucketSoil.find_rest`). Starting and
  stopping something heavy also rocks the body on its tracks. That is only for
  show, and fades out while a tool is at the ground so it can't shake the cut.
  The numbers are guesses to tune (`arm_ramp`, `slew_ramp`, `track_ramp`,
  `heave_speed`, `rock_hz`).
- **Digging moves the soil, not the machine** (`Machine._give`). Pulling on a
  buried bucket is a contest between the soil, the ram and the tracks, and
  the weakest gives. The rams push as hard as real ones (`stick_push` and
  `bucket_push`, from data sheets: a stick pulls with about half the machine's
  weight), and tracks grip as well as real ones (`DigTerrain.grip_at`: 0.9 of
  the weight on firm ground, 0.6 on loose), so with its tracks on firm ground
  a digger stays put. A bucket stuck too deep grinds along slowly: raise the
  boom. To pull the machine along on purpose, up a bank or out of soft
  ground, hold the boom down until the front rears up, then pull the stick
  in.
- **Machines can tip over.** Each machine shares its operating mass between
  its parts (undercarriage, house and counterweight, boom, stick, bucket, plus
  whatever soil is in the bucket). The centre of mass is projected along
  gravity, plus any braking or cornering acceleration, onto the support
  polygon: the tracks, the tyres, or the backhoe's stabiliser feet once they
  are down. A corner hanging over a trench doesn't count, so the support
  shrinks to the trench edge. If the centre of mass leaves the polygon, the
  machine pivots about that edge as a rigid body. Swing the load back in time
  and it rocks back down with a thump. Past about 55° it goes over. The second
  bar in the HUD shows stability, and `Backspace` rights a tipped machine. On
  flat ground the 20 t excavator holds a full bucket at full reach. A loaded
  mini digger goes over on a 40° side slope, or with a track over a pit and the
  arm swung out over it.

## How levels work

`Career` (`scripts/career/career.gd`) lists the levels, what unlocks what and
the times to beat, and keeps the player's stars. A `Level` pairs a machine with
a `Job`. `main.gd` resets the site and puts the machine in place when one
starts.

A training level is a `Lesson` (`scripts/training/lesson.gd`), which is a `Job`
made of steps. To add one, subclass `Lesson`, list its steps in `_make_steps`
and add a line to `Career.LESSONS`. Each step has its text (`{boom_up}` turns
into the player's own key or gamepad control), the actions to light up, and a
check that returns how far along it is. `Lesson` has ready-made checks for
moving a joint, reaching a spot, touching a marker, filling the bucket and
whole dig cycles.

`tests/test_lessons.gd` plays every lesson with a scripted driver that only
uses the player's controls, so a lesson that can't be finished fails the test.
Add `-- dig` to the command to run just one (the ids are in `Career.LESSONS`), and `-- dig
trace` to watch what the driver is doing. The times to beat are guesses.

## How sites are saved

`Sites` (`scripts/site/sites.gd`) keeps one file per site in `user://sites`
(about 8 MB each). It packs and writes them on a background thread, into a
temporary file that replaces the old one once it is complete. `main.gd` decides
what goes in: the terrain, the machines and the things in `ON_SITE`, each by the
name of its node.

To save something new, give its node `save_state()`, which returns a dictionary
of plain values and copies, and `load_state(state)`, which puts them back or
makes the thing as new when it gets an empty dictionary. Then add it to
`ON_SITE`. Older files don't mention it, so on those sites it starts as new.
A file that is damaged, from a newer version or from a terrain of another size
isn't opened or changed, and the menu says why.

## Sound

The sound is synthesised on the fly, so there are no audio files. What you hear
is the machine you are driving and what it does to the ground:

- `EngineVoice` holds what makes each machine sound like itself: a three
  cylinder mini digger, a four cylinder backhoe loader and roller, and a big six
  cylinder excavator, each with its own revs, exhaust, clatter and pump.
- `EngineRevs` is the engine and its governor. As on a real digger the revs are
  set and held, not driven by the levers: hard digging makes the engine sag and
  labour, and four seconds after you let go of the levers it drops to idle. The
  backhoe loader has a foot throttle instead while you drive it.
- `MachineSynth.cs` turns that into samples: rough, uneven exhaust puffs ringing the
  silencer, combustion knock and valve gear rattle, fan, pump whine, valve hiss,
  a squeal when a relief valve blows (a ram held at its end stop, or stalled in
  hard ground) and the roller's vibrating drum.
- `GroundNoise` is what a machine reports about the ground: what its bucket or
  blade is scraping through and how fast, how its tracks or wheels are rolling,
  and knocks when the bucket or the whole machine comes down.
- `GroundSynth.cs` turns that into samples, along with soil landing and banks
  sliding. Loose soil is a shower of grains: sand hisses, gravel rattles, topsoil
  crumbles and clay thuds, all duller when wet. Digging is a deep growl that
  heaves as lumps tear loose, and only gravel crackles. The bucket's steel rings,
  an empty truck booms, steel tracks clank and squeak, rubber tracks and tyres
  thrum, and the roller's drum rumbles. Soil further away is quieter.
- `MachineAudio` plays it all. It keeps only about 40 ms of sound waiting at 60
  frames a second, so the sound follows the levers. If the frame rate drops it
  keeps more, so it doesn't break up.
- `SoundSettings` is the volume and mute, saved in `user://sound.cfg`.

## Tests

There are headless checks for the ground (no soil made or lost, slopes, bulking, slide
times), the machines, the jobs, the training levels, saved sites, water and sound.
GitHub runs all of them on every pull request and every change to `main`
(`.github/workflows/tests.yml`). To run them yourself (on Windows, in Git Bash):

```sh
tests/run_all.sh                          # everything, about 3 minutes
tests/run_all.sh test_water test_sites    # just these
godot --headless --path . -s res://tests/test_water.gd    # one, with all its output
```

Set `GODOT` if Godot isn't called `godot` on your computer. The first lines of each
test say what it checks, and how to run it alone.

They need the C# part built first: open the project in Godot once, or run
`godot --headless --path . --import` and `dotnet build DiggerGame.csproj`.

Digging and settling have plain .NET tests as well, which `run_all.sh` includes. The first
command writes a plot of ground to a file. The second settles it and checks that it comes
to rest with every slope gentle enough, then digs and tips all over it, and checks that no
soil is made or lost:

```sh
godot --headless --path . -s res://tests/make_settle_fixture.gd -- /tmp/settle_fixture.bin
dotnet run --project tests/csharp -c Release -- /tmp/settle_fixture.bin
```

Each prints `ALL TESTS PASSED` and exits with code 0 on success. (On the headless
renderer you may also see harmless `mesh_get_surface_count` errors.)

`tests/benchmark.gd` isn't a test. It pours soil onto a big heap for a few seconds and
prints how long each part of a frame takes and how much memory the game uses, to compare two
versions on the same computer. Add `-- wide` for cells of 12.5 cm. Nothing is drawn, so use F3
in the game to see what a real frame takes:

```sh
godot --headless --path . --fixed-fps 60 -s res://tests/benchmark.gd
```

## Layout

```
project.godot            Godot project settings
scenes/main.tscn         Main scene: terrain, machines, camera, light, HUD
scripts/main.gd          Active machine, camera modes, resets, starting levels, opening and saving sites
scripts/input/           Input actions (keyboard + gamepad), autoloaded as Controls
scripts/terrain/         Deformable terrain, soil clumps in flight, dust, and the ground itself in C#
scripts/vehicles/        Machine base, excavator, backhoe loader, roller, dump truck, bucket soil handling
shaders/                 Ground, track marks, clods, dust and water
scripts/camera/          Follow / cab / free camera
scripts/tools/           Debug terrain brush
scripts/jobs/            Site jobs and the job panel
scripts/career/          Levels, unlocking, stars and saved progress
scripts/site/            Saved free dig sites
scripts/training/        Training lessons and their steps
scripts/world/           Weather (rain, wetness), water and pumps, track and tyre marks, scenery
scripts/audio/           Procedural machine and ground sound (C# makes the samples), volume and mute
scripts/ui/              HUD, help, level menu, lesson panel and control diagram
tests/                   Headless tests (tests/csharp: .NET tests for digging and settling)
```

## Ideas for next steps

- Terrain streaming for sites much larger than 128 m.
