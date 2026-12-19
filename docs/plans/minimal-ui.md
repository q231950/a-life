# Plan: a plain, minimal way to use a*life

## The problem

a*life is a little world: a lot of 64 by 64 tiles in a painted box with a
sky, an office tower with a room per character, sheep for helpers, phones
that ring over heads, and everything the Builder and the Conservationist
have built, planted and put out. That is the point of it, and it stays.

But some of the time you just want to get on with the agents: see who is
working and who isn't, read what they said, answer a request and tell them
what to do next. For that the world is in the way, and it is heavy to draw.
The person asked, in their words:

> we can remove some aspects which are just because of this kinda "world" -
> for example I would keep a "list" of agents who are performing work and
> those which are "idle" but I would leave out the exact buildings and all
> these little creatures and fauna.

So: a second way to run the same app, built only from plain, standard
SwiftUI (lists, navigation, toolbars, forms, menus, sheets), looking like a
native iOS and macOS app and nothing like a game.

This plan was written against `7fd2ca7` on `main`.

## Goals

- A **minimal interface** that does everything you need to work with the
  characters: who is on the server and how each is getting on, their
  conversations, answering their requests, sending messages and files,
  stopping them, the model choice, auto approve, start over, the usage
  window, how full a session is, the log, settings, notifications and Siri.
- **Plain, native look**: `NavigationSplitView`, `List`, `Section`,
  `Label`, `Form`, toolbars and menus, SF Symbols and system colours. No
  RealityKit, no custom art, no materials laid over a scene.
- **The world stays** exactly as it is, and you can switch between the two.
- **One app, one connection**: both interfaces read the same
  `ServerConnection` and `AgentSession`s, so nothing is said or kept twice.
- **Shared parts are shared**: the conversation, its rows and its sheets are
  pulled out of `AgentPanel.swift` once and used by both, so the two can't
  drift apart.

## Non-goals

- No change to the wire format, the server or the agents file. Everything
  the minimal interface shows already comes over `/v1/init` and the event
  streams. Nothing in this plan touches `ALifeAPI` or `a-life-server`.
