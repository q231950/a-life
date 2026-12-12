# Plan: a smoother lot with lots of animals and the newer buildings

## The problem

The lot slows down once a good few animals are out, and perhaps with the
newer buildings too: the cafe as a grand old hall with round-topped
windows and a glass dome (#96, and its interior in #99), the hen house in
the barn's pen with bigger hens (#97), and the animals roaming the whole
lot rather than staying round their beds (#92).

This plan is written against `origin/main` at #99, from reading the code
only: nothing here has been built, run or measured, so the order below is
a best guess at what costs most. The last section says how to check it.

## What costs what, most likely first

### 1. Finding a way across the lot (fixed in this branch)

`TileGrid.path(from:to:)` (`ALife/TileGrid.swift:112`) kept the tiles still
to look at in a `Set` and found the most promising one by going through
all of them (`open.min(by:)`) every step, with two dictionary lookups per
comparison. That is quadratic in how far the search spreads.

Since #92 every animal picks a tile anywhere on the 64 by 64 lot
(`BarnSystem.route(for:in:)`, `ALife/BarnSystem.swift:550`), and a horse
gallops 6 to 18 tiles off (`gallop`, `:313`), so a search can spread over
much of the lot's 4,096 tiles, and over all of the part it can reach
when the goal is somewhere it can't get to (inside a ring of buildings,
say). Each animal tries up to eight tiles before giving up, and all of
this happens inside `BarnSystem.update`, on the main thread, in the frame:
a few animals setting off in the same frame is a hitch you can see.

**Fix (done):** the open tiles are in a binary heap (`OpenTiles`), so each
step is logarithmic rather than linear, and between two tiles with the
same estimate the one nearer the goal goes first, so on open grass the
search heads straight there instead of fanning out. A tile reached again
more cheaply is pushed again, and its out-of-date entry skipped when it
comes up. The routes are still the shortest; where there are several
equally short, which one is taken may differ, as it already could with
the `Set`. The diagonal check in `neighbours(of:)` no longer builds an
array of four walls for each diagonal step.

**Later, if routes still show up in a profile:** cache the reachable area
(a flood fill of open-air tiles, updated when the lot changes in
`World.show(_:popsUp:)`) so an animal only ever picks a tile it can get
to, and never floods the lot for nothing; or spread new routes over
frames (at most a few searches per frame).

### 2. How many entities the animals are made of (planned)

Every animal is a few dozen separate `ModelEntity`s, each a draw call of
its own, twice when the sun's shadow is drawn (see 5): a horse is about
16, a foal about 12, a bird 12, and a tyrannosaurus over 50, of which 22
are teeth and 4 claws (`ALife/Dinosaurs.swift:345`, `:364`, `:394`). A bed
has one animal on every tile (`Animals.make`, `ALife/Animals.swift:25`),
so a 4 by 4 bed of tyrannosauruses is some 800 draw calls, before the four
grass tufts per tile (another 64, `:26`).

**Fix (planned):** merge the parts that never move against each other
into one mesh per material, per moving part: all the teeth on a jaw, the
eyes, pupils and brows on a neck, a horse's leg and hoof (two materials,
so one mesh with two parts), the body and its hump. A small helper that
takes a list of (mesh, transform, material index) and builds one
`MeshResource` from their `contents` would do for all of them, and keeps
each part's look. The grass tufts of a bed can become one mesh in the
same way. This could take the animals' draw calls down by a half to two
thirds. It touches every animal's builder, so it wants doing with Xcode
to hand and a look at each animal afterwards.

**Also worth weighing:** fewer animals on a big bed (say, one for every
two tiles past the first four), which is a change in what you see, so
it's for the person to decide.

### 3. Each part's mesh made afresh (fixed in this branch)

Each animal, and the barn's farmyard, made its rounded boxes, spheres,
cones and cylinders from scratch for every part: every fence post
(`Barn.addFence`, `ALife/Barn.swift:342`), every tooth, every leg. A
rounded box is a fair bit of work to make, and each copy is a buffer of
its own on the GPU.

**Fix (done):** `ALife/SharedMeshes.swift` adds `MeshResource.sharedBox`,
`sharedSphere`, `sharedCone` and `sharedCylinder`, which make each size
once and hand the same mesh to every part that size. `Animals.swift`,
`Foals.swift`, `Dinosaurs.swift` and `Barn.swift` use them. Nothing
changes a mesh once it's made, so nothing looks different. A bed or a
barn goes up quicker (including when it's built again after being moved
aside for a blueprint), and memory goes down. It does not, by itself,
cut the draw calls; 2 does that.

### 4. Finding the parts to move by name, every frame (fixed in this branch)

`BarnSystem.animate` (`ALife/BarnSystem.swift:600`) looked for the animal's
"Gait" among its children, then for its first hind leg, then switched on
the name of each of the body's parts, for every horse and animal, every
frame; a chicken or a goat looked for its "Head" every frame too
(`potter`, `:714`). Each `name` is a string fetched from RealityKit.

