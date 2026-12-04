# Plan: choose where the Builder builds, with a hologram

## The problem

You can ask the Builder for a restaurant, but not say exactly where it
goes: the construction worker reads `lot.md` and picks free tiles near the
office itself. The person asked, in their words:

> please make a plan to add UI to the builder so that one can chose exactly
> where to put buildings. things which are in the way should be pushed away
> like the icons on iOS when I drag an icon around. I'd like to see a
> hologram of the thing to be build and an outline where it will be placed
> once built by the "builder" agent.

So:

- in the Builder's conversation, pick what to build and drag a see-through
  hologram of it across the lot, with an outline on the grass of the tiles
  it will stand on;
- whatever is in the way (another building, a flower bed, a bed of
  animals) slides aside while you drag, and slides back once the hologram
  has moved on, as icons do on the iPhone's home screen;
- once you let go and say so, the spot is kept for the building, the
  things in the way really move, and the Builder is told to build exactly
  there;
- the hologram and its outline stay on the lot, for every app following
  the server, until the Builder has built it, and then give way to the
  building.

This plan is written against `origin/main` (which has `LotKinds.swift`,
`LotSuggestion`, `RemoveFromLot` and `LotPlan.landmarks`); the
`sheep-stroll-office` branch is behind it.

## What happens now

- **The lot is a grid.** `LotPlan` (`ALifeAPI/Lot.swift`) is 64 by 64
  tiles. Everything on it is a `LotItem` on a `LotArea`: a rectangle of
  whole tiles, `x`, `y` (top left), `width` and `depth`, each side 1 to
  `LotPlan.largestSide` (16). There are no free positions and no rotation;
  a building's door always faces larger y. `LotPlan.reserved` (the office,
  the lawn and the path round them, x 28 to 35, y 25 to 36) can't be built
  on, and `LotPlan.landmarks` names the office and the lawn.
- **A building is a file.** The construction worker (`builtin-agents.yaml`)
  writes `buildings/<name>.md`, starting with YAML front matter (`kind`,
  `x`, `y`, `width`, `depth`, and optionally `name`). It works only in
  `buildings/`; the Conservationist's keeper only in `garden/`. Each can
  take a file away with `ALifeServer remove-from-lot` and nothing else.
- **Collisions are settled by the server, after the fact.** `LotHub` looks
  at the lot every second; `LotSurvey.survey` reads every file oldest
  first (by modification date), checks each against the lot's edges and
  `reserved`, and keeps the first of any two that would share a tile; the
  other goes under "Not on the lot" in `lot.md` with the reason. Nothing
  stops two things being planned for the same spot; the helpers avoid it
  by reading the map in `lot.md`.
- **The lot goes out whole.** `Lot { revision, items, problems }`, from
  `GET /v1/lot` and as `lot` events on `GET /v1/lot/events`;
  `ServerConnection.lot` holds it, and `WorldView` calls `World.show(_:popsUp:)`.
- **Drawing.** `World.show` removes any entity whose item changed and
  builds it afresh (`Buildings.make`, `Plants.make`, `Animals.make`),
  centred on its tiles, so a moved building vanishes and pops up again.
  Then it blocks every built or planted tile on `lot.grid` (but not grass
  or animal beds) for A*. A bed's animals are its children and wander
  round `AnimalComponent.home`; a barn's horses are its children too.
- **Asking.** In the Builder's conversation, `LotSuggestionRow`
  (`KindPictures.swift`) shows a picture of each `LotItem.Building`; a tap
  fills the message field with "Build a barn" to finish and send.
- **Gestures.** `WorldView` has a `SpatialTapGesture().targetedToAnyEntity()`
  (a character to talk to it, a tile to walk there), an untargeted
  `DragGesture` that orbits the camera, `MagnifyGesture` to zoom, and on
  macOS a scroll-wheel monitor. Every floor tile is an entity with a
  `CollisionComponent` and an `InputTargetComponent`.

## The design

### A blueprint