- No buildings, beds, animals, office, rooms, whiteboards, screens, sheep,
  sky, day and night, walking, camera, holograms or blueprints in the
  minimal interface, and no plain stand-ins for them (see
  [Open questions](#open-questions) for a read-only list of the lot).
- No new app target or bundle in the first version (see
  [Switching between the two](#switching-between-the-two)).
- No redesign of the world's own panels.

## What it looks like

### The list of characters

A `NavigationSplitView`. Its sidebar is a `List` of every character on the
server, in sections:

- **Working**: everyone on the job (`isOnTheJob`: running, or waiting for
  you in the middle of its work). Whoever is waiting for you comes first,
  with an orange `exclamationmark.circle.fill`, so a request never hides
  under a busy character.
- **Idle**: everyone else: done, stopped, never started, or waiting for the
  usage limit to reset ("Back at 15:01", with an `hourglass`), or whose
  session has ended.

Within each section, alphabetical, as `sessionsByName` already sorts the
agent picker. Each row is a plain `Label`:

- the name, with a small dot in the character's colour (its `color`, or the
  spare colour for its slot) so the two interfaces agree on who is who;
- under it, in `.secondary`, what it is up to: `statusText` ("Working:
  Bash", "Waiting for you", "Idle", "Stopped", "Back at 15:01");
- on the trailing side, a count of helpers out (`subagents.count`) as a
  plain `person.2` symbol with a number, where there are any, in place of
  the sheep;
- swipe actions (iOS) and a context menu (both): Stop, while it works or
  waits; Auto approve on or off.

An empty list is a `ContentUnavailableView`: "Set a server to meet the
characters", "This server needs its access token", "Connecting…" or
"There's no one here", from `server.phase`, with a Settings button.

### A character's conversation

The detail column is the conversation with the character picked in the
list, using the whole height rather than the 300 points the world's panel
allows:

- the history (messages, tool calls, requests with Allow and Deny, files
  handed over either way), with `StepDetailView` and `UploadDetail` as
  sheets, exactly as today;
- the message field at the bottom with the paperclip, attachment chips and
  Send, in a `safeAreaInset(edge: .bottom)`;
- a toolbar with Stop (while it works or waits), and a More menu with the
  model choice (`ModelMenu`), Auto approve as a toggle, and Start over;
- the navigation title is the character's name, and the subtitle (macOS
  `navigationSubtitle`, and a second line in the principal toolbar item on
  iOS) its status and how full its session is: "Working: Bash · 84k of 167k
  until compacting · Opus 5.5" (`SessionContext.tokensText`,
  `modelName(among:)`);
- for the Builder and the Conservationist, their suggestions as a plain
  `Menu` titled "Suggestions" listing each `LotSuggestion.title` ("Build a
  barn", "Plant some roses"), which starts the request in the field as the
  pictures do now. No pictures.

With nobody picked (on an iPad or a Mac at launch), the detail is a
`ContentUnavailableView` saying to pick a character.

### Around it

- **Toolbar on the sidebar**: the connection's state as a small label when
  it isn't live ("Reconnecting…"), the log button with the count of what
  you haven't seen from while you were away (`log.unseenWhileAway`), and
  Settings.
- **Usage**: the 5-hour window at the foot of the sidebar, in a
  `safeAreaInset(edge: .bottom)`: a `Gauge` (or the existing `UsageRing`,
  which is already plain SwiftUI) with "42% of 5-hour usage · resets in
  2h 14m", dimmed "as of 14:02" once stale, and not there while there's no
  current window, exactly as `UsagePanel` decides now.
- **The log**: `EventLogView` as it is, which is already a plain `List` in a
  `NavigationStack`; picking an entry selects that character.
- **Settings**: `SettingsView` as it is, with one new row, the interface
  (below). On a Mac, the minimal interface can open it as the app's own
  Settings window (⌘,) rather than a sheet; see phase 5.

## What is kept, dropped and replaced

| Today, in the world | In the minimal interface |
|---|---|
| Status pill (`SessionStatusBar`) | Replaced: the sections say who is working, waiting and idle; the connection's state goes in the sidebar's toolbar or the empty state. |
| Agent picker (`CharacterButtons`, `CompactCharacterPicker`) | Replaced by the sidebar list. |
| Conversation (`ConversationView`, `ConversationHistory`, rows, `StepDetailView`) | Kept, shared, full height. |
| Files handed over (`Uploads.swift`) | Kept as is. |
| Auto approve (`AutoApproveToggle`) | Kept, as a toggle in the More menu and the row's context menu. |
| Model choice (`ModelMenu`), Start over, Stop | Kept. |
| Usage panel (`UsagePanel`) | Replaced by a plain row at the foot of the sidebar, reusing `UsageRing`. |
| Context panel (`ContextPanel`) | Replaced by the conversation's subtitle; the ring can follow later if it is missed. |
| Log (`EventLogView`) and its badge | Kept. |
| Settings (`SettingsView`), notifications | Kept, with the interface choice added. |
| Siri, Shortcuts, Spotlight, `OpenAgentIntent`, tapped notifications | Kept: the router opens the character in the list instead of on the lot. |
| Text size on a Mac (`TextSize.swift`) | Kept; the shared rows already use `scaledFont`. |
| Builder and Conservationist suggestions (`LotSuggestionRow`, `KindPicture`) | Replaced by a plain menu of titles. `KindPictures.swift` draws from `Buildings.Style` and `Plants.Shape`, so it stays world-only. |
| Choose where to build, holograms, blueprints (`Placement.swift`, `Hologram.swift`) | Dropped. You can still ask the Builder in words; it picks a spot itself. |
| Voices, earshot, ringing and missed calls (`Narrator`, `Voices`, `Phone.swift`, the call bars) | Dropped from the first version: see [Voices and calls](#voices-and-calls). |
| The lot and everything on it: `World`, `Office`, `RoomLights`, `Television`, `Whiteboard`, `Buildings`, `Barn`, `Hospital`, `Plants`, `Animals`, `Foals`, `Dinosaurs`, `BarnSystem`, `TurbineSystem`, `SheepSystem`, `Burst`, `CommuteSystem`, `VisitSystem`, `WalkSystem`, `TileGrid`, `CameraRig`, `SkyBox`, `Horizon`, `Skyline`, `BoxEdges`, `DaySystem`, `MergedParts`, `SharedMeshes` | Dropped. None of it is built while the minimal interface shows. |

### Voices and calls

Voices aren't really part of the world, but when they speak is: the
`Narrator` speaks only for characters within `Earshot.distance` of your
character on the lot (`World.residentsInEarshot()`), and turns what you
missed into a call that rings over a head. With no lot there is no earshot.

For the first version, the minimal interface doesn't make a `Narrator` and
doesn't speak. What you'd have missed is in the conversation and the log,
and a character with something new is already marked in the list (its
status, and the log's badge). See [Open questions](#open-questions) for
bringing voices back, such as speaking the open conversation's new lines.

One consequence to be careful of: the `Narrator`'s `HeardRepliesStoring`
remembers the last reply you heard, so that a job isn't a missed call twice.
If the minimal interface never makes a `Narrator`, switching back to the
world could ring missed calls for replies you already read in the minimal
interface. Phase 1 fixes that by moving who owns the `Narrator` (below), so
that opening a conversation in either interface clears its missed call, as
opening it on the lot does now.

## Switching between the two

### The options

1. **A separate app target** (say *a*life Lite*), with its own `@main` and
   only the files it needs. It would leave RealityKit and Phonon out of the
   binary, but it doubles the project's targets, entitlements, App Group and
   keychain set-up, push registration and intents, needs its file
   membership kept by hand (the target's group is synchronised with the
   whole `ALife/` folder now), and you couldn't flip between the two on the
   same device without two apps and two sets of notifications.
2. **A launch mode** (a launch argument or environment variable). Handy for
   Xcode and testing, but no use to someone holding the phone.
3. **A setting**, kept in `UserDefaults`, that picks the root view of the
   one window, with a picker in Settings and, on a Mac, a menu item.

### Recommendation: a setting

Go with **3**, which gives **2** for free:

- A new `@AppStorage("interface")` value, `Interface`: `.world` (the
  default, so nothing changes for anyone until they choose) or `.minimal`.
- `ALifeApp`'s `WindowGroup` shows a small `RootView` that picks
  `WorldView()` or `MinimalView()` by it. Everything both need
  (`ServerConnection`, `AppRouter`, the push registration, Siri's names, the
  text size) stays where it is, on the `WindowGroup`, above the switch.
- Settings gets a section, **Interface**, with a `Picker` ("The lot" /
  "Simple list") and a line saying what each is.
- On a Mac, the View menu gets **Show as a List** / **Show the Lot**
  (⌘⇧L), next to the text size commands, through a `CommandGroup`.
- Because `@AppStorage` reads the standard defaults, which include the
  argument domain, launching with `-interface minimal` (an Xcode scheme
  argument) opens the minimal interface without touching the setting. That
  is the launch mode, at no cost.

Why this one:

- It is the smallest change: one app, one target, one connection, nothing
  new to sign or register.
- The world costs nothing while it isn't shown. `World` is only made in
  `WorldView`'s `RealityView`, so the minimal interface never builds the lot.
  Registering the components and systems in `ALifeApp.init` is a handful of
  cheap calls and can stay.
- Switching keeps the connection, so the conversations don't load again.
- A separate, lighter target stays open for later, and is easier once the
  shared parts have been pulled out (phases 1 and 2), since the minimal
  interface will then use nothing from the world's files.

On switching: the world's `onDisappear` stops its scroll monitor already;
placing a building is cancelled (`Placing` lives in `WorldView`'s state and
goes with it); the `Narrator` hushes, as it does when its task is cancelled.

## Untangling the shared parts

Today `WorldView` is the app's hub as well as the lot's view. Several things
that have nothing to do with the world live in it or in `AgentPanel.swift`,
and the minimal interface needs them. They move out first, with no change
to how the world behaves.

### Owned by `WorldView`, needed by both

| What | Where now | Where it goes |
|---|---|---|
| Who you're talking to (`selectedID`) | `@State` in `WorldView` | An `@Observable` `AppModel` in a new `ALife/AppModel.swift`, made in `ALifeApp` and put in the environment. |
| Following a tapped notification and an intent's opening (`followTappedNotification()`, `followOpening()`, waiting up to ten seconds for the character) | `WorldView` | `AppModel`, run from a `.task` in `RootView`, so they work whichever interface shows. |
| Clearing a character's missed call and its delivered notifications when you open it | `WorldView.onChange(of: selectedID)` | `AppModel.select(_:)`. |
| The `Narrator` and its `HeardRepliesStoring` | `@State` in `WorldView`, made in `keepEarshot()` | `AppModel` owns it; the world still feeds it earshot from `World.residentsInEarshot()`. |
| Loading the voices for the server (`voices.load(from:)`) | `WorldView` | Stays in `WorldView` while only the world speaks. |
| `onAppIntentExecution(OpenAgentIntent.self)` | `WorldView` | `RootView`. |

A note on "nobody picked": in the world, `nil` means the first character
(`session(selectedBy:)`). In a split view on an iPhone, `nil` has to mean
"show the list". `AppModel.selectedID` keeps `nil` as "nobody", and the
world goes on reading it through `session(selectedBy:)`, so it still falls
back to the first.

### In `AgentPanel.swift`, needed by both

| What | Where it goes |
|---|---|
| `ConversationView`, `ConversationHistory`, `MessageRow`, `ToolUseRow`, `ApprovalRow`, `ApprovalButtons`, `ShownStep`, `StepDetailView`, `StepInput`, `ModelMenu`, `AutoApproveToggle` | A new `ALife/Conversation.swift`, no longer `private`. `ConversationHistory` takes how tall it may grow (300 in the panel, unlimited in the detail column). What only the world adds (the suggestion pictures, Choose where to build, hanging up a call on send) comes in as optional pieces: `Placing` is already an optional environment value, and the narrator becomes one too. |
| `AgentSession.isOnTheJob`, `statusText`, `statusSymbol`; `ServerConnection.session(selectedBy:)`, `sessionsByName` | Moved into `ALifeClient` (`AgentSession+Status.swift`, `ServerConnection` itself), so they can be tested. Only `statusColor`, which is a SwiftUI `Color`, stays in the app. |
| Working and Idle | A new, plain `Cast` (or `CastSections`) in `ALifeClient`: the sessions split into `working` (waiting for you first, then by name) and `idle` (by name). Both the minimal list and, if wanted, the world's status pill read it. |

### In `World.swift`, needed by both

`PlatformColor` and `World.shirt(hex:slot:)` (with its spare shirts) are in
`World.swift`, and `EventLogView` and the panels reach them through the
`shirts` environment value that `WorldView` fills from the lot. They move
to `ALife/Shirts.swift`, and the minimal interface fills `shirts` itself
from `session.color` and the slot, so a character's dot is the same colour
in both.

Nothing needs to move into `ALifeAPI`, and nothing in `ALifeClient` needs
to change its behaviour. The world-only planning types in `ALifeClient`
(`OfficePlan`, `HangoutPlan`, `Commute`, `Visit`, `DayClock`, `HorizonPlan`,
`Clouds`, `ShootingStars`) simply aren't used by the minimal interface.

## Platforms

- **iPhone**: the split view collapses into a stack: the list, then the
  conversation pushed over it. Swipe actions on rows. The message field
  sits over the keyboard through the safe area inset.
- **iPad**: sidebar and detail side by side; in slide over and narrow split
  screen, collapsed as on an iPhone.
- **Mac**: sidebar and detail, with `navigationSubtitle`, a context menu on
  each row, ⌘. to stop the character you're talking to, Return to send,
  the View menu's interface item, and Settings in its own window (⌘,) in
  the minimal interface. The window keeps its `defaultSize`; the minimal
  interface is happy much smaller.
- **Notifications** are iPhone and iPad only, as now; nothing changes in
  `AppDelegate` beyond the router being followed from `RootView`.
- **Accessibility**: standard rows read well with VoiceOver for free; each
  row's label is the name, its value the status, as the picker's are today.

## How it gets built, step by step

Each phase is one small pull request that leaves the app working and
building on CI. The hardware here is too weak to build the app, so each
step relies on the Build workflow (iOS Simulator and macOS) and the package
tests in CI, and on the person trying it on a device.

1. **Lift the app's state out of `WorldView`.** Add `AppModel` (selection,
   following notifications and intents, the `Narrator`, clearing missed
   calls), made in `ALifeApp`. Move `PlatformColor` and the shirts to
   `Shirts.swift`. Move `isOnTheJob`, `statusText`, `statusSymbol`,
   `session(selectedBy:)` and `sessionsByName` into `ALifeClient`, and add
   `Cast` with its Working and Idle, with tests. `WorldView` reads all of it
   from the environment. No visible change.
2. **Pull the conversation out of `AgentPanel.swift`** into
   `Conversation.swift`, with the height limit and the world's extras as
   parameters or optional environment values. No visible change.
3. **The switch and an empty minimal interface.** `Interface`, `RootView`,
   the Settings section, the Mac menu item, and `MinimalView`: the split
   view with the Working and Idle list, its empty states, and a detail that
   only says who you picked. Following notifications and intents selects
   in the list.
4. **The conversation in the detail column**: the shared conversation at
   full height, the toolbar with Stop and More (model, auto approve, start
   over), the subtitle, files, and the suggestions menu for the Builder and
   the Conservationist.
5. **Around it**: the usage row, the log button with its badge, the
   connection's state, row swipe actions and context menus, ⌘. on a Mac,
   and Settings as its own window there.
6. **Documentation**: the app's files table in `docs/architecture.md`, a
   section in `docs/using-the-app.md` on the two interfaces and how to
   switch, and a line in the README.

Voices in the minimal interface, a list of the lot, or a lighter target, if
wanted, come after, each as its own step.

## Testing

- **ALifeKit**: tests for `Cast` (who lands in Working and Idle, that
  waiting for you comes first, that the usage limit and a terminated
  session are idle, alphabetical order, auto approve turning "waiting" off),
  for the moved `statusText` and `statusSymbol`, and for
  `session(selectedBy:)` and `sessionsByName`. These go in
  `ALifeKit/Tests/ALifeKitTests` as `CastTests` and alongside
  `ServerConnectionTests`, and run on macOS and Linux in CI, so they can't
  use SwiftUI.
- **The app** has no tests of its own. Each phase is checked by CI's build
  for the iOS Simulator and macOS, and by hand against a server started
  with `ALIFE_BACKEND=dummy`, which costs nothing: switch both ways with a
  character mid-job; answer a request in each; send a file; tap a
  notification and run "Open the Builder" in each interface; check that a
  reply read in the minimal interface doesn't ring as a missed call back in
  the world; and try it on an iPhone, an iPad and a Mac.
- **Previews**: `MinimalView` gets a `#Preview` with a
  `ServerConnection(serverURLStore: InMemoryServerURLStore())`, as
  `WorldView`'s has.
- The server isn't touched, so its tests aren't affected.

## Risks

- **Two interfaces to keep up.** Every new feature now asks "and in the
  list?". Sharing the conversation and the status code (phases 1 and 2)
  keeps that small; the README's tables should say which interface a file
  belongs to.
- **Moving state out of `WorldView`** is the riskiest step, because the
  narrator, missed calls and notification following are subtle and the app
  has no tests. Keep phase 1 a pure move, and try calls, missed calls and a
  tapped notification on a device before going on.
- **`nil` meaning two things** (the first character on the lot, nobody in
  the list). Easy to get wrong in `AppModel`; see above.
- **Missed calls** ringing for replies already read in the minimal
  interface, if the `Narrator` isn't shared. Covered by phase 1.
- **The world's state is lost on switching**: the camera, where your
  character stood, a building being placed. Acceptable, and the same as a
  relaunch, but worth saying in Settings.
- **The Builder without Choose where to build**: blueprints drawn from
  another device still show up for the Builder, but you can't see or tear
  them up in the minimal interface.

## Open questions

1. **Sections**: Working and Idle as you asked, with whoever waits for you
   at the top of Working? Or a third section, **Waiting for you**, above
   both? And should a character waiting for the usage limit be Idle, or a
   section of its own, **Paused**?
2. **Voices**: leave them out of the minimal interface, or speak the new
   lines of the conversation you have open (treating it as "in earshot"),
   with no ringing calls? A toggle in Settings either way?
3. **The lot as a list**: would a plain, read-only section of what's built
   and planted ("The Lot: Restaurant, 12 roses, 3 unicorns…") be welcome,
   or is it exactly the kind of thing to leave out?
4. **Helpers**: is a count of helpers on the row enough, or would you like
   them listed under their character, as disclosure rows, with what each
   was sent to do?
5. **The default**: should a new install start in the world (as planned) or
   in the list? And should the iPhone and the Mac remember their choice
   separately (they do, being separate defaults) or not?
6. **Naming**: "Simple list", "Minimal", "Focus"? The plan says "minimal
   interface" for now.
7. **A lighter target later**: is a separate build without RealityKit and
   Phonon worth having, such as for an older device, once the shared parts
   are pulled out?