**Fix (done):** the parts are found once, the first time the animal moves,
and kept in its `Stride` as a `Rig` (its body, where its hind leg meets
it, and each moving part with what it does); a pen animal keeps its head.
What moves, and how, is just as before.

**Noticed on the way, not changed:** a tyrannosaurus's "Jaw" hangs from
its "Neck", not from its "Gait", and `animate` only ever went through the
body's own parts, so the jaw doesn't drop when it roars, though the
comments and docs say it does. Adding the neck's "Jaw" to the `Rig` would
fix it.

**Later:** skip setting a part's orientation when it hasn't changed (a
resting or grazing animal sets the same angles over and over), and animate
animals far from the camera, or off screen, less often.

### 5. The sun's shadow over the whole lot (planned)

The sun casts shadows out to 80 metres (`ALife/World.swift:1054`), so every
part of every animal, fence and building is drawn a second time into the
shadow map. Teeth, eyes, claws, combs and the like cast shadows nobody can
see.

**Fix (planned):** give the smallest parts a
`DynamicLightShadowComponent(castsShadow: false)` as they're built (best
done in the same helper as 2), and see whether a shorter
`maximumDistance` still covers what the camera shows from its furthest
zoom. Both change the look slightly, so they want a side-by-side look.

### 6. Fences and farmyards (planned)

A lunging ring has at least 12 stretches of fence, usually about 30
(`ALife/Barn.swift:330`), each a post and two rails, so around 90 entities;
the pen's fence and the hen house add a few dozen more. None of it ever
moves.

**Fix (planned):** build the farmyard's fences, and the barn and the hen
house, as one mesh per material, as in 2.

### 7. The cafe's glass, lights and dome (planned)

The cafe is not drawn again once built, so it costs in rendering, not in
work each frame:

- About 30 see-through or glowing panes (`glass`,
  `ALife/Buildings.swift:318`: a pane per window, the fanlight, the round
  window over the door, the laylight and the drum's 8 round windows,
  `:593`). See-through glass is sorted and blended, and draws everything
  behind it over again.
- Two point lights per cafe (the lamps by the door, `:484`, and the
  chandelier, `:575`), on top of the restaurant's (`:873`), the shop's
  (`:1146`), a light in each room of the office while its character is at its desk
  (`ALife/Office.swift:302`)
  and the bulb over your head. Every light is worked out for every pixel
  it reaches, so a few cafes and restaurants add up, at night above all.
- The dome's four ribs are each a whole sphere squashed flat (`:613`).
- `DaySystem` gives every pane new materials whenever the light changes
  by more than 1% (`ALife/DaySystem.swift:247`), which is twice a second
  at dawn and dusk, for every pane on the lot.

**Fixes (planned):** merge each side's panes into one mesh (the window
panes share their material and `NightLightsComponent`, so one entity per
side can carry them all); make the round windows in the drum one mesh;
make the materials for a level once per frame and share them between all
panes of the same colours; and, if lights show up in a profile, drop the
door lamps' light (their glowing globes stay) or turn it on only at night.

### 8. Holograms of barns and beds (planned)

A blueprint of a barn is the whole farmyard, horses, fences and hen house
in see-through orange (`Hologram.make`, `ALife/Hologram.swift:81`), every
part blended and sorted, and its opacity set again every frame. A plainer
hologram for a barn (the barn and the outline of the ring and the pen,
without the animals and fences) would cost a fraction.

### What is not a problem

- SwiftUI: the animals' positions never reach SwiftUI; the lot is only
  shown again when the server's lot changes (`WorldView.swift`), and then
  only what changed is built again.
- The server: the lot comes in as news when it changes; nothing about the
  animals goes to or from it.

## How to check

Nothing in this branch has been built or run. To see whether it helps,
and what to do next:

1. **Build and look.** Build the app for macOS and an iPhone and check that
   the horses, the Conservationist's animals and the chickens and goats
   move as they did, that animals still find their way round buildings
   and in and out of a cafe's door (You), and that the barn, the pen,
   the hen house and every kind of animal look the same.
2. **Frame times.** In Xcode, run with the debug gauges open (FPS, CPU) on
   a lot with several beds of animals, ideally a 4 by 4 bed of
   tyrannosauruses and two barns, and compare with `main`.
3. **Instruments, RealityKit Trace.** Profile (⌘I) with the *RealityKit
   Trace* template. Look at:
   - *RealityKit Frames*: frames over budget, and whether they line up
     with animals setting off (the hitches 1 was about).
   - *RealityKit Metrics*: the number of entities, draw calls and
     triangles, and the shadow pass; this is where 2, 5 and 6 would show.
   - *RealityKit Systems*: how long `BarnSystem`, `WalkSystem` and
     `DaySystem` take each frame.
4. **Time Profiler.** In the same run, look for `TileGrid.path` and
   `BarnSystem.update` under the main thread. Before this branch,
   `Set.min` inside `path` was the thing to look for.
5. **Memory.** The Allocations or VM Tracker instrument, or the memory
   gauge, after the lot is built, with and without this branch, for 3.

If draw calls and the shadow pass are what's left at the top, 2 and 5 are
next; if it's `BarnSystem` itself, the skips in 4.