What the person puts down is a **blueprint**: a building that is planned
but not yet built. It has an id, the kind, a name, the `LotArea` it will
stand on, and the file the Builder is to write, such as
`buildings/luigis.md`. The server keeps the blueprints, sends them with
the lot, and keeps their tiles for them: nothing else can go there. Once
that file stands on exactly that area, the blueprint is done and goes.

("Blueprint" rather than "plan", since `LotPlan` is already the lot's
fixed layout.)

### Making room (pure, in ALifeAPI)

The pushing aside is one pure function, shared by the app (for the live
preview) and the server (to check and carry it out), so both always agree:

```swift
public enum MakeRoom {
    /// Where everything goes if `area` is kept for a new building: the
    /// things on it, each moved to the nearest spot where it fits, or nil
    /// if `area` can't be had or something can't be moved anywhere.
    public static func arrangement(
        for area: LotArea, on lot: Lot
    ) -> LotArrangement?
}

public struct LotArrangement: Equatable, Sendable {
    public let area: LotArea
    /// The new area of each thing pushed aside, by its id.
    public let moves: [String: LotArea]
}
```

How it decides:

1. `area` must be on the lot, off `LotPlan.reserved`, and off every other
   blueprint; otherwise `nil` (the outline turns red).
2. The things in the way are the items that overlap `area`. Only they
   move: their neighbours stay put. That's what makes it feel like the
   home screen without the lot reshuffling under you.
3. They are placed one by one, the biggest first (then by id, so it is
   always the same). Each goes to the free spot for its own size closest to
   where it was, among the spots that don't overlap `area`, `reserved`, the
   blueprints, what stays, or what has already been moved. "Closest" is the
   shortest shift; between equally short shifts, the one pointing away from
   the middle of `area` wins (it is pushed, not pulled), then the smaller y,
   then the smaller x. It searches in rings outwards from where it was, so
   it is cheap on a 64 by 64 lot.
4. If anything finds no spot, `nil`.

It is always worked out from the lot as it is, never from the last
preview. So as the hologram moves on, whatever it no longer covers is no
longer in `moves`, and slides back home by itself. No state, no wobble.

Pushing others along in a chain (a bed shoves the next one) is left out on
purpose: it is harder to follow and can rearrange half the lot. It could
come later if the nearest-spot rule feels too jumpy.

### What moves and what doesn't

- **Buildings and beds** (plants and animals alike) are pushed aside. A
  barn moves with its farmyard, since it is one item.
- **Animals** are children of their bed, so in the preview they glide with
  it. Horses galloping away from their barn are its children too and
  follow, which is fine for a moment's preview.
- **The office, the lawn and the bushes** never move: they are `reserved`.
- **Other blueprints** never move either; they block the hologram.
- **Characters** (You and the agents) aren't pushed. A blueprint's tiles
  stay walkable, since it's only light; when the building really goes up,
  the floor plan changes as it does today. A character sitting in a
  restaurant that is pushed aside is moved by `showHangouts()`, which
  already runs whenever the lot changes.

### Handing it to the Builder

`POST /v1/lot/blueprints` with `DrawBlueprintRequest { kind, name, area, moves }`.
The `LotHub` actor, in one go:

1. works out `MakeRoom.arrangement(for:on:)` on the lot as it is now; if it
   is `nil`, or its `moves` differ from the ones the app sent (the lot
   changed while you were dragging), it answers 409 with the reason and
   changes nothing, and the app works the preview out again;
2. moves each thing pushed aside by rewriting only the `x:` and `y:` lines
   in its file's front matter (a new `LotFiles.move(_:to:in:)`), and sets
   the file's modification date back to what it was, so it keeps its
   place as "there first" in `LotSurvey.survey`. The server does this
   itself, not a helper: the construction worker may not touch `garden/`,
   and the keeper may not touch `buildings/`;
3. picks a free file name from the name or the kind (`buildings/luigis.md`,
   or `buildings/restaurant-2.md`), saves the `Blueprint` to
   `<state dir>/blueprints.json`, surveys the lot again and sends it out;
4. tells the Builder, through its backend's `handleMessage`, as if you had
   said it, so it shows in the conversation as yours: "Build a restaurant
   called Luigi's on its blueprint: buildings/luigis.md, at x 38 to 42, y
   22 to 25 (5 by 4). Build it exactly there." The server words it, so
   every front end says it the same way.

It answers with the `Blueprint`. The Builder is told while it is busy too:
it answers at its next step, as with any message.

### The Builder's side

- `lot.md` gets a "## Blueprints" section listing each one (its file, kind,
  name and tiles), and `+` on the map for its tiles, with the key saying
  so.
- `LotSurvey.survey` treats a blueprint's tiles as taken: any other file
  on them is under "Not on the lot", with "it is on the blueprint for
  Luigi's at x 38 to 42, y 22 to 25, which is kept for buildings/luigis.md."
  The blueprint's own file elsewhere, or a different size, is refused too:
  "it should stand on its blueprint at …".
- When the blueprint's file stands on exactly its area, `LotHub` drops the
  blueprint (and saves) in the same survey, so the lot that goes out has
  the building and no hologram.
- The Builder's role and the construction worker's prompt in
  `builtin-agents.yaml` say: when asked to build on a blueprint, write the
  file it names with its kind, x, y, width and depth exactly, don't look
  for another spot, and don't move or change anything else for it.

### Cancelling

- **While dragging:** Cancel in the placement bar (Escape on a Mac). Nothing
  was sent, so everything slides home.
- **Once it's down:** tap the hologram on the lot; a small menu offers
  "Tear up the blueprint". `DELETE /v1/lot/blueprints/:id` drops it, and
  the server tells the Builder "The blueprint for Luigi's was torn up:
  don't build it." What was pushed aside stays where it went.
  If the Builder has already written the file, the building
  stands as any other.
- A blueprint isn't dropped by itself; it waits until it is built or torn
  up, and survives a restart of the server in `blueprints.json`. On start,
  `LotHub` drops any whose file already stands where it should.

### Several apps at once

Dragging is only in your app; nobody else sees it. A blueprint, once put
down, goes out with the lot to every app, which all show its hologram. Two
people putting down blueprints at once are served one after the other by
the `LotHub` actor; the second gets a 409 if the first changed what it
pushed or took its spot, and its preview is worked out again.

## The app

### Picking and dragging

- Placing has a button of its own: **Choose where to build**, a menu of
  every kind of building under the Builder's `LotSuggestionRow`. Tapping a
  building in the row keeps its old behaviour, starting "Build a barn" in
  the message field for the Builder to place. The hologram appears on the nearest spot to the middle of the screen that
  `MakeRoom` accepts, and the camera glides over to it (`camera.focus`).
- Its size starts from `LotItem.Building.usualSize`, a new member in
  `LotKinds.swift` with the sizes the prompt already gives (a shed 2 by 2,
  a house or a cafe 4 by 4, a restaurant or a shop 5 by 4, a school 7 by 5,
  a barn 13 by 5, and so on), so the prompt and the app can't drift apart.
- A **placement bar** takes the place of the message field while you
  place: the kind's picture, a name field, width and depth steppers, a
  button to turn it (swapping width and depth), Cancel, and "Build here",
  which is disabled while the outline is red. Under it, a line says what
  will move: "The rose bed and the shed will move aside."
- **Drag the hologram** to move it. A drag that starts anywhere else still
  orbits the camera; pinch and scroll still zoom. Tapping a tile while
  placing moves the hologram there instead of walking.
- The point under your finger becomes a tile by a ray from the camera
  through it, met with the ground (y = 0), keeping the offset from where
  you picked the hologram up so it doesn't jump. The hologram snaps from
  tile to tile, gliding the last bit, and the preview is only worked out
  again when its tile changes.
- **On a Mac,** the arrow keys move it a tile, R turns it, Return builds
  and Escape cancels (`.onKeyPress`, while the lot has focus).
- **On an iPhone or iPad,** a light tap of haptics each time it snaps to a
  new tile, and another when something starts to move aside
  (`.sensoryFeedback`).

### What it looks like

- **The hologram** is the building itself, from `Buildings.make` with its
  name, with every `ModelComponent`'s materials swapped for one
  see-through, glowing one: an `UnlitMaterial` in a pale cyan with
  `blending = .transparent(opacity: 0.35)`, so it doesn't take the sun or
  the night. It casts no shadow and lights nothing (any `PointLightComponent`
  in it, such as a restaurant's lanterns, is taken out), and its moving
  parts (a turbine's rotor, horses) are still. A `HologramSystem` makes it
  shimmer: its opacity breathes gently between 0.25 and 0.4, and it floats
  a few centimetres up and down. A `ModelSortGroupComponent` draws the
  outline first and the hologram after it, so the see-through parts sort
  properly against each other and the grass.
- **The outline** is on the grass, just above it (y 0.02), so it doesn't
  flicker: a thin glowing line round the footprint (four long thin boxes,
  as `Buildings.line` makes them), with the footprint filled faintly. Green
  while it can go there, red while it can't, and a dashed line along the
  front where the door goes.
- **Things being pushed aside** glide to their new spot over a quarter of
  a second (`move(to:relativeTo:duration:timingFunction: .easeInOut)`),
  each with a faint outline of the same kind at the spot they will go, and
  glide back the same way. Only their entities move; `lot.grid` and the
  items stay as they are until the server says otherwise.
- **A blueprint on the lot** looks the same, but calmer: the hologram in
  the Builder's orange, the outline steady, and over it "Planned: Luigi's".
  It has a `CollisionComponent` and an `InputTargetComponent` so a tap
  finds it.
- **When it is built,** `World.show` sees the blueprint go and the building
  come in the same lot: the hologram fades out as the building pops up in
  its place.
- **When the server moves something** aside for real, `World.show` glides
  the existing entity to its new place instead of popping it up afresh,
  where only its `x` and `y` changed, and brings `AnimalComponent.home` and
  its hangout seats with it.

### Gestures

- The hologram gets its own `DragGesture(minimumDistance: 0)` with
  `.targetedToEntity(where: .has(HologramComponent.self))`, put before the
  orbit with `.exclusively(before:)`, so a drag that begins on the
  hologram moves it and any other orbits. To check on both platforms
  early: whether a targeted drag wins against the untargeted one there.
- Turning the point into a ray: `RealityViewCameraContent.ray(through:in:to:)`
  (iOS 18 and macOS 15) if it can be reached from the gesture, otherwise a
  `CameraRig.ray(through:in:)` from the camera's transform, its field of
  view and the view's size (from `onGeometryChange`), which is plain maths.

## Steps

Each step builds and is useful on its own.

1. **Making room, in ALifeAPI.** `MakeRoom`, `LotArrangement`,
   `LotItem.Building.usualSize`. Tests in `ALifeKit/Tests/ALifeKitTests/LotTests.swift`
   (or a new `MakeRoomTests.swift`): a free spot moves nothing; one bed in
   the way moves to the nearest spot, away from the middle; several in the
   way each find a spot without overlapping each other; nothing is ever
   moved onto `reserved`, a blueprint or off the lot; the office, off the
   lot or on a blueprint is `nil`; a full lot is `nil`; the same input
   always gives the same answer; moving the area on lets things go home.
2. **The placement, in the app, without the server.** `ALife/Placement.swift`
   (what is being placed, its area, the arrangement), `ALife/Hologram.swift`
   (`HologramComponent`, `HologramSystem`, the hologram and outline
   builders, registered in `ALifeApp`), `World.preview(_:)` to glide the
   things in the way, the gestures and the placement bar in
   `WorldView.swift` and `AgentPanel.swift`/`KindPictures.swift`. Here
   "Build here" only fills the field with "Build a restaurant at x 38 to
   42, y 22 to 25", and is only enabled while nothing is in the way, so
   the gestures and the look can be tried on both platforms first.
3. **Blueprints on the server.** `Blueprint` and `DrawBlueprintRequest` in
   ALifeAPI; `Lot.blueprints`, decoded as empty when it isn't there so a
   new app works with an older server. In `a-life-server`: `LotHub` keeps,
   saves and drops blueprints; `LotFiles.move`; `LotSurvey` keeps their
   tiles and writes them in `lot.md`; the two routes in `routes.swift`;
   `configure.swift` gives `LotHub` the state file and the routes a way to
   tell the Builder. Tests in `a-life-server/Tests/ALifeServerTests/LotTests.swift`:
   a blueprint is refused on the office, off the lot, or with stale
   moves (409); things in the way are moved, with only `x` and `y` changed
   and their dates kept; another file on a blueprint is refused with the
   reason; the blueprint's own file in the wrong place is refused; on its
   place, the blueprint is dropped; blueprints survive a restart;
   tearing one up drops it; `lot.md` lists them with `+` on the map; the
   Builder is told (with a stand-in backend). In ALifeKit: `Blueprint` and
   the lot with and without `blueprints` round trip.
4. **The app on blueprints.** `ALifeServerClient.drawBlueprint(_:)` and
   `tearUpBlueprint(_:)`, and `ServerConnection` methods of the same name,
   with `ServerConnectionTests`; "Build here" calls it, shows a 409 as "The
   lot changed; have another look" and works the preview out again;
   `World.show` draws blueprints, fades them as their building pops up,
   and glides moved things; tapping a blueprint offers to tear it up.
5. **The Builder.** The Builder's role and the construction worker's
   prompt in `builtin-agents.yaml`, with the test that checks the shipped
   cast still reads; `DummyCharacter`'s Builder answers a blueprint message.
6. **Docs.** `README.md` (the table of the app's files, and how to build
   somewhere), `a-life-server/README.md` (the API with the two routes and
   `blueprints` in the lot, `blueprints.json` in the state directory, the
   Layout table for `LotFiles.swift`).

Later, and not part of this plan: dragging a building that already stands
to move it, with the same hologram and pushing aside; and blueprints for
the Conservationist's beds.

## Decisions

The open questions, settled for now:

1. **Placing has a button of its own** (Choose where to build); tapping a
   building in the Builder's row still just starts "Build a barn" for the
   Builder to place.
2. **Tearing up a blueprint leaves what was pushed aside where it went**;
   nothing slides back.
3. **Only built things are pushed**; other blueprints are obstacles that
   turn the outline red.
4. **Each thing goes to its nearest free spot**, with no chain reflow, for
   now.
5. **Characters may walk through blueprints**; only the building, once
   built, blocks the way.
6. **Blueprints don't expire**: each waits until it is built or torn up.
7. **The Builder can't put down blueprints itself**, for now.

## As built

- `ALifeAPI`: `Blueprint.swift` (`Blueprint`, `DrawBlueprintRequest`,
  `Blueprint.builderID`), `MakeRoom.swift` (`MakeRoom`, `LotArrangement`),
  `Lot.blueprints`, `LotItem.Building.usualSize`; tests in `LotTests.swift`
  and `MakeRoomTests.swift`.
- Server: `LotFiles.swift` (moving a file's `x:` and `y:`, file names, what
  the Builder is told), `LotSurvey.survey(_:blueprints:)` and the report's
  Blueprints section, `LotHub.draw(_:)` and `tearUp(_:)` with
  `blueprints.json`, the two routes, `DummyCharacter`'s Builder, and the
  Builder's role and the construction worker's prompt.
- `ALifeClient`: `drawBlueprint(_:)`, `tearUpBlueprint(_:)` and
  `ServerConnection.isConflict(_:)`.
- App: `Placement.swift` (`Placement`, `Placing`), `Hologram.swift`
  (`HologramComponent`, `HologramSystem`, `Hologram`), `World`'s
  `showPlacement(_:)`, blueprints and gliding moved things,
  `CameraRig.ray(through:in:relativeTo:)`, the gestures and keys in
  `WorldView`, and `PlacementBar` and the menu in `AgentPanel`.
- Dragging uses the existing untargeted drag rather than an entity-targeted
  one: a drag that starts on the hologram's tiles (found by a line of sight
  from the camera) drags it, and any other orbits, so there's no question of
  which gesture wins.
- When the server really moves something, the old entity glides over and a
  fresh one built at the new spot takes over, so animals' homes and a
  barn's horses are right, rather than moving `AnimalComponent.home`.
