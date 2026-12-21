# Plan: Minimal, a plain way to use a*life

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
native iOS and macOS app and nothing like a game. It is called
**Minimal**: that is its name in Settings, in the Mac's View menu, in the
stored setting (`"minimal"`) and in the code (`Interface.minimal`,
`MinimalRootView`, the `ALifeMinimal` module). The other one is **the
lot** to the person using the app, and the world in the code (`.world`,
`WorldView`).

This plan was written against `7fd2ca7` on `main`.

## Goals

- A **Minimal interface** that does everything you need to work with the
  characters: who is on the server and how each is getting on, their
  conversations, answering their requests, sending messages and files,
  stopping them, the model choice, auto approve, start over, the usage
  window, how full a session is, the log, settings, notifications and Siri.
- **Talking and listening, hands-free**: you can hold a whole conversation
  with a character by voice alone, without looking at the screen or typing:
  say what you want, hear its replies in its own voice, answer its requests,
  stop it and move on to another character, all out loud (see
  [Talking to the characters](#talking-to-the-characters)).
- **Plain, native look**: `NavigationSplitView`, `List`, `Section`,
  `Label`, `Form`, toolbars and menus, SF Symbols and system colours. No
  RealityKit, no custom art, no materials laid over a scene.
- **Built from modules**, before anything else: each part has one job, sits
  in a module that imports only what that job needs, and is handed what it
  uses rather than reaching for it, so another front end could be put
  together from the same parts later without untangling anything (see
  [Built from modules](#built-from-modules)).
- **The world stays** exactly as it is, and you can switch between the two.
- **One app, one connection**: both interfaces live in the one app target
  and read the same `ServerConnection` and `AgentSession`s, so nothing is
  said or kept twice.
- **Shared parts are shared**: the conversation, its rows and its sheets are
  pulled out of `AgentPanel.swift` once, into a module of their own, and
  used by both, so the two can't drift apart.
- **Light to run**: only what has really changed, and is on screen, is
  drawn again. A character's new message redraws its conversation, not the
  list; a change of activity redraws its row, not its neighbours (see
  [Drawing only what changed](#drawing-only-what-changed)).

## Non-goals

- No change to the wire format, the server or the agents file. Everything
  the Minimal interface shows already comes over `/v1/init` and the event
  streams. Nothing in this plan touches `ALifeAPI` or `a-life-server`.
  Messages you speak go with the existing `MessageOrigin.siri`, so the
  server already tells the character a word may have been misheard. Its
  note says "through Siri", which is near enough; a `.voice` origin of its
  own would be a wire format change, for later if it matters. Hearing how
  a helper is getting on while it works would need one too; that is
  described in [Helpers](#helpers) as a later step, outside this plan's
  phases.
- No buildings, beds, animals, office, rooms, whiteboards, screens, sheep,
  sky, day and night, walking, camera, holograms or blueprints in the
  Minimal interface, and no plain stand-ins for them: no list, summary or
  count of what's on the lot, and no view of the lot of any kind (see
  [Decisions](#decisions), 4, and [The lot, out of
  sight](#the-lot-out-of-sight)).
- No second app target or bundle: both interfaces stay in the one app, and
  no separate target is planned (see [Decisions](#decisions), 8). The
  modules keep one possible, but nothing here builds it.
- No moving the world out of the app target in this plan; see [Later, if
  it's wanted](#later-if-its-wanted).
- No redesign of the world's own panels.

## Built from modules

The person put it plainly: "keeping composability and modular design in
mind is king." So this is the rule the rest of the plan follows, ahead of
how anything looks: every part of Minimal has one job, lives in a module
that imports only what that job needs, and is given what it works with
rather than reaching for it. Then a lighter app of its own, a widget, a
watch app or a command-line client could later be put together from the
same modules without taking anything apart first. None of those is planned
(see [Decisions](#decisions), 8); the point is that none of them would need
the app untangled to begin.

### What there is today

- **`ALifeKit`**, a Swift package with no dependencies (tools 5.10, Swift 5
  language mode, iOS 17 and macOS 14), tested in CI on macOS and on Linux
  (`swift:6.2-bookworm`), so nothing in it may import SwiftUI, UIKit,
  AppKit, RealityKit, AVFoundation or Speech. Two modules:
  - `ALifeAPI`: the wire format, which the server shares.
  - `ALifeClient`: what a front end uses to talk to a server:
    `ServerConnection`, `AgentSession`, `EventLog`, the `Narrator` and its
    `SpeechEngine` protocol, `AgentMatcher`, the errand helpers, and the
    stores behind small protocols (`ServerURLStoring`,
    `AccessTokenStoring`, `HeardRepliesStoring` and others). Foundation and
    Observation only. It also holds the world's plain-maths planning types
    (`OfficePlan`, `HangoutPlan`, `Commute`, `Visit`, `DayClock`,
    `HorizonPlan`, `Clouds`, `ShootingStars`, `LotSuggestion`).
- **`a-life-server`**, the Vapor server, which uses `ALifeAPI`.
- **The `ALife` app target** (iOS 26 and macOS 26, Swift 5 mode), one
  module with everything else in it: the app and its scene, the world
  (RealityKit, `World`, `WorldView` and some thirty files of the lot), the
  panels (`AgentPanel.swift`, `EventLogView`, `UsageGauge.swift`,
  `SettingsView`), `Voices` (Phonon, from the `xn-ptts` package), the
  intents and `AppDelegate`. The one shared object made outside the view
  tree is `AppRouter.shared`, which intents and the app delegate reach.

So the model is a module already, and tested on Linux; the views aren't, and
the conversation both interfaces need is in the same file as the world's
panel.

### The modules

Two packages and the app. `ALifeKit` keeps everything that is plain Swift
and testable on Linux, and gains two modules; a new package,
`ALifeAppleKit`, holds what needs Apple's frameworks; the app puts them
together.

```
                        ┌──────────────── ALife (app target) ────────────────┐
                        │ composition root: ALifeApp, RootView, Interface,   │
                        │ AppRouter, AppDelegate, intents, SettingsView,     │
                        │ and the world (RealityKit)                         │
                        └───┬───────────────┬───────────────┬────────────────┘
                            │               │               │
ALifeAppleKit         ┌─────▼──────┐  ┌─────▼──────┐  ┌─────▼──────┐
(iOS 26, macOS 26)    │ALifeMinimal│  │ALifeShared-│  │ ALifeAudio │
                      │  SwiftUI   ├─►│     UI     │  │  Phonon,   │
                      └─────┬──────┘  │  SwiftUI   │  │  Speech    │
                            │         └─────┬──────┘  └─────┬──────┘
                            │               │               │
ALifeKit              ┌─────▼──────┐        │               │
(Linux too)           │ ALifeVoice ◄────────┼───────────────┘
                      └─────┬──────┘        │
                      ┌─────▼───────────────▼┐
                      │     ALifeClient      │◄── ALifeFakes (tests, previews)
                      └──────────┬───────────┘
                      ┌──────────▼───────────┐
                      │       ALifeAPI       │◄── a-life-server
                      └──────────────────────┘
```

An arrow is "imports". Every module the app uses, the app imports too.

| Module | Package | May import | What's in it |
|---|---|---|---|
| `ALifeAPI` | `ALifeKit` | Foundation | The wire format, unchanged. |
| `ALifeClient` | `ALifeKit` | `ALifeAPI`, Foundation, Observation | As now, plus what both interfaces read: `Cast`, `HelperRoster`, the status helpers (`hasJobUnderWay`, `isPausedByUsageLimit`, `isOnTheJob`, `statusText`, `statusSymbol`), `sessionsByName` and `session(selectedBy:)`, and `AppModel` (who you're talking to, what's open, the `Narrator`). |
| `ALifeVoice` (new) | `ALifeKit` | `ALifeClient`, Foundation, Observation | Talking, as logic only: `VoiceConversation`, `VoiceCommand`, `EndOfUtterance`, and the protocols the platform fills, `SpeechListening` (the microphone, heard words) and `VoiceModelStatus` (whether the voices are ready, and fetching them). |
| `ALifeFakes` (new) | `ALifeKit` | `ALifeClient`, `ALifeVoice` | Sample characters (running, waiting for you, paused by the usage limit, idle, with helpers out and back) as `SessionState`s and `AgentSession`s, a `ServerConnection` filled with them and no network, a speech engine that writes down what it was asked (moved from `NarratorTests`), a scripted `SpeechListening` and a test clock. For tests and previews only. |
| `ALifeSharedUI` (new) | `ALifeAppleKit` | `ALifeClient`, SwiftUI and the UI frameworks it already uses (AVKit, PDFKit, PhotosUI) | What both interfaces draw: the conversation and its rows, `StepDetailView`, the call bars, `ModelMenu`, `AutoApproveToggle`, the files handed over (`Uploads.swift`), `EventLogView`, `UsageRing`, the shirts and `PlatformColor`, `statusColor`, the text size, and the `narrator`, `shirts` and `textScale` environment values. Knows nothing of either interface. |
| `ALifeMinimal` (new) | `ALifeAppleKit` | `ALifeSharedUI`, `ALifeVoice`, `ALifeClient`, SwiftUI; `ALifeFakes` for previews | The Minimal interface: `MinimalRootView` and the small views it is made of (below). |
| `ALifeAudio` (new) | `ALifeAppleKit` | `ALifeVoice`, `ALifeClient`, PhononTTS, AVFoundation, Speech | The platform's side of voice, no views: `Voices` (Phonon, meeting `SpeechEngine` and `VoiceModelStatus`), `SpeechInput` (SpeechAnalyzer and the input tap, meeting `SpeechListening`) and the audio session's two modes. |
| `ALife` | the app | everything above, RealityKit, AppIntents, UserNotifications | The composition root and the world: `ALifeApp`, `RootView`, `Interface`, `AppRouter` and following it, `AppDelegate`, the intents and shortcuts, `SettingsView`, and every file of the lot. |

### The rules

1. **`ALifeKit` stays plain.** Its modules import Foundation, Observation
   and each other, and nothing for drawing or sound. The Linux job in CI
   would fail to build otherwise, so it is the rule's check.
2. **Dependencies point down the diagram, never up.** `ALifeAppleKit`
   depends on `ALifeKit` by path; `ALifeKit` depends on nothing, so it
   can't reach back. `ALifeVoice` depends on `ALifeClient`, not the other
   way, so a front end without voice (a widget, a command-line client)
   doesn't carry it.
3. **The world and `ALifeMinimal` never import each other.** `ALifeMinimal`
   can't: a package can't depend on an app target, and RealityKit isn't
   among its imports. The other way, in the app, only `RootView.swift`
   imports `ALifeMinimal`, and none of the world's files do.
4. **`ALifeSharedUI` knows neither interface.** It imports neither
   `ALifeMinimal` nor anything of the world; what one interface adds to a
   shared view comes in through a slot (below).
5. **`ALifeMinimal` doesn't touch the platform's sound.** It talks to
   `ALifeVoice`'s protocols and never imports `ALifeAudio`, so its views
   can be previewed with fakes and would work in a front end with no
   microphone.
6. **The app is the only place that knows every module**, makes the
   objects, and chooses the interface. `AppRouter.shared` stays its only
   shared object, for intents and the app delegate, which run outside the
   view tree; no module reaches it.
7. **`ALifeFakes` is for tests and previews.** No code in the app, in
   `ALifeAudio` or in `ALifeSharedUI` outside a `#Preview` uses it.

How they're checked, from phase 2 on:

- **By the package graph.** CI builds the new package on macOS with
  `swift build --package-path ALifeAppleKit
  --explicit-target-dependency-import-check error`, so a module that
  imports a sibling it doesn't declare (say, `ALifeMinimal` importing
  `ALifeAudio`) fails the build. The Linux job keeps `ALifeKit` plain
  (rule 1).
- **By a small script** for what the graph can't see, because the world is
  in the app target and RealityKit is a system framework:
  `scripts/check-module-boundaries.sh`, run in CI, fails if
  `ALifeMinimal` or `ALifeSharedUI` imports RealityKit, if any file in
  `ALife/` but `RootView.swift` imports `ALifeMinimal`, or if anything
  outside the tests and previews imports `ALifeFakes`. It is a few `grep`s,
  and goes away once the world is a module of its own.

### Handed in, not reached for

- **Shared state through the environment**, as `ServerConnection`,
  `Voices` and `PushRegistration` are now: `ALifeApp` makes
  `ServerConnection`, `AppModel` and, from phase 7, `VoiceConversation`,
  and puts them in the environment above the switch. Views read them with
  `@Environment(AppModel.self)` and so on. No new singletons.
- **What only the platform can do, through protocols given to
  initialisers**: `SpeechEngine`, `SpeechListening`, `VoiceModelStatus`,
  `HeardRepliesStoring`, and a new `NotificationClearing` (clearing a
  character's delivered notifications: UserNotifications on iOS in the app,
  nothing on a Mac or in a preview). `AppModel` and `VoiceConversation`
  take them in `init`, so tests and previews hand in fakes.
- **What only the app can do, as environment actions**, like SwiftUI's own
  `openURL`: showing Settings and switching to the lot are actions
  `RootView` sets. Where an action isn't set, its button isn't there, so
  `MinimalRootView` works in a preview or in another app without them.
- **What one interface adds to a shared view, through a slot.** The world's
  conversation has extras (the Builder's and the Conservationist's
  suggestion pictures, Choose where to build) that live with the lot.
  `ConversationView` takes an optional `accessory` view builder, which the
  world fills and Minimal leaves empty, rather than reading the world's
  `Placing` from the environment.

### Small views, composed

Each view in `ALifeMinimal` does one thing and takes the least it needs,
usually an id or a value, and `MinimalRootView` puts them together:
`MinimalSidebar` (the Working and Idle sections), `MinimalCharacterRow(id:)`,
`MinimalUsageRow`, `MinimalConversationDetail`, `MinimalConversationToolbar`
and `MinimalConversationSubtitle`, the `WaitingForYouButton` and
`WaitingForYouList`, the `HelpersButton`, `HelperPicker` and `HelperPage`,
and the `TalkBar` with its `TalkLevelMeter`. Views that are the interface
or one of its columns start with `Minimal`; sheets and bars are named for
what they show. Small views are also what keeps redrawing small (see
[Drawing only what changed](#drawing-only-what-changed)).

Every file has `#Preview`s built from `ALifeFakes`: a character running,
waiting for you, paused by the usage limit, idle, with one helper and with
several, the empty states, and the talk bar in each of its states, in light
and dark and at a large text size. Previews need no server and no
microphone, which is also the proof that a view doesn't reach past what it
was handed.

### The test of it

A lighter app, were one ever wanted, would be one file: an `@main` whose
`WindowGroup` shows `MinimalRootView`, with a `ServerConnection` and an
`AppModel` in the environment, and `ALifeAudio`'s `Voices` and
`SpeechInput` handed to a `VoiceConversation` if it should talk. A widget
would use `ALifeClient`'s `Cast` and `ALifeSharedUI`'s shirts; a
command-line client `ALifeClient` and `ALifeVoice`'s `VoiceCommand`. If any
of those couldn't be written without moving code first, a boundary is in
the wrong place, and that is worth fixing in the phase that drew it.

### Why the lines are where they are

- **A package of its own for the Apple-only modules**, rather than more
  targets in `ALifeKit`: `swift test` on Linux builds every target in the
  package, and SwiftUI isn't there; `ALifeKit` also says iOS 17 and macOS
  14, where SpeechAnalyzer needs 26. `ALifeAppleKit/` sits beside
  `ALifeKit/` at the top of the repository, with swift-tools-version 6.2,
  iOS 26 and macOS 26, and the Swift 5 language mode like the app, and the
  app adds it as a local package as it does `ALifeKit`.
- **`AppModel` in `ALifeClient`**: it is who you're talking to, what's
  open and the `Narrator`, with no SwiftUI, so it is tested on Linux.
  What touches the platform stays outside: following `AppRouter` is a
  `.task` in the app, which calls `AppModel.select(_:)`, and clearing
  notifications comes in as `NotificationClearing`.
- **`VoiceConversation` beside `AppModel`, not in it**: `AppModel` is in
  `ALifeClient`, which mustn't depend on `ALifeVoice` (rule 2). The app
  makes the `VoiceConversation` with the `AppModel` it reads and moves.
- **The world stays in the app target for now.** It is some thirty files,
  its components and systems are registered in `ALifeApp.init`, and it
  draws from the app's asset catalogue. Moving it buys Minimal nothing,
  since `ALifeMinimal` already can't see it; the script guards the other
  way until it moves.
- **`SettingsView` and the intents stay in the app**: Settings reads
  `Voices` and the interface choice, and the intents belong to the app's
  bundle. Both are app glue.

### Later, if it's wanted

None of these is in this plan's phases, and none is needed for Minimal:

- The world into an `ALifeWorld` module in `ALifeAppleKit`, with
  `ALifeWorld.register()` called from `ALifeApp.init` for its components
  and systems. Rule 3 is then the package graph's, both ways, and the
  script's check for it goes.
- The world's planning types (`OfficePlan`, `HangoutPlan`, `Commute`,
  `Visit`, `DayClock`, `HorizonPlan`, `Clouds`, `ShootingStars`,
  `LotSuggestion`) out of `ALifeClient` into an `ALifeLotPlans` module, so
  a widget's client doesn't carry them.
- The `Narrator`, `SpeechEngine` and `SpokenText` from `ALifeClient` into
  `ALifeVoice`, once nothing outside voice uses them.
- What the intents share (`IntentServices`) into a module an extension or
  widget could use too.
- `SettingsView` into `ALifeSharedUI`, once it reads the voices through
  `VoiceModelStatus` rather than `Voices`.

## What it looks like

### The list of characters

A `NavigationSplitView`. Its sidebar is a `List` of every character on the
server, in sections:

- **Working**: everyone with a job under way (`Cast.hasJobUnderWay`,
  below): running; stopped in the middle of its work to ask you something;
  or paused by the usage limit, waiting for it to reset so it can carry on
  by itself. A character waiting for your answer or for the usage limit
  stays exactly where it is in this section; it is marked in place, not
  moved (see [Rows stay put](#rows-stay-put) and
  [Paused by the usage limit](#paused-by-the-usage-limit)).
- **Idle**: everyone else: done, stopped, never started, or whose session
  has ended.

Each row is a plain `Label`:

- the name, with a small dot in the character's colour (its `color`, or the
  spare colour for its slot) so the two interfaces agree on who is who;
- under it, in `.secondary`, what it is up to: `statusText` ("Working:
  Bash", "Waiting for you", "Idle", "Stopped", "Back at 15:01");
- while it waits for your answer, an orange
  `exclamationmark.circle.fill` on the row and its status line in orange.
  That is only a marker: the row doesn't move, and the
  [Waiting for you](#waiting-for-you) button is where you find everyone
  waiting at a glance;
- while it is paused by the usage limit, an `hourglass.circle` in
  `.secondary` on the row and "Back at 15:01" as its status line, in
  `.secondary` too. Never orange: orange means it needs *you*, and a paused
  character doesn't;
- on the trailing side, a count of helpers out (`subagents.count`) as a
  plain `person.2` symbol with a number, where there are any, in place of
  the sheep. It is a button of its own (borderless, so it doesn't select
  the row) that opens the [Helpers](#helpers) sheet for that character. The
  helpers are never listed in the sidebar itself, so the list doesn't grow,
  shrink or shift as they go out and come back;
- swipe actions (iOS) and a context menu (both): Stop, while it works,
  waits or is paused (stopping a paused character calls off its carrying
  on, as the server's `interrupt()` does now); Auto approve on or off; and
  in the context menu, Helpers, while it has any in this conversation.

An empty list is a `ContentUnavailableView`: "Set a server to meet the
characters", "This server needs its access token", "Connecting…" or
"There's no one here", from `server.phase`, with a Settings button.

### Rows stay put

The person asked for it plainly: "I don't want movement in the list when
it's not about starting/finishing something." So the list follows one rule:

> A row moves only when a character starts or finishes work, that is, when
> it goes from Idle to Working or from Working to Idle. Nothing else ever
> moves a row.

- **What moves a row**: a job starting (you send a message, or a task
  arrives through Siri) and a job ending (it finishes, you stop it, you
  start it over, or its session ends). Moving from one section to the other
  is animated, so the eye can follow.
- **What never moves a row**: waiting for your answer and being answered,
  turning auto approve on or off, new messages or tool calls, its activity
  changing ("Working: Bash" to "Working: Edit"), helpers going out and
  coming back, a call or a missed call, how full its session is, the model,
  and the usage limit: running into it, its countdown, and the limit
  resetting so the character carries on. These change what the row *shows*
  (its status line, markers and badges), never where it *is*.
- **Order within a section: alphabetical by name**, the same order as
  `sessionsByName`, which the world's agent picker has used since #93
  (`localizedStandardCompare`, so "Engineer II" comes after "Engineer"),
  with the server's slot as the tie-breaker so that two characters with the
  same name never swap. A row going into a section lands in its
  alphabetical place.

  Why alphabetical rather than by when each started work: a name never
  changes while the server runs, so the order can't change during work by
  construction; you can find a character without reading the list, and its
  place in Working is the same as in Idle and in the world's picker. When it
  started isn't on the wire either (only the server's push notifier keeps a
  job's start), so ordering by it would need a wire format change, and the
  app's guess would reset on every reconnect. The one thing ordering by
  start would give, seeing who has been at it longest, is better said in the
  row's subtitle later if it's missed.
- **Which section** comes from whether a job is under way, not from whether
  the character is waiting for you. Today's `isOnTheJob` is `status ==
  .running || isWaitingForYou`, and `isWaitingForYou` is false while auto
  approve is on. Turning auto approve on while a character waits would make
  it flash into Idle and back for the moment before the server answers.
  `Cast.hasJobUnderWay` is true when the session isn't `.terminated` and
  any of these holds:
  - running: `status == .running`;
  - stopped to ask: `stopReason == .requiresAction`, or any
    `pendingApprovals`, whatever auto approve says;
  - paused by the usage limit: `stopReason == .usageLimit`
    (`isPausedByUsageLimit`, below).

  Everything else (`stopReason` of `.endTurn`, `.interrupted`, none, or one
  this version doesn't know) is Idle. The world keeps its `isOnTheJob` as it
  is.

### Paused by the usage limit

The person asked for it: "They should stay in their working section, marked
as waiting for usage limits." A character that runs into Claude's 5-hour
usage limit in the middle of a job hasn't finished it; it carries on by
itself once the limit resets. So it stays in Working, in its alphabetical
place, marked in place, and goes on as before when the limit resets.

**How the server and the app tell it apart today**, with no change to
either:

- When a turn ends on the 5-hour limit, `ClaudeCharacter` (in
  `handleResult`) arranges to carry on (`wait(until:for:)`, kept in
  `PendingContinues` so it outlasts a restart) and emits
  `statusChanged(.idle, stopReason: .usageLimit, resumesAt:)`, with
  `resumesAt` a minute after the reset. Its documentation says so plainly:
  "A turn that ends on Claude's 5-hour usage limit isn't the end of the
  job." After a restart, `carryOn(after:)` emits the same again.
- A minute after the reset it says "please continue" as a*life
  (`continueAfterLimit()`), which emits `.running`: the same job carrying
  on, not a new one.
- `stopReason == .usageLimit` is therefore a state of its own on the wire,
  distinct from finishing (`.endTurn`), being stopped (`.interrupted`) and
  never having started (none), and it lasts exactly as long as the server
  means to carry on: you sending something, stopping it or starting over
  calls the waiting off (`stopWaitingForLimit()`) and replaces the stop
  reason. `AgentSession.resumesAt` already reads it, and is only set while
  the stop reason is `.usageLimit`.
- So `isPausedByUsageLimit`, moved into `ALifeClient` with the other status
  helpers, is just `status != .terminated && stopReason == .usageLimit`.
  It goes by the stop reason, not by `resumesAt`, so a paused character
  whose time is missing still counts as paused; its status line is then
  "Paused for the usage limit" rather than "Back at 15:01".
- If the server can't arrange to carry on (it couldn't read when the limit
  resets, or the character has no Claude Code session yet), it reports the
  limit as an error message and ends with `.endTurn`: the job is over, and
  the character goes to Idle as for any other job that ends.
- If carrying on fails after the reset ("Couldn't carry on after the usage
  limit"), the server ends with `.endTurn` too, and the character goes to
  Idle then.

**What changes the row, and what doesn't:**

| What happens | Section | What the row shows |
|---|---|---|
| A running character runs into the limit | Stays in Working | `hourglass.circle` and "Back at 15:01", in `.secondary` |
| The limit resets and it carries on | Stays in Working | "Working: …" again |
| You send it a message while it is paused | Stays in Working (the server calls off the waiting and it runs at once) | "Working: …" |
| You stop it while it is paused | To Idle | "Stopped" |
| You start it over while it is paused | To Idle | "Idle" |
| The server couldn't arrange to carry on, or carrying on failed | To Idle | "Idle", with the error in the conversation |

**An idle character that can't start because of the limit**: the app
doesn't guess from the usage gauge. A character moves into Working only
when the server says its job started, which it does as soon as you send
it something (`say(_:)` emits `.running` before Claude Code has answered).
If Claude Code then answers at once that the limit is in force, the server
waits and will carry on by itself, so the job you gave it is genuinely
under way: it stays in Working, paused, and doesn't move again when the
limit resets. If the server can't carry on (above), the job ends and it
goes back to Idle. Either way the row moves only when work starts or ends.
The message field doesn't warn or hold the message back when the gauge is
full; the gauge at the foot of the sidebar already says so, and the
character remembers what you asked for when the limit resets.

**Not waiting for you.** A paused character needs nothing from you, so it
is *not* in `Cast.waiting`: not in the [Waiting for you](#waiting-for-you)
sheet or popover, not in the button's count, and not in "who's waiting?".
Its marker is never orange.

**By voice**: "who's working?" reads Working in its order, saying of a
paused character "Ada is paused until 15:01" (or "Ada is paused for the
usage limit" without a time); "what are you doing?" to a paused character
answers "Paused for the usage limit until 15:01". When the character you're
talking to runs into the limit, the voice conversation says so once, at
the next pause: "Ada has run into the usage limit and carries on at 15:01."
A paused character doesn't count as working for the voice conversation's
two-minute end, so the microphone isn't kept on until the limit resets.

### Waiting for you

Since a waiting character stays in its place, the Minimal interface has one
place that gathers everyone waiting for your answer: the **Waiting for you**
button and what it opens.

- **The button**: a toolbar item (`exclamationmark.bubble`, "Waiting for
  you") with an orange count badge (`.badge(_:)`) of the characters waiting.
  It is always there, so the toolbar doesn't shift; with nobody waiting it
  has no badge and is disabled. It sits in the window's toolbar
  (`.primaryAction`), so it can be reached from the list and from any
  conversation.
- **What it shows**: a `List` of just the characters waiting for you, each
  row with the character's dot and name, and what it is asking: the tool
  and the first line of the input of its oldest pending approval ("Run
  Bash: swift test --package-path ALifeKit", "Edit World.swift"), and "and 2
  more" if it has several. The order is the same alphabetical one as the
  sidebar; characters appear and leave as they start and stop waiting, and
  the rest don't move. The data is `Cast.waiting`, so the button, the sheet
  and the voice command read the same list. Characters paused by the usage
  limit aren't in it, nor in the count: they don't need you (see
  [Paused by the usage limit](#paused-by-the-usage-limit)).
- **Tapping a row** dismisses it and selects that character
  (`AppModel.select(_:)`), and the conversation scrolls to the waiting
  request, as the world's "Answer the Builder" button does now. On an
  iPhone, that pushes the conversation.

  Recommended over Allow and Deny right in the sheet: a request is a real
  action, and the conversation shows it in full, with `StepDetailView` for
  the whole input and the context of what the character was doing. One
  line of a command isn't enough to say yes to. Answering in one place
  (`ApprovalRow`) also keeps the two interfaces alike. Allow and Deny in the
  sheet can follow later if going to the conversation turns out to be too
  slow for harmless requests.
- **On a Mac (and an iPad)**: a **popover** from the button rather than a
  sheet. A sheet on a Mac is modal and covers the window, where a popover
  stays light, closes when you click elsewhere and is what a toolbar list
  like this usually is. **⌘⇧A** ("answer") opens it, through a
  `CommandGroup` item in the View menu, *Waiting for You*, next to the
  interface item; the arrow keys move between rows, Return opens one, and
  Escape closes it.
- **On an iPhone**: the popover adapts to a **sheet**
  (`presentationCompactAdaptation(.sheet)`) with the `.medium` and `.large`
  detents and a drag indicator, so a few characters fit in the half sheet
  with the conversation still showing above, and a Done button.
- **If it empties while open** (you answered elsewhere, from another device,
  by voice, or auto approve was turned on), its rows go as they would
  anyway, and once none are left it shows a `ContentUnavailableView`,
  "Nobody's waiting for you", with a checkmark, and closes itself after a
  second and a half. It never closes while it still lists anyone.
- **By voice**: "who's waiting?" reads the same list in the same order:
  "The Builder wants to run Bash. The Engineer wants to edit World.swift.
  Talk to which?", and a name moves the voice conversation there, where the
  request is asked as in [Requests and questions by
  voice](#requests-and-questions-by-voice). With nobody waiting: "Nobody's
  waiting for you."
- **Notifications** (iPhone and iPad): a tapped notification about a request
  goes straight to that character, as now, not to the sheet, since it is
  already about one character. Selecting it from the sheet clears its
  delivered notifications through `AppModel.select(_:)`, as opening it from
  the list does.
- **Accessibility**: the button's label says the count ("Waiting for you:
  2"), and the sheet's rows read as "the Builder, Run Bash: swift test…".

### Helpers

The person asked for it: "Please bring up a sheet to select a helper which
then brings up the list of tasks of the helper and possibly its updates if
we have that info. If there's only 1 helper, open the task sheet directly."
So the row keeps its count, and the count opens a **Helpers** sheet.

#### What the app hears about a helper today

Checked against the code at `84bb034`:

| What | Sent? | Where |
|---|---|---|
| Who it is | Yes: an `id`, Claude Code's id for the `Agent` (or older `Task`) call that sent it off; a made-up one from the dummy backend. | `Subagent.id` in `ALifeAPI/Models.swift` |
| What it was sent to do | Yes, in a few words: the `Agent` call's `description` ("Measure the north corner"), else the kind of subagent (`construction-worker`), else "Helping out". | `Subagent.task`, set in `ClaudeCharacter.sendOff` |
| Whether it is out | Yes: `subagent.started` and `subagent.finished`, and `subagents` in each session of `/v1/init` and `/v1/sessions`: the helpers out *right now*, in the order they were sent off. | `SessionEvent`, `SessionState.subagents`, `AgentSession.subagents` |
| When it went and came back | Only while the app is following the stream: each event's envelope carries the server's `time`. `/v1/init` has no times, so after a reconnect the helpers out are known but not since when. | `EventEnvelope.time`; the log already uses it for "Sent a helper off" and "A helper reported back" |
| Helpers that are back | Not as helpers: one that has reported back leaves `subagents`. But the call that sent it stays in the character's conversation as a `tool.used` entry with the **same id**, `tool_name` `Agent` (or `Task`) and the description as its `input`, until the conversation starts over. Helpers sent off by a helper, and the dummy backend's, have no such entry. | `ConversationEntry.toolUse`, emitted in `ClaudeCharacter.handleAssistant` |
| How it ended | No: `subagent.finished` is the same whether it reported back, failed or was called back when you stopped the character. | `callEveryoneBack()` emits it too |
| Its full instructions | No: the `Agent` call's `prompt` isn't sent. Nor is the kind of subagent, or whether it runs in the background; the server keeps those to itself (`HelperOut`). | `ClaudeCharacter` |
| Its updates: what it says, its tool calls, its to-do list | No: "Its helpers' tools aren't sent". Messages with a `parent_tool_use_id` are only used to count tokens. | `handleAssistant`'s `fromHelper`; the server's README, `tool.used` |
| What it found | No: the `Agent` call's `tool_result` only ends the errand. The character usually says what came of it in its next reply, which is in the conversation. | `handleToolResults` |

So, today, each helper is **one errand**: a few words of what it was sent to
do, whether it is out or back, and, if the app was watching, when. There
are **no updates** while it works. The sheet is designed around that, and
makes room for updates once the server sends them (below).

#### How it opens

- **From the row**: the `person.2` count (helpers out), as a button. It
  opens the sheet for that character without selecting it, so on an iPhone
  it opens over the list and doesn't push the conversation.
- **From the conversation**: a **Helpers** toolbar item (`person.2`, with
  the count out as a badge) on a Mac and an iPad. It is always there, so the
  toolbar doesn't shift, and disabled while the conversation has had no
  helpers. On an iPhone the navigation bar only has room for Talk, Stop and
  More, so it is an item in the More menu instead, "Helpers (2)".
- **From the row's context menu**: Helpers, while the character has any in
  this conversation, so helpers that are all back can be looked at from the
  list too.
- **On a Mac**, **⌘⇧H** (*Helpers* in the View menu, next to *Waiting for
  You*) opens it for the character whose conversation is open.

#### What it shows

The sheet is a `NavigationStack`. Its root is the **picker**: a `List` of
the character's helpers in this conversation, out and back alike, each row a
`Label` with the task, and under it in `.secondary` "Out for 4 min" with a
small `ProgressView`, or "Back" with `arrow.down.left.circle` (the log's
symbol for a helper reporting back). "Back" rather than "Done" and no
checkmark, since the app can't tell a helper that finished from one called
back. The title is "The Builder's Helpers".

**Order: the order they were sent off**, and nothing ever moves a row: a
new helper is added at the bottom, and one coming back changes its mark in
place rather than going to a section of its own, as [Rows stay
put](#rows-stay-put) asks of the list of characters.

Picking a helper **pushes** its page onto the stack:

- the task, in full, as its title and first line;
- "Sent by the Builder", with the character's dot;
- whether it is out or back, and when it was sent off and came back
  ("Sent off at 14:02 · back at 14:09"), each left out when the app didn't
  see it happen;
- **Show in the conversation**, for a helper whose call is in the
  conversation: it closes the sheet, selects the character and scrolls to
  the `Agent` call, where what the character said next usually tells what
  came of it;
- **Updates**: a section that, today, holds one plain line in `.secondary`:
  "Helpers don't send updates while they work. The Builder tells you what
  they found." Once the server sends updates, this is where they go (see
  [Updates, later](#updates-later)).

There is nothing to do to a helper on its own page: Claude Code can stop a
helper by itself, but a*life only ever stops the whole character, with Stop.

**Push, not one sheet replacing another.** Dismissing the picker to present
a helper's sheet would animate two sheets one after the other, lose your
place in the list, and be awkward to undo; on a Mac, popovers can't be
chained like that at all. A push keeps one sheet with a back button, works
the same in a sheet and in a popover, and lets the one-helper shortcut
(below) still have a way back to the others.

#### With one helper, straight to it

What opens is decided by a small, tested `HelperRoster.start` in
`ALifeClient` (below), and follows the count you tapped:

- **exactly one helper out**: straight to its page. If others in this
  conversation are back, it is pushed over the picker, so the back button
  ("Helpers") leads to them; if it is the only one, it is the root, with no
  back button;
- **none out and exactly one back**: straight to that one, as the root;
- **two or more out, or none out and two or more back**: the picker;
- **none at all**: nothing opens; the row has no count and the button is
  disabled.

#### While it is open

- **A helper starts**: it is added at the bottom of the picker, and
  nothing else moves. If you are on a helper's page, you stay there; if
  that page was the root (the only helper), a back button to the picker
  appears, and a short "2 helpers" line under the title says another went
  out. The page never swaps itself for another.
- **A helper comes back**: its row and its page change from "Out" to "Back"
  in place. The sheet never closes by itself, unlike Waiting for you, since
  there is still something to read.
- **The character is stopped**: its helpers are called back, so they all
  turn "Back".
- **It starts over, or its session ends**: the conversation is new and its
  helpers gone, so the sheet shows a `ContentUnavailableView`, "No helpers
  in this conversation", until you close it.
- **The app reconnects**: the roster is built again from `/v1/init` (see
  below), so the times seen before are kept for helpers still known, and
  missing for those that went and came back while it was away.

#### Mac, iPad and iPhone

As for Waiting for you: a **popover** on a Mac and an iPad, from the
button or the row's count, with a fixed size and the `NavigationStack`
inside; the arrow keys move between rows, Return opens one, ⌘[ goes back
and Escape closes it. On an iPhone it adapts to a **sheet**
(`presentationCompactAdaptation(.sheet)`) with the `.medium` and `.large`
detents, a drag indicator and Done.

#### By voice

"What are your helpers doing?", "how are your helpers?" or "what's the
helper doing?", said to the character you're talking to, is answered from
the roster without bothering the character, as "what are you doing?" is:
"Two helpers out: Search the flower beds, for 4 minutes, and Check the
hedges. One is back: Measure the north corner." With none: "No helpers out."
As with the other commands, it is only a command when it's all you said.
"What are you doing?" already adds "with 2 helpers out" (`ErrandWords`).

#### Accessibility

- The row's count reads "2 helpers out", with the hint "Shows what they
  were sent to do"; the toolbar button reads "Helpers, 2 out".
- Each helper's row reads its task, with the value "Out for 4 minutes" or
  "Back"; out and back are said in words, never only by the spinner or the
  symbol.
- With VoiceOver on and a helper's page open, its coming back is announced
  once ("Measure the north corner is back").
- Everything is in standard rows, so Dynamic Type and Voice Control work as
  in the rest of the interface.

#### Where it goes

| Where | What |
|---|---|
| `ALifeKit/Sources/ALifeClient/HelperRoster.swift` | The helpers of a session in this conversation, in the order first seen: every `Agent` or `Task` call in the conversation (also one that became a request, by its `toolUseID`), and every helper in `subagents` or seen in a `subagent.started`, each once, by id. Each is out or back, with when it was sent off and came back if seen. Ids are only ever added, at the end, so the order can't change while the app follows the stream; it is rebuilt from the conversation and then `subagents` when a snapshot comes in, and emptied by `conversation.started`. `start` is the one-helper rule above. Owned by `AgentSession`, which feeds it each envelope with its `time`. |
| `ALifeAppleKit/Sources/ALifeMinimal/Helpers.swift` | `HelpersButton` (the row's count and the toolbar item), `HelperPicker`, `HelperPage`, and the popover and sheet around them. They read the character's `HelperRoster` and nothing else. |
| `ALifeKit/Sources/ALifeVoice/VoiceCommand.swift` | "What are your helpers doing?" and its words. |

#### Updates, later

Updates need the server to send them, which is a wire format change and so
outside this plan's phases: a step of its own afterwards, if the sheet
turns out too thin without them. The least that would give the helper's
page something to show, all of it additive (new, optional fields and a new
event type that older front ends ignore):

- **In `ALifeAPI`**: `Subagent` gains `kind` (`construction-worker`) and
  `instructions` (the `Agent` call's `prompt`, trimmed to a few thousand
  characters), both optional. A new event, `subagent.tool_used`, with
  `subagent_id` and a `ToolUse`, for each tool a helper uses; a `TodoWrite`
  call is passed on with its to-do list, which is the helper's "list of
  tasks". `subagent.finished` gains an optional `outcome` (`reported_back`,
  `failed`, `called_back`) and `report`, the first few lines of the `Agent`
  call's result. `SessionState` keeps a short `helpers` history (the last
  20, with their last 30 tool calls each), so `/v1/init` carries finished
  helpers and their updates too.
- **In the server**: `ClaudeCharacter.handleAssistant` emits a helper's
  tool calls instead of skipping them (`fromHelper`), `handleToolResults`
  passes on the report, `callEveryoneBack()` says `called_back`, and
  `DummyCharacter` sends a few made-up steps per helper so it can be tried
  for free.
- **In `ALifeClient`**: `HelperRoster` reads them; nothing else changes.
- Tests on both sides, and the API section of the server's README
  (`subagent.started`, the new event, `subagent.finished`, `/v1/sessions`).

The helper's page then shows its kind and instructions under the task, its
to-do list with ticks, its tool calls newest first in the Updates section,
how it ended, and its report; the picker's rows add the latest update as a
second line; and "what are your helpers doing?" reads each one's latest
step. Until then, the page says plainly that there are no updates, and
points to the conversation.

### A character's conversation

The detail column is the conversation with the character picked in the
list, using the whole height rather than the 300 points the world's panel
allows:

- the history (messages, tool calls, requests with Allow and Deny, files
  handed over either way), with `StepDetailView` and `UploadDetail` as
  sheets, exactly as today;
- the message field at the bottom with the paperclip, attachment chips and
  Send, in a `safeAreaInset(edge: .bottom)`;
- a toolbar with Stop (while it works, waits or is paused by the usage
  limit), Helpers on a Mac and an iPad (see [Helpers](#helpers)), and a
  More menu with the model choice (`ModelMenu`), Auto approve as a toggle,
  Start over, and on an iPhone, Helpers;
- the navigation title is the character's name, and the subtitle (macOS
  `navigationSubtitle`, and a second line in the principal toolbar item on
  iOS) its status and how full its session is: "Working: Bash · 84k of 167k
  until compacting · Opus 5.5" (`SessionContext.tokensText`,
  `modelName(among:)`).

The Builder and the Conservationist get the same conversation as everyone
else, with nothing added: no suggestions, pictures or menu of what they
could build or plant (see [The lot, out of sight](#the-lot-out-of-sight)).

With nobody picked (on an iPad or a Mac at launch), the detail is a
`ContentUnavailableView` saying to pick a character.

### Around it

- **Toolbar on the sidebar**: the connection's state as a small label when
  it isn't live ("Reconnecting…"), the log button with the count of what
  you haven't seen from while you were away (`log.unseenWhileAway`), and
  Settings. **Waiting for you** sits in the window's toolbar, above
  whichever column is showing (see [Waiting for you](#waiting-for-you)).
- **Usage**: the 5-hour window at the foot of the sidebar, in a
  `safeAreaInset(edge: .bottom)`: a `Gauge` (or the existing `UsageRing`,
  which is already plain SwiftUI) with "42% of 5-hour usage · resets in
  2h 14m", dimmed "as of 14:02" once stale, and not there while there's no
  current window, exactly as `UsagePanel` decides now.
- **The log**: `EventLogView` as it is, which is already a plain `List` in a
  `NavigationStack`; picking an entry selects that character.
- **Settings**: `SettingsView` as it is, with one new row, the interface
  (below). On a Mac, the Minimal interface can open it as the app's own
  Settings window (⌘,) rather than a sheet; see phase 5.

### The lot, out of sight

The person was clear: "Leave out the lot entirely." The Minimal interface
shows nothing of the lot: no list or summary of what's built, planted or
put out, no counts, no section, no menu or picker of kinds, no "where" and
no pictures. The lot itself is untouched, though, and the agents carry on
working on it:

- **You can still ask for it in words.** Tell the Builder "build a barn" or
  the Conservationist "plant some roses", typed or spoken, and it does so as
  now, writing its file in the lot's `buildings/` or `garden/` and picking
  the spot itself. What it did shows only as it would for any character:
  its replies and tool calls in its conversation. Nothing else in the
  Minimal interface changes because something was built.
- **No suggestions.** The Builder's and the Conservationist's suggestions
  (`LotSuggestion`, the pictures in `LotSuggestionRow`) aren't shown, not
  even as a plain menu of titles: they are a picture of what the lot could
  hold, so they go with it. The two are characters like any other here.
- **No choosing where to build** and nothing about blueprints or
  holograms (see the table below).
- **Notifications** stay as they are: they are about a character's job
  (done, waiting for you), not the lot, so a job that built something
  notifies just as any other job does. The Minimal interface adds no
  notifications of its own about the lot.
- **By voice** there is no command for the lot ("what's on the lot?" is not
  one). Said to a character, it is just a message, and the character
  answers in words like any other reply; the app itself never reads out
  what's on the lot.
- **The world** still shows all of it, as now, for whenever you switch.

## What is kept, dropped and replaced

| Today, in the world | In the Minimal interface |
|---|---|
| Status pill (`SessionStatusBar`) | Replaced: the sections say who is working and idle, the orange marker and the Waiting for you button who is waiting; the connection's state goes in the sidebar's toolbar or the empty state. |
| Agent picker (`CharacterButtons`, `CompactCharacterPicker`) | Replaced by the sidebar list. The compact picker's orange badge of others waiting becomes the Waiting for you button's badge. |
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
| Builder and Conservationist suggestions (`LotSuggestionRow`, `KindPicture`) | Dropped, with no menu in their place: they're about the lot. `KindPictures.swift` draws from `Buildings.Style` and `Plants.Shape`, so it stays world-only. You can still ask in words. |
| Choose where to build, holograms, blueprints (`Placement.swift`, `Hologram.swift`) | Dropped. You can still ask the Builder in words; it picks a spot itself. |
| Voices, calls and missed calls (`Narrator`, `Voices`, `IncomingCallBar` and the call bars in `AgentPanel.swift`) | Kept, and grown into a voice conversation you can hold hands-free: see [Talking to the characters](#talking-to-the-characters). Earshot comes from who you're talking to rather than where you stand. |
| The ringing handset over a head (`Phone.swift`, `RingSystem`) | Replaced by a `phone.fill` badge on the row, and by the character asking for you out loud while you're in a voice conversation. |
| The helpers' sheep (`SheepSystem`) | Replaced by the count on the row and the [Helpers](#helpers) sheet: what each was sent to do, out or back. |
| The lot and everything on it: `World`, `Office`, `RoomLights`, `Television`, `Whiteboard`, `Buildings`, `Barn`, `Hospital`, `Plants`, `Animals`, `Foals`, `Dinosaurs`, `BarnSystem`, `TurbineSystem`, `Burst`, `CommuteSystem`, `VisitSystem`, `WalkSystem`, `TileGrid`, `CameraRig`, `SkyBox`, `Horizon`, `Skyline`, `BoxEdges`, `DaySystem`, `MergedParts`, `SharedMeshes` | Dropped, with no list, summary or count in its place. None of it is built while the Minimal interface shows. |

## Talking to the characters

The person's answer to the open question about voices was a clear yes, and
more: "I want to be able to communicate with the agents using only audio
and voice input via speech recognition." So the Minimal interface can hold a
conversation with a character entirely by voice: you speak, the app hears
you on this device and sends what you said; the character's replies are
spoken back in its own voice; requests, stopping and moving to another
character are all done out loud. You can put the phone in your pocket or
look away from the Mac and carry on.

### What there is already

| What | Where | What it does now | In a voice conversation |
|---|---|---|---|
| `Voices` | `ALife/Voices.swift`, moving to `ALifeAudio` in phase 7b | Phonon text to speech on the device, the model downloaded from the server once; a voice per character by its place in the list; `say(_:voice:)` and `stop()`. | Kept as the only way characters speak. Its audio session set-up (`freshPlayer()`, `.playback` with `.mixWithOthers`) learns a second mode for while the microphone is on (below). |
| `SpeechEngine` | `ALifeClient/Narrator.swift` | The protocol `Voices` meets, so the `Narrator` can be tested with a fake. | Kept; the voice conversation speaks through it too. |
| `Narrator` | `ALifeClient/Narrator.swift` | Says the characters' new lines while they're in earshot, one at a time; keeps what you missed and rings once a job is done (`calls`, `take(callFrom:)`, `decline(callFrom:)`, `hangUp(on:)`, `endCall(with:)`, `clearMissedCall(from:)`); remembers what you heard between launches (`UserDefaultsHeardRepliesStore`). | Kept and shared (phase 1). Earshot becomes "the character you're talking to". |
| `SpokenText` | `ALifeClient/Narrator.swift` | Turns a reply's Markdown into something to say: no code blocks, links' addresses or table rules. | Kept, and used for requests read out too. |
| `AgentMatcher` | `ALifeClient/AgentMatcher.swift` | Finds the character meant by a name as said ("engineer", "the Builder", "conservation"), for Siri's `AgentQuery`. | Reused for "talk to the Builder". |
| Siri and Shortcuts | `AgentIntents.swift`, `TaskIntents.swift`, `ALifeShortcuts.swift` | Send a task, check on one, stop a character, open its conversation. Siri does its own listening. | Kept as they are; one new intent starts a voice conversation (below). |
| `MessageOrigin.siri` | `ALifeAPI/Models.swift`, used in `ClaudeCharacter` | The server adds a note that the message was spoken and may be misheard. | Every spoken message is sent with it. |

There is no speech recognition in the app yet, and no microphone or speech
recognition usage description in `ALife-Info.plist`. Both are new.

### Starting and ending a voice conversation

- **With a character**: a **Talk** button (`waveform`, labelled "Talk to the
  Builder") in the conversation's toolbar, next to Stop. On a Mac, ⌘T. The
  conversation you have open is the one you're talking in.
- **Hands-free, with nobody picked**: a Talk button in the sidebar's
  toolbar starts a voice conversation that asks "Who would you like to talk
  to?" and listens for a name.
- **From Siri, the Action button or a shortcut**: a new
  `TalkToAgentIntent` ("Talk to the Builder in a*life"), an `OpenIntent`
  like `OpenAgentIntent` but with `supportedModes: .foreground`, opens the
  app in its interface, selects the character through `AppRouter` and starts
  a voice conversation with it. With no character given, it starts the
  hands-free one. It goes in `ALifeShortcuts` with its phrases; there are
  four app shortcuts now, well under the limit of ten.
- **Ending it**: say "goodbye", "that's all" or "stop listening"; press End
  on the talk bar; or press Talk again. It also ends by itself after two
  minutes in which you said nothing and no character you're talking to was
  working, with a short falling tone and "Talk to you later". A phone call,
  Siri or another app taking the microphone pauses it, and it picks up again
  when the interruption ends if the system says it may
  (`AVAudioSession.InterruptionOptions.shouldResume`), and ends otherwise.

While a voice conversation is on, the message field is replaced by a
**talk bar** in the same `safeAreaInset(edge: .bottom)`: what you're saying
as it is heard (the settled words in `.primary`, the guesses still in
progress in `.secondary`), a small level meter, who you're talking to, and
End. The conversation above it carries on showing everything, so what was
said by voice is also there to read and scroll back through.

Only one voice conversation runs at once, in the app as a whole: starting
one with another character moves it over rather than starting a second.

### A turn, step by step

The voice conversation goes round a loop, which lives in a plain,
testable type in `ALifeVoice` (`VoiceConversation`, below):

1. **Listening.** The microphone is on and the words come in as you say
   them. A soft rising tone says it's listening, the first time and after
   each reply.
2. **End of what you said.** You've finished when you've been quiet for a
   moment after the last settled word: 1.2 seconds by default, longer (2
   seconds) if what you said so far ends in "and", "but", "so", "then" or a
   comma-like pause the recogniser marks. Saying "over" or "send it" at the
   end sends at once and isn't sent. The pause can be set in Settings
   (Short, Normal, Long) for people who speak with longer pauses.
3. **A moment to take it back.** A short tone, then about a second in which
   "cancel", "scratch that" or "no, wait" drops what you said and goes back
   to listening. The talk bar shows the words with a Cancel button for that
   second too, for anyone looking.
4. **Sending.** What you said goes through `AgentSession.send(_:via: .siri)`,
   exactly like a typed message, so it shows in the conversation and the
   server notes that it was spoken. Sending hangs up any call from that
   character, as typing does now (`narrator.hangUp(on:)`). If it can't be
   sent, `lastError` is said ("That didn't send: not connected to a
   server") and the words are kept for "try again".
5. **While it works.** Nothing is said unless something happens: a quiet
   tick every 15 seconds says it's still at it, so silence never leaves you
   wondering. Asking "what are you doing?" or "how's it going?" answers from
   `statusText` and `activity` ("Working: running Bash"), without bothering
   the character. You can carry on speaking: like typing, a message sent
   while it works is answered at its next step.
6. **Its reply.** What the character says is spoken through the `Narrator`
   in its voice, then the loop goes back to listening.

The same commands work at any point in the loop, and are matched only when
they're all you said (so "stop the tests from failing" is a message, not a
command): "stop" or "quiet" (stop speaking), "stop working" or "stop the
Builder" (interrupt it, after "Stop the Builder? It will drop whatever it is
doing." and a yes, as `StopAgentIntent` asks), "say that again", "read it
all" (a request's whole input), "talk to the Engineer", "who's working?"
(the Working section, read out), "who's waiting?" (the same list as
[Waiting for you](#waiting-for-you), read out), "what are your helpers
doing?" (the [Helpers](#helpers) sheet, read out), "what did I miss?" (the
calls, below) and "goodbye".

### Hearing you: speech recognition

- **SpeechAnalyzer**, new in iOS 26 and macOS 26, which the app already
  requires (`IPHONEOS_DEPLOYMENT_TARGET` and `MACOSX_DEPLOYMENT_TARGET` are
  26.0). It runs on the device only, handles long, natural speech, gives
  guesses as you speak and settled text after, and nothing you say leaves
  the device except as the message you send.
  - A `SpeechTranscriber` in the device's language, with volatile results on
    for the talk bar, and a `SpeechDetector` so that silence isn't
    transcribed and the end of what you said is found sooner.
  - Where `SpeechTranscriber` isn't available on the device or for the
    language, a `DictationTranscriber`, which is on more devices.
  - The language's model is fetched through `AssetInventory` the first time,
    with progress shown in Settings, in a **Listening** row under Voices,
    much as the voice model's download is.
  - The characters' names are given to the analyser as context
    (`AnalysisContext`'s contextual strings), so that "Conservationist" and
    "Engineer II" are heard as names.
- **`SFSpeechRecognizer`** is not used: SpeechAnalyzer does all of it on the
  device. If SpeechAnalyzer turns out to be missing something on one of the
  platforms, `SFSpeechRecognizer` with `requiresOnDeviceRecognition` is the
  fallback, behind the same protocol.
- The microphone's audio comes from an `AVAudioEngine` input tap, converted
  to the analyser's best format, in `SpeechInput` in the new `ALifeAudio`
  module. It sits behind a small `SpeechListening` protocol in `ALifeVoice` (start, stop,
  and a stream of heard words, each marked settled or not, with times), so
  that `VoiceConversation` can be tested with a fake that "hears" scripted
  words.

### Hearing them: replies spoken back

The `Narrator` does the speaking, as it does on the lot, with **earshot**
meaning the character you're talking to:

- while a voice conversation is on, `VoiceConversation` tells `AppModel`
  who is in earshot, and `AppModel`, which owns the `Narrator`, calls
  `narrator.listen(to:inEarshot:)` and `listenerMoved(inEarshot:)` with
  just that character's id, so its new lines are said at once, one at a
  time, in its voice, and only its;
- moving to another character ("talk to the Engineer") moves earshot over:
  what the first was in the middle of saying is cut off and kept, and calls
  you once its job is done, exactly as walking away from it on the lot does;
- with no voice conversation on, nobody is in earshot and nothing is said,
  unless you turn on **Read the open conversation aloud** in Settings
  (off by default), which makes the character whose conversation is open
  and on screen the one in earshot, without listening.

Replies are said through `SpokenText`, so code blocks and addresses are
skipped. A reply that is mostly code says so: "There's a code block in the
conversation." `Voices.load(from:)` moves from `WorldView` to the app's
`RootView`, so the voice model is fetched whichever interface shows. Until
the voices are ready, the voice conversation still works but says nothing:
the talk bar says "Voices aren't ready yet: replies are in the
conversation", and Talk offers to fetch them. The talk bar learns this from
`VoiceModelStatus`, which `Voices` meets, so `ALifeMinimal` never sees
Phonon.

### Interrupting: barge-in

You can cut a character off mid-sentence:

- **Saying something**: while a reply is being said and the speech detector
  hears you start to speak, the reply stops (`Voices.stop()`) and what you
  say is taken in as usual. What was left of the reply counts as heard,
  through a new `Narrator.cutOff(_:)` that stops the line being said and lets
  go of the rest of that speaker's waiting lines, without touching its calls.
  It is still all in the conversation.
- **Saying "stop" or "quiet"**: stops speaking without sending anything.
- **Without your voice**: the End and Stop speaking buttons on the talk bar,
  the headphones' play/pause (`MPRemoteCommandCenter`'s toggle command, while
  a voice conversation is on), and on a Mac, Escape.

Hearing yourself is the catch: the phone's own speaker is heard by its
microphone, and Phonon plays through its own `AVAudioEngine`
(`PhononPlayer`), not through the input's, so the system's echo cancellation
may not cover it. So:

- with **headphones** (wired, AirPods, any Bluetooth route), barge-in by
  voice is on;
- on the **built-in speaker**, the microphone is muted while a reply is
  said (half duplex), and you interrupt with "stop" said loudly enough to
  pass a raised threshold, or with the buttons. If voice processing on the
  input (`setVoiceProcessingEnabled(true)`) turns out to cancel Phonon's
  output well enough, this can be lifted; phase 7 tries it on a device.

### Requests and questions by voice

- **A request for your yes or no** (`session.pendingApprovals`, while
  `isWaitingForYou`): the character asks out loud, in its voice, with a
  short, plain version of the call: "I'd like to run Bash: swift test
  --package-path ALifeKit. Shall I?" (the tool name, then the input's first
  line through `SpokenText`, at most 25 words; "read it all" says the rest).
  It listens for a **closed set** of answers: "yes", "allow", "go ahead",
  "do it" allow; "no", "deny", "don't" deny; anything else is "Sorry, yes or
  no?", asked twice at most, after which it is left waiting on the screen and
  in the list, as it is now. The answer goes through
  `AgentSession.respond(to:allow:)` and is said back ("Allowed." or
  "Denied."). Several waiting are asked one at a time, oldest first.
- **Auto approve** can be turned on or off by voice ("approve everything",
  "ask me first"), with the same confirmation as the toggle shows, said out
  loud.
- **A question in a reply** ("Shall I use Postgres or SQLite?") is just a
  reply: you answer it by speaking, as you would by typing.
- **A request from a character you aren't talking to**: it isn't said in the
  middle of another conversation. A soft two-note chime plays, and at the
  next pause "The Engineer is waiting for you. Talk to it?" A yes moves the
  voice conversation over to it.

### Picking who to talk to by voice

- "Talk to the Builder", "switch to the Engineer", or just the name when the
  hands-free conversation asks who: matched with `AgentMatcher` against the
  characters on the server, with "talk to", "switch to" and "agent" after a
  name dropped first, as the Siri phrases allow since #95.
- `AgentMatcher.match(_:in:)` takes `LotAgent`s; a small overload for any
  list of ids and names lets it match `AgentSession`s too, without changing
  how it scores.
- One clear match goes straight there: "Here's the Builder." Two close ones
  ask: "The Engineer or the Engineer II?" None: "I don't know anyone called
  that. Who's here: …", reading the names.
- Moving to a character selects it in the list too (`AppModel.select(_:)`),
  so the screen follows if you look at it.

### Calls and missed calls in the Minimal interface

With the `Narrator` shared (phase 1), calls work in the Minimal interface
much as on the lot, just without the ringing handset:

- A character that finished a job while you weren't talking to it, with
  something you didn't hear, **calls you**: its row gets a green
  `phone.fill`, and the conversation's toolbar shows **Take the call** and
  **Decline**, using `IncomingCallBar` and `OngoingCallBar` out of
  `AgentPanel.swift` (moved into `Conversation.swift` in phase 2).
- In a voice conversation, a call is announced at the next pause, never in
  the middle of a reply: "The Engineer has finished and has something to
  tell you. Take it?" Yes is `take(callFrom:)`, which says what it had to say
  in its voice; no is `decline(callFrom:)`. "Hang up" while it talks is
  `endCall(with:)`. "What did I miss?" goes through every call and missed
  call in turn.
- A **missed call** (a job finished while you were away) is a grey
  `phone.arrow.down.left` on the row, as quiet as on the lot. Opening the
  conversation clears it (`AppModel.select(_:)`, which calls
  `clearMissedCall(from:)`), and so does talking to the character, since
  you're asked "You have a missed call from the Builder. Hear it?" first.
- Because heard and declined replies are remembered in the one
  `UserDefaultsHeardRepliesStore`, a reply heard or read in the Minimal
  interface doesn't ring again in the world, nor the other way round.

### The audio session

- **iOS**: while a voice conversation is on, `.playAndRecord` with
  `.defaultToSpeaker`, `.allowBluetoothHFP` and `.allowBluetoothA2DP`, and
  other apps' audio ducked (`.duckOthers`) rather than mixed. The mode,
  `.voiceChat` for its echo cancellation or `.spokenAudio` for its sound, is
  settled on a device in phase 7. Outside one,
  `Voices` keeps its `.playback` with `.mixWithOthers`. `Voices` gets a
  setting for which (`Voices.isListening`, say) so that `freshPlayer()` stops
  setting the category back to `.playback` before every line, which it does
  now and which would cut the microphone off.
- Route changes (headphones in or out) switch barge-in on or off, and
  taking headphones out pauses listening, as the system does with music.
- **Locked and in a pocket**: `UIBackgroundModes` gets `audio`, so a voice
  conversation started while the app was in front carries on with the
  screen locked or the app in the background, until you end it. It never
  starts by itself in the background.
- **macOS**: there's no `AVAudioSession`; the input and output are the
  system's chosen devices. The app is sandboxed with the hardened runtime,
  so the target gets the Audio Input resource access
  (`ENABLE_RESOURCE_ACCESS_AUDIO_INPUT`, the
  `com.apple.security.device.audio-input` entitlement).

### Permissions

- `NSMicrophoneUsageDescription` in `ALife-Info.plist`: "a*life listens
  while you talk to a character, so you can speak to it instead of typing."
- `NSSpeechRecognitionUsageDescription`: "What you say to a character is
  turned into text on this device, and only sent as your message." Whether
  SpeechAnalyzer itself asks for speech recognition permission is checked in
  phase 7; the description goes in either way, so the fallback can ask.
- Both are asked for the first time you press Talk, not at launch. If either
  is refused, Talk explains why it can't listen, with a button to Settings,
  and replies can still be read aloud.

### Platforms

- **iPhone**: the main hands-free device: Talk, the talk bar, the Action
  button through `TalkToAgentIntent`, and carrying on locked.
- **iPad**: the same; with a keyboard, ⌘T.
- **Mac**: Talk in the toolbar and ⌘T, Escape to stop speaking, and the
  View menu's interface item; no background mode is needed, the app keeps
  running.
- **visionOS**: not a target of the app (`SUPPORTED_PLATFORMS` is iPhone,
  iPad and Mac), so nothing here; the design doesn't stand in its way.
- **The world**: the voice conversation is built for the Minimal interface.
  Because it lives in `ALifeVoice`, with nothing of Minimal in it, the world
  could use it later, with earshot from the lot when you aren't talking; that isn't part
  of this plan.

### Accessibility

- Everything said is also written: your words in the conversation as you
  sent them, the replies, the requests and how you answered them. Tones
  always come with something on the screen (the talk bar's state), so
  nothing depends on hearing alone either.
- **VoiceOver**: when a voice conversation starts with VoiceOver on, the
  app says so once and doesn't post its own announcements on top of the
  characters' voices; the talk bar's state is an accessibility value
  ("Listening", "Sending", "The Builder is speaking"). Talk and End have
  plain labels and hints.
- The pause before sending can be made longer (Settings), and "send it"
  always sends, for anyone who speaks slowly or with pauses.
- With Voice Control, the buttons have names you can say ("Talk", "End"),
  and the talk bar stays out of the way of Voice Control's own listening by
  ending the voice conversation if Voice Control is turned on mid-way.

### Where the code goes

| Where | What |
|---|---|
| `ALifeKit/Sources/ALifeVoice/VoiceConversation.swift` | The loop above as a `@MainActor @Observable` type: its state (off, choosing, listening, sending, waiting for the reply, speaking, asking yes or no), who you're talking to, the words heard, and what to do next. It is given a `SpeechListening`, a `SpeechEngine`, a clock and the `AppModel` (for the `Narrator` and selection) in its `init`, and calls `AgentSession` to send, respond and interrupt. The clock is so the pauses can be tested. |
| `ALifeKit/Sources/ALifeVoice/VoiceCommand.swift` | What a settled utterance means: a message, or one of the commands (among them "what are your helpers doing?"), or a yes or no to a request, or a name. Pure functions over text. |
| `ALifeKit/Sources/ALifeVoice/EndOfUtterance.swift` | When what you said is over: given the times of the heard words, whether they're settled, and the pause setting. |
| `ALifeKit/Sources/ALifeVoice/SpeechListening.swift` | The protocols the platform fills: `SpeechListening` (start, stop, heard words with times, settled or not, and the input level) and `VoiceModelStatus` (whether the voices are ready, how far a download has got, and fetching them). |
| `ALifeKit/Sources/ALifeClient/Narrator.swift` | `cutOff(_:)` for barge-in, and `SpokenText.request(_:)` for a request said out loud. |
| `ALifeKit/Sources/ALifeClient/AgentMatcher.swift` | An overload for ids and names, and "agent", "talk to" and "switch to" dropped. |
| `ALifeKit/Sources/ALifeFakes/` | A scripted `SpeechListening`, the recording `SpeechEngine` and a test clock, for `ALifeVoice`'s tests and the talk bar's previews. |
| `ALifeAppleKit/Sources/ALifeAudio/SpeechInput.swift` | SpeechAnalyzer, the input tap and the model download, meeting `SpeechListening`. |
| `ALifeAppleKit/Sources/ALifeAudio/Voices.swift` | `Voices`, moved from the app, meeting `SpeechEngine` and `VoiceModelStatus`, with the listening audio session mode. The app's dependency on `xn-ptts` (PhononTTS) moves to `ALifeAudio` with it. |
| `ALifeAppleKit/Sources/ALifeMinimal/TalkBar.swift` | `TalkBar`, `TalkLevelMeter`, the Talk buttons and the tones, reading `VoiceConversation` and `VoiceModelStatus` only. |
| `ALife/AgentIntents.swift`, `ALife/ALifeShortcuts.swift` | `TalkToAgentIntent` and its phrases. |
| `ALife/SettingsView.swift` | Listening: the speech model, the pause, and Read the open conversation aloud. |
| `ALife/ALifeApp.swift` | Makes `Voices`, `SpeechInput` and the `VoiceConversation`, and puts them in the environment. |
| `ALife-Info.plist`, `ALife.xcodeproj` | The two usage descriptions, the audio background mode and Audio Input on the Mac. |

## Switching between the two

### The options

1. **A separate app target**, with its own `@main` and only the modules it
   needs. It would leave RealityKit (and Phonon, if it didn't talk) out of
   the binary, but it doubles the project's targets, entitlements, App Group and
   keychain set-up, push registration and intents, needs its file
   membership kept by hand (the target's group is synchronised with the
   whole `ALife/` folder now), and you couldn't flip between the two on the
   same device without two apps and two sets of notifications. Not planned:
   both interfaces stay in the one app (see [Decisions](#decisions), 8).
2. **A launch mode** (a launch argument or environment variable). Handy for
   Xcode and testing, but no use to someone holding the phone.
3. **A setting**, kept in `UserDefaults`, that picks the root view of the
   one window, with a picker in Settings and, on a Mac, a menu item.

### Recommendation: a setting

Go with **3**, which gives **2** for free:

- A new `@AppStorage("interface")` value, `Interface`: `.minimal` (the
  default) or `.world`. See [Which one opens](#which-one-opens).
- `ALifeApp`'s `WindowGroup` shows a small `RootView`, in the app, that
  picks `WorldView()` or `MinimalRootView()` (from `ALifeMinimal`) by it,
  with an `if`, so only the one showing exists: the other isn't kept hidden
  behind it, and `WorldView`, its `RealityView` and `World` are never made
  while Minimal shows. `RootView` is the composition root's one view: it
  follows `AppRouter`, loads the voices, and sets the environment actions
  `MinimalRootView` uses (show Settings, show the lot). Everything both
  need (`ServerConnection`, `AppModel`, `AppRouter`, the push registration,
  Siri's names, the text size) is made in `ALifeApp` and put in the
  environment on the `WindowGroup`, above the switch.
- Settings gets a section, **Interface**, with a `Picker` of **Minimal**
  and **The Lot**, and a line saying what each is.
- On a Mac, the View menu gets an **Interface** picker, **Minimal** (⌘⇧M)
  and **The Lot** (⌘⇧L), with a tick by the one showing, next to the text
  size commands, through a `CommandGroup`.
- Because `@AppStorage` reads the standard defaults, which include the
  argument domain, launching with `-interface world` or `-interface
  minimal` (an Xcode scheme argument) opens that interface without touching
  the setting. That is the launch mode, at no cost.

### Which one opens

The person asked: "Open in minimal and remember the choice across
launches." So:

- **A new install opens in the Minimal interface.** `Interface`'s default
  in `@AppStorage("interface")` is `.minimal`. `@AppStorage` doesn't write
  its default down, so with nothing stored the app simply opens in Minimal.
- **Whatever you pick is remembered.** Choosing in Settings or the Mac's
  View menu writes `"world"` or `"minimal"` to the standard defaults, which
  last across launches and updates, so the app opens where you left it
  until you choose again.
- **Someone updating from a version without the setting opens in the
  Minimal interface too.** They have never picked, so nothing is stored,
  and they are treated like a new install. That is what the person asked
  for, and telling an updater apart from a new install would need a marker
  written by the old version, which doesn't exist. The world is one tap
  away (Settings, or The Lot, ⌘⇧L, on a Mac), and from then on it is remembered. So
  that an updater can see where the lot went, the detail column's empty
  state ("Pick a character"), on a Mac and an iPad, has a **Show the Lot**
  button under it; on an iPhone, Settings is where to look. Nothing pops
  up or nags.
- **Each device remembers its own choice.** The standard defaults are kept
  on each device and aren't synced, so an iPhone can open in Minimal while
  the Mac opens the world. Syncing through iCloud's key-value store wasn't
  asked for, and would mean a Mac's choice changing the phone's under you;
  it can come later if it's missed.
- **A launch argument wins without being saved**: `-interface world` opens
  the world for that launch only, through the argument domain, and the
  stored choice is untouched.

Why this one:

- It is the smallest change: one app, one target, one connection, nothing
  new to sign or register. The new code is in modules the app links, not in
  a second app.
- The world costs nothing while it isn't shown. `World` is only made in
  `WorldView`'s `RealityView`, and `RootView` only makes `WorldView` while
  the world is chosen, so the Minimal interface never builds the lot.
  Registering the components and systems in `ALifeApp.init` is a handful of
  cheap calls and can stay.
- Switching keeps the connection, so the conversations don't load again.
- No separate, lighter target is planned. Because Minimal is a module that
  uses nothing from the world's files (see [Built from
  modules](#built-from-modules)), one could still be put together later
  without untangling anything, if it's ever wanted.

On switching: the world's `onDisappear` stops its scroll monitor already;
placing a building is cancelled (`Placing` lives in `WorldView`'s state and
goes with it); the `Narrator`, now in `AppModel`, carries on, but a voice
conversation ends, since the world doesn't have the talk bar.

## Untangling the shared parts

Today `WorldView` is the app's hub as well as the lot's view. Several things
that have nothing to do with the world live in it or in `AgentPanel.swift`,
and the Minimal interface needs them. They move out first, with no change
to how the world behaves, and each goes to the module that [Built from
modules](#built-from-modules) gives it: plain state and logic into
`ALifeClient`, shared views into `ALifeSharedUI`, and only what touches the
app's own objects (`AppRouter`, notifications) stays in the app.

### Owned by `WorldView`, needed by both

| What | Where now | Where it goes |
|---|---|---|
| Who you're talking to (`selectedID`) | `@State` in `WorldView` | An `@Observable` `AppModel` in a new `ALifeKit/Sources/ALifeClient/AppModel.swift`, with no SwiftUI, made in `ALifeApp` and put in the environment. Tested on Linux with the other `ALifeClient` tests. |
| Following a tapped notification and an intent's opening (`followTappedNotification()`, `followOpening()`, waiting up to ten seconds for the character) | `WorldView` | The app, since `AppRouter` is the app's: a `.task` in a small `ALife/RouterFollowing.swift` modifier, on the `WindowGroup`'s content in phase 1 and on `RootView` from phase 3, that waits for the character and calls `AppModel.select(_:)`, so it works whichever interface shows. The waiting itself (up to ten seconds for a character to turn up) is `AppModel.select(waitingFor:)`, so it is tested. |
| Clearing a character's missed call and its delivered notifications when you open it | `WorldView.onChange(of: selectedID)` | `AppModel.select(_:)`, which clears the missed call with the `Narrator` and the notifications through the `NotificationClearing` it was given (UserNotifications in the app on iOS; nothing on a Mac, in tests or in previews). |
| The `Narrator` and its `HeardRepliesStoring` | `@State` in `WorldView`, made in `keepEarshot()` | `AppModel` owns it; the world still feeds it earshot from `World.residentsInEarshot()`, and the Minimal interface from who you're talking to. `speakers` moves with it. |
| Loading the voices for the server (`voices.load(from:)`) | `WorldView` | `RootView` in the app, so both interfaces speak. |
| `onAppIntentExecution(OpenAgentIntent.self)` | `WorldView` | `RootView` in the app (with `RouterFollowing` in phase 1). |

A note on "nobody picked": in the world, `nil` means the first character
(`session(selectedBy:)`). In a split view on an iPhone, `nil` has to mean
"show the list". `AppModel.selectedID` keeps `nil` as "nobody", and the
world goes on reading it through `session(selectedBy:)`, so it still falls
back to the first.

### In `AgentPanel.swift`, needed by both

| What | Where it goes |
|---|---|
| `ConversationView`, `ConversationHistory`, `MessageRow`, `ToolUseRow`, `ApprovalRow`, `ApprovalButtons`, `ShownStep`, `StepDetailView`, `StepInput`, `ModelMenu`, `AutoApproveToggle`, and the call bars (`IncomingCallBar`, `OngoingCallBar`, `DeclineButton`) | `ALifeAppleKit/Sources/ALifeSharedUI/Conversation.swift` (and a file or two beside it, by what they draw), `public` where the interfaces use them. `ConversationHistory` takes how tall it may grow (300 in the panel, unlimited in the detail column). What only the world adds (the suggestion pictures and Choose where to build, which need `Placing`, `KindPicture` and the lot) comes in through `ConversationView`'s `accessory` slot, which `AgentPanel` fills and Minimal leaves empty; hanging up a call on send reads the optional `narrator` environment value, which moves to `ALifeSharedUI` with `shirts`. With them go what the conversation draws with: `Uploads.swift`, `TextSize.swift`'s `scaledFont` and `textScale`, and `UsageRing` (and `UsagePanel` with it, being plain SwiftUI); and `EventLogView`, which both interfaces show. |
| `AgentSession.isOnTheJob`, `statusText`, `statusSymbol`; `ServerConnection.session(selectedBy:)`, `sessionsByName` | Moved into `ALifeClient` (`AgentSession+Status.swift`, `ServerConnection` itself), so they can be tested, with a new `isPausedByUsageLimit` (`stopReason == .usageLimit`, not terminated) beside them, and "Paused for the usage limit" in `statusText` for a paused character without a `resumesAt`. Only `statusColor`, which is a SwiftUI `Color`, goes to `ALifeSharedUI` instead; it stays `.secondary` for a paused character. |
| Working, Idle and who's waiting | A new, plain `Cast` in `ALifeClient`: the sessions split into `working` and `idle` by `hasJobUnderWay` (running, stopped to ask whatever auto approve says, or paused by the usage limit), each in the `sessionsByName` order (alphabetical, then slot), and `waiting`, those of either waiting for your answer, in the same order, never those only paused by the usage limit. Its order depends only on names and slots, never on status, so [rows stay put](#rows-stay-put). The Minimal sidebar, the Waiting for you button and sheet, "who's waiting?", "who's working?" and, if wanted, the world's status pill read it. |

### In `World.swift`, needed by both

`PlatformColor` and `World.shirt(hex:slot:)` (with its spare shirts) are in
`World.swift`, and `EventLogView` and the panels reach them through the
`shirts` environment value that `WorldView` fills from the lot. They move
to `ALifeAppleKit/Sources/ALifeSharedUI/Shirts.swift`, as
`PlatformColor.shirt(hex:slot:)`, which `World` calls; and the Minimal
interface fills `shirts` itself from `session.color` and the slot, so a
character's dot is the same colour in both.

Nothing needs to move into `ALifeAPI`, and nothing in `ALifeClient` needs
to change its behaviour. `AgentSession` gains a `HelperRoster` beside what
it keeps now (see [Helpers](#helpers)), which adds to it without changing
anything it already does. The world-only planning types in `ALifeClient`
(`OfficePlan`, `HangoutPlan`, `Commute`, `Visit`, `DayClock`, `HorizonPlan`,
`Clouds`, `ShootingStars`) simply aren't used by the Minimal interface;
moving them into a module of their own is in [Later, if it's
wanted](#later-if-its-wanted).

`ALifeSharedUI` imports `ALifeClient` and Apple's UI frameworks only, so `AgentPanel`,
`WorldView` and `MinimalRootView` all build on it, and it on none of them.

## Drawing only what changed

The person asked: "Ui should be efficient, only rerender parts which have
effectively changed and are on screen." So this is a rule for every view in
the Minimal interface, and phase 1 gets the shared model ready for it.

### How the state behaves today

Checked against `b222eec`:

- **The Observation framework already, one object per character.**
  `ServerConnection`, `AgentSession`, `EventLog` and `Narrator` are
  `@Observable` classes, not `ObservableObject`s with `@Published`. Each
  character is its own `AgentSession`, and the connection keeps the same
  object for it across reconnects (`adopt(_:)`). So a view that reads only
  one character's session already isn't touched by another's events. That
  is a good start, and nothing here goes back on it.
- **But each session is one observed value.** `AgentSession` keeps
  everything in a single stored `state: SessionState`, and `name`,
  `status`, `activity`, `conversation`, `pendingApprovals`, `subagents`,
  `context` and the rest are computed from it. Observation tracks stored
  properties, so reading *any* of them is reading `state`, and every event
  (`state.apply(envelope)`, which also moves `lastSeq` on every event, so
  the value always differs) invalidates every view that reads *anything* of
  that character. A `contextChanged` after each step of Claude Code would
  redraw its row; a status change would redraw its whole conversation.
- **Whatever sorts the characters reads all of them.** `sessionsByName`
  (and `Cast`, as planned so far) reads each session's `name`, that is, its
  `state`, so the view that computes it, the sidebar's list, would run its
  body again on every event of every character: the whole list for one
  character's tool call.
- **The conversation redraws as a whole.** `ConversationHistory` does use a
  `LazyVStack` with ids (`entry.id`), so only rows on screen are made. But
  its body reads `session.conversation` (so `state`), and its
  `requestedRow` searches the whole conversation in the body, so it runs on
  every event of its character, status and context included. `ApprovalRow`
  and `UploadRow` are handed the `AgentSession` and read it, so each of them
  is invalidated by every event too, not only by a change to their own
  entry.
- **Some values are set when nothing changed.** The `@Observable` macro's
  setters notify on every assignment, equal or not. The connection already
  guards most of its own (`if usage != initial.usage`, `models`, `lot`,
  `catchUp(to:)`'s `if state != snapshot`), but not all: `adopt(_:)` sets
  `sessions` on every reconnect even when it's the same characters;
  `perform` sets `lastError = nil` after every successful call; and
  `send` and `respond` set `isCatchingUp = false` and `finishedWhileAway =
  []` each time.
- **Derived values are computed from whole arrays.** The log button's
  badge reads `log.unseenWhileAway`, which filters every entry, so every
  logged event redraws the toolbar. `Narrator.calls` is one array, so a call
  from one character redraws every row that shows call badges.
- **No text streams in.** There are no partial messages on the wire: a
  reply arrives whole in one `message` event. The busiest events are
  `activityChanged`, `toolUsed` and `contextChanged` while a character
  works, a few a second at most per character. The really busy things are
  new and in the app: the talk bar's level meter and the words heard as you
  speak (phase 7b).

### What it means for the Minimal interface

Left as it is, the Minimal interface would redraw the whole sidebar on
every event of every character, and the whole open conversation on every
event of its character. Each measure below takes one of those away.

**In the model (`ALifeClient`), in phase 1:**

- **One observed property per thing a view shows.** `AgentSession` keeps
  `state` as the truth, but `@ObservationIgnored`, and copies each part
  views read into a stored property of its own (`name`, `color`, `status`,
  `stopReason`, `resumesAt`, `activity`, `conversation`, `approvals`,
  `autoApprove`, `subagents`, `context`, `model`, `fileModel`, and the
  derived `isWaitingForYou`, `hasJobUnderWay` and `isPausedByUsageLimit`)
  after each `apply` and `catchUp`, **only when it differs** (`if new !=
  old`). The public names stay as they are, so the world doesn't change.
  A `contextChanged` then touches only `context`, a `toolUsed` only
  `conversation`, and a status change only the status and what is derived
  from it.
- **Set only when it changes**, everywhere the Minimal interface reads:
  `sessions` in `adopt(_:)` only when the ids or objects differ;
  `lastError`, `isCatchingUp` and `finishedWhileAway` only when different.
  A small `setIfChanged` helper keeps that tidy.
- **`Cast` kept, not computed in a view.** The connection keeps an
  `@Observable` `Cast` with stored `working`, `idle` and `waiting`, each a
  list of session ids, and `waitingCount`. It is worked out again after
  each `apply` (cheap: a handful of characters), and each list is only
  assigned when it differs. It sorts by `name` and slot, and sections by
  `hasJobUnderWay`, all of which change rarely, so the sections are
  invalidated only when someone starts or finishes work, starts or stops
  waiting, or joins or leaves: exactly when the list has something new to
  show. `sessionsByName` is kept the same way, for the world's picker.
- **`HelperRoster` observable on its own**, owned by `AgentSession`: its
  list of helper ids only grows, and each helper's out or back is its own
  small observed value, so a helper coming back redraws its row in the
  Helpers sheet and nothing else.
- **Counts kept, not filtered in the body**: the log keeps
  `unseenWhileAwayCount`, set when an entry is added or seen; the `Narrator`
  keeps a call state per character (`callState(for:)` backed by an
  `@Observable` entry per id) so one character's call redraws its row only.

**In the views (`ALifeMinimal`, and the shared ones in `ALifeSharedUI`), from phase 3:**

- **Lazy, stable lists.** The sidebar is a `List` with `ForEach(cast.working,
  id: \.self)` and `ForEach(cast.idle, id: \.self)`, identified by the
  session's id from the server, never by its position or index, so a row
  keeps its identity (and its selection and swipe state) when it moves
  between sections. No `AnyView`, and no `.id(_:)` that changes, both of
  which make SwiftUI throw a row away and make it again. `List` only makes
  the rows on screen.
- **A row looks up its own session and reads only what it shows.** A
  `MinimalCharacterRow(id:)` view finds its `AgentSession` and reads its `name`,
  `color`, `statusText` (from `status`, `activity`, `stopReason` and
  `resumesAt`), `isWaitingForYou`, `isPausedByUsageLimit`, the helpers
  out and its call state; never `conversation` or `context`. The list's own
  body reads only `cast`, so it runs again only when a section changes.
- **The conversation reads its entries, and each row its own.**
  `ConversationHistory` keeps its `LazyVStack`, but takes the ids of the
  entries from `conversation`, and each row is handed its entry as a
  value (and only the session's id and actions, not the `AgentSession`
  to read from), with the rows `Equatable` (`.equatable()`), so a new entry
  at the bottom makes one new row and leaves the others as they are. An
  approval being answered changes only its own entry, so only its row
  redraws. `requestedRow` moves out of the body into an `onChange` of the
  router's reply. The toolbar and subtitle read `status`, `activity`,
  `context` and `model` in views of their own, so a context change redraws
  the subtitle, not the history.
- **The newest message on its own.** Messages arrive whole today, so there
  is nothing to stream. If partial replies ever come over the wire, the
  one being written goes in a small observed value of its own, read only
  by the last row, and is brought up to date at most ten times a second,
  so the earlier messages never redraw while it grows.
- **Busy things kept small and slowed down.** The talk bar's level meter
  reads its own little `@Observable` level, at most 20 times a second, and
  nothing else reads it; the words heard as you speak are passed on at most
  ten times a second. `VoiceConversation`'s state (listening, speaking…)
  changes only a few times a turn.
- **Time only where it's shown.** "Back at 15:01" is a fixed time, so it
  is plain text and needs no timer. "Out for 4 min" in the Helpers sheet,
  and the usage row's "resets in 2h 14m", each sit in a
  `TimelineView(.everyMinute)` around that one label, as `UsagePanel`
  already does, never around a list or a whole sheet.
- **Sheets watch their own data.** Waiting for you reads `cast.waiting` and,
  per row, that character's `approvals`; Helpers reads that character's
  `HelperRoster`; neither reads the list or the conversation. Their
  presentation state lives in `AppModel` as small values (the id whose
  helpers are open, whether Waiting for you is open), so opening one
  doesn't redraw the list behind it.
- **Animations scoped.** The list animates only a change of section, with
  `.animation(_:value: cast.working)` and `cast.idle`, not with an
  animation on everything, so a status line changing doesn't animate the
  list.
- **The world isn't there.** With the Minimal interface chosen, `RootView`
  doesn't make `WorldView`, so no `RealityView`, no `World`, no systems
  running and no `server.lot` read; the components and systems registered
  in `ALifeApp.init` do nothing until there is a scene.
- **`AppModel` split by what changes.** Selection and what's presented are
  separate stored properties, and the voice conversation is an object of
  its own beside it, so selecting a character redraws the old and new rows
  and the detail, not the toolbar or the sheets.

### How it's checked

- **Tests in `ALifeKit`** (`ObservationTests`, phase 1), which run on macOS
  and Linux: a small helper runs `withObservationTracking` around reading
  one property, applies an event, and says whether it was told of a
  change. They pin that a `contextChanged` doesn't notify readers of
  `status`, `name` or `conversation`; an `activityChanged` doesn't notify
  `conversation`; a `message` doesn't notify `status`; the same
  `statusChanged` again, or a snapshot equal to what's there, notifies
  nothing; `cast.working` isn't notified by a tool call, a context change,
  starting to wait or the usage limit, and is by starting and finishing
  work; `cast.waitingCount` only when it changes; `sessions` isn't notified
  by a reconnect with the same characters; `lastError` isn't notified by a
  second successful call; and a helper coming back notifies only its own
  out or back.
- **In a debug build**, `let _ = Self._printChanges()` at the top of the
  row, list, conversation and sheet bodies, behind a launch argument
  (`-printViewChanges YES`), says in the console why each one ran. With
  the dummy backend and several characters working, a row should only print
  when its own character changes, and the list only when someone starts or
  finishes.
- **With Instruments' SwiftUI template** on a device and on a Mac, by hand:
  view body counts and the "cause and effect" graph while two characters
  work, while a voice conversation listens, and with the Helpers sheet open,
  looking for bodies run once per event across all rows, and for long
  frames. Done in phase 3 for the list, phase 4 for the conversation and
  phase 7b for the talk bar, and written down in the pull request.

## Platforms

- **iPhone**: the split view collapses into a stack: the list, then the
  conversation pushed over it. Swipe actions on rows. The message field
  sits over the keyboard through the safe area inset. Waiting for you and
  Helpers open as sheets with medium and large detents.
- **iPad**: sidebar and detail side by side; in slide over and narrow split
  screen, collapsed as on an iPhone.
- **Mac**: sidebar and detail, with `navigationSubtitle`, a context menu on
  each row, ⌘. to stop the character you're talking to, Return to send,
  the View menu's interface item, Waiting for you as a popover (⌘⇧A),
  Helpers as a popover (⌘⇧H), and Settings in its own window (⌘,) in
  the Minimal interface. The window keeps its `defaultSize`; the minimal
  interface is happy much smaller.
- **Notifications** are iPhone and iPad only, as now; nothing changes in
  `AppDelegate` beyond the router being followed from `RootView`.
- **Accessibility**: standard rows read well with VoiceOver for free; each
  row's label is the name, its value the status, as the picker's are today.
- **Voice** on each platform, and its accessibility, are in
  [Talking to the characters](#talking-to-the-characters).

## How it gets built, step by step

Each phase is one small pull request that leaves the app working and
building on CI, and keeps to [the rules](#the-rules): each says which
modules it adds to and which it creates, and none adds an import the
diagram doesn't allow. The hardware here is too weak to build the app, so
each step relies on the Build workflow (iOS Simulator and macOS) and the
package tests in CI, and on the person trying it on a device.

1. **Lift the app's state out of `WorldView`, into `ALifeClient`.** Only
   `ALifeKit` and the app change. Add `AppModel` in `ALifeClient`
   (selection, waiting for a character to turn up, the `Narrator`,
   clearing missed calls, and `NotificationClearing` for the
   notifications), made in `ALifeApp` with the app's `NotificationClearing`
   and put in the environment; following `AppRouter` goes in the app's
   `RouterFollowing`. Move `isOnTheJob`, `statusText`, `statusSymbol`,
   `session(selectedBy:)` and `sessionsByName` into `ALifeClient`, and add
   `isPausedByUsageLimit` and `Cast` with its Working, Idle and waiting,
   `hasJobUnderWay` (paused by the usage limit included) and the stable
   alphabetical order, with tests. Add `HelperRoster`, fed by
   `AgentSession`, with its order and its `start`, with tests. Make the
   model [draw only what changed](#drawing-only-what-changed):
   `AgentSession`'s state copied into one observed property each, set only
   when it differs; `Cast` and `sessionsByName` kept by the connection
   rather than computed in views; `sessions`, `lastError`, `isCatchingUp`
   and `finishedWhileAway` set only when they change; the log's
   `unseenWhileAwayCount` and the `Narrator`'s call state per character;
   with `ObservationTests` and `AppModelTests`. Add `ALifeFakes` to
   `ALifeKit`, with the sample characters and the recording speech engine,
   and have the new tests use it. `WorldView` reads all of it from the
   environment. No visible change, though the world redraws less too.
2. **`ALifeAppleKit` and `ALifeSharedUI`.** Create the package beside
   `ALifeKit` with its one module, `ALifeSharedUI`, and add it to the Xcode
   project as a local package. Move into it the conversation out of
   `AgentPanel.swift`, the call bars, `StepDetailView`, `ModelMenu`,
   `AutoApproveToggle`, `Uploads.swift`, `EventLogView`, `UsageRing` and
   `UsagePanel`, the text size, `PlatformColor` and the shirts (out of
   `World.swift`), `statusColor`, and the `narrator` and `shirts`
   environment values, with the height limit as a parameter and the
   world's extras through `ConversationView`'s `accessory` slot. Add the
   build of `ALifeAppleKit` with `--explicit-target-dependency-import-check
   error` and `scripts/check-module-boundaries.sh` to CI. No visible
   change.
3. **`ALifeMinimal`, the switch and an empty Minimal interface.** Add the
   `ALifeMinimal` module to `ALifeAppleKit`. In the app: `Interface`, with
   `.minimal` as its default, `RootView` making only the interface chosen
   and setting the environment actions, the Settings section, the Mac's
   Interface menu, and `RouterFollowing` moved onto `RootView`. In
   `ALifeMinimal`: `MinimalRootView` with Show the Lot in the empty detail
   (shown only when `RootView` sets the action), `MinimalSidebar` with the
   Working and Idle sections in their stable order, `MinimalCharacterRow`
   with the orange marker in place on a waiting row and the `.secondary`
   hourglass and "Back at 15:01" in place on a paused row, the move between
   sections animated and nothing else, the empty states, and a detail that
   only says who you picked; each with `#Preview`s from `ALifeFakes`. The
   list is built from `cast`'s ids, its rows read only what they show, and
   it is checked with `_printChanges()` and Instruments. Following
   notifications and intents selects in the sidebar.
4. **The conversation in the detail column**, in `ALifeMinimal`:
   `MinimalConversationDetail` with the shared conversation at full height
   and no accessory, `MinimalConversationToolbar` with Stop and More
   (model, auto approve, start over), `MinimalConversationSubtitle`, and
   files. Nothing extra for the Builder and the Conservationist. The
   history's rows (in `ALifeSharedUI`) handed their entry as a value and
   `Equatable`, and checked the same way as the list.
5. **Around it**, in `ALifeMinimal` unless said: `MinimalUsageRow`, the log
   button with its badge, the connection's state, row swipe actions and
   context menus, ⌘. on a Mac, and Settings as its own window there
   (the app's, through the environment action). **Waiting for you**:
   `WaitingForYouButton` with its badge, `WaitingForYouList` in the
   popover on a Mac and an iPad with ⌘⇧A and the View menu item (the app's
   `CommandGroup`, which sets `AppModel`'s presentation state), the sheet
   with detents on an iPhone, a tap selecting the character and scrolling
   to its request, and the empty state that closes itself. **Helpers**:
   `HelpersButton` as the row's count and the toolbar item (in More on an
   iPhone), the row's context menu item, ⌘⇧H and its View menu item,
   `HelperPicker` and `HelperPage` in a `NavigationStack`, straight to the
   one helper by `HelperRoster.start`, Show in the conversation, and the
   popover and sheet. Each sheet reads only its own data, "Out for 4 min"
   and the usage row's countdown each have a `TimelineView` of their own,
   and each view has its previews.
6. **Replies spoken, and calls, in the Minimal interface.** `Voices.load`
   moves to `RootView`; `AppModel` feeds the `Narrator` its earshot in the
   Minimal interface; Read the open conversation aloud in Settings; the call
   and missed call badges on rows and the call bars in the conversation's
   toolbar, from `ALifeSharedUI`. No microphone yet, and no new module.
   This is the speaking half on its own, small enough to try on a device
   before the listening.
7. **Talking to the characters.** In two pull requests:
   - **7a, `ALifeVoice` in `ALifeKit`, with tests**: create the module,
     with `VoiceCommand` (with "who's waiting?" reading `Cast.waiting`,
     "who's working?" reading `Cast.working`, paused characters as "paused
     until 15:01", and "what are your helpers doing?" reading the
     `HelperRoster`), `EndOfUtterance`, `SpeechListening`,
     `VoiceModelStatus` and `VoiceConversation`; in `ALifeClient`,
     `Narrator.cutOff(_:)`, `SpokenText.request(_:)` and the `AgentMatcher`
     overload; in `ALifeFakes`, the scripted `SpeechListening` and the test
     clock. Nothing in the app uses them yet, and it all runs on Linux.
   - **7b, `ALifeAudio` and the talk bar**: create `ALifeAudio` in
     `ALifeAppleKit`, move `Voices` into it with the `xn-ptts` dependency,
     and add `SpeechInput` with SpeechAnalyzer and the listening audio
     session; in `ALifeMinimal`, `TalkBar`, `TalkLevelMeter`, the Talk
     buttons, requests and calls by voice, and barge-in, against
     `ALifeVoice`'s protocols only, with previews from the scripted
     listener; in the app, `VoiceConversation` made in `ALifeApp` with
     `Voices` and `SpeechInput`, the usage descriptions, the audio
     background mode and Audio Input on the Mac, the Listening section in
     Settings, and `TalkToAgentIntent` with its phrases. The level meter
     and the words heard each in a small observed value of their own,
     slowed to 20 and 10 updates a second, and the talk bar checked in
     Instruments.
8. **Documentation**: the modules, their diagram and their rules in
   `docs/architecture.md`, with its files table saying which module (or the
   app) each file is in; the README's files table and its description of
   the repository, with `ALifeAppleKit` and the two new `ALifeKit`
   modules; a section in `docs/using-the-app.md` on Minimal and the lot,
   which one opens and how to switch, Waiting for you, Helpers and how to
   talk to a character; and `TalkToAgentIntent` in `docs/siri.md`.

Helpers' updates ([Updates, later](#updates-later)) come after, as their
own step, since they change the wire format, the server and `ALifeClient`
together, with tests on both sides. Nothing in [Later, if it's
wanted](#later-if-its-wanted) is planned; there is no lighter target to
come (see [Decisions](#decisions), 8).

## Testing

- **ALifeKit**: tests for `Cast`: who lands in Working and Idle (running,
  waiting for you and paused by the usage limit are Working, the last with
  and without a `resumesAt`; done, stopped, never started, a stop reason
  this version doesn't know and a terminated session are Idle); that
  **running into the usage limit and the limit resetting don't change the
  section or the order** (a running character going to `.idle` with
  `.usageLimit`, and back to `.running`, keeps the same `working` in the
  same order), and that a paused character is never in `waiting`, also with
  auto approve off; that stopping or starting over a paused character, or
  its job ending with `.endTurn`, moves it to Idle in its alphabetical
  place; that a paused character sent a message stays put; and that
  `isPausedByUsageLimit` and `statusText` ("Back at 15:01", "Paused for the
  usage limit") read the state as above; alphabetical order within each
  section, with "Engineer" before "Engineer II" and the slot breaking a tie
  between equal names; that **a change in waiting state doesn't change the
  order** (the same sessions before and after one starts waiting, and after
  it is answered, give the same `working` in the same order, the waiting
  one in its alphabetical place, not first); that turning auto approve on
  while a character waits keeps it in Working and takes it out of
  `waiting`; that new messages, a new activity and helpers don't change
  either section; that starting and finishing work are the only things that
  move a character between sections, landing it in its alphabetical place;
  and that `waiting` is in the same order as the sections. Also tests for
  the moved `statusText` and `statusSymbol`, and for
  `session(selectedBy:)` and `sessionsByName`. These go in
  `ALifeKit/Tests/ALifeKitTests` as `CastTests` and alongside
  `ServerConnectionTests`, and run on macOS and Linux in CI, so they can't
  use SwiftUI.
- **ALifeKit, for helpers** (phase 1), as `HelperRosterTests`, feeding
  `AgentSession` envelopes as `SessionStateTests` and
  `ServerConnectionTests` do: helpers listed in the order sent off; a new
  one added at the end; **one coming back keeps its place** and turns back,
  and nothing else in the order changes; an `Agent` and an older `Task`
  call both count, and so does one whose entry became a request (by
  `toolUseID`); a `subagent.started` with no call in the conversation (a
  helper's helper, the dummy backend) is listed once, in the order seen,
  and kept after it is back; `tool.used` and `subagent.started` for the same
  id give one helper; times taken from the envelopes, and none after a
  snapshot; a snapshot giving the conversation's order then `subagents`'s;
  `conversation.started` emptying it; and the count out always equal to
  `subagents.count`. `start`: nothing for none; the helper for exactly one
  out, pushed over the picker when others are back and the root when it is
  the only one; the helper for none out and one back; the picker for two or
  more out, and for none out and two or more back. Also "what are your
  helpers doing?" in `VoiceCommandTests` (phase 7a), with none, one and
  several, out and back.
- **ALifeKit, for drawing only what changed** (phase 1), as
  `ObservationTests`: that an event, a snapshot or a call that leaves a
  value as it was tells nobody reading it, and one that changes it tells
  only those reading that value; the full list is in [How it's
  checked](#how-its-checked).
- **ALifeKit, for `AppModel`** (phase 1), as `AppModelTests`, with a fake
  `NotificationClearing` and the recording speech engine from `ALifeFakes`:
  `select(_:)` clears that character's missed call and asks for its
  notifications to be cleared, and nobody else's; `nil` stays "nobody";
  `select(waitingFor:)` selects a character that turns up within the time
  and gives up after it; and selecting doesn't notify readers of what's
  presented, nor the other way round.
- **ALifeKit, for voice** (phase 7a), in `ALifeVoice`, none of which needs
  a microphone or Apple's frameworks, so all of it runs on Linux too. The
  test target gains `ALifeVoice` and `ALifeFakes` as dependencies:
  - `VoiceCommandTests`: each command only when it is all that was said
    ("stop" is a command, "stop the tests failing" a message); "who's
    waiting?" reading `Cast.waiting` in its order, and nobody; "who's
    working?" saying "Ada is paused until 15:01" of a paused character;
    yes and no
    from the closed set only, and anything else asked again; "talk to",
    "switch to" and names; "over" and "send it" at the end sending and
    being left off; "cancel" and "scratch that".
  - `EndOfUtteranceTests`, with a test clock: the pause after settled words,
    the longer pause after "and" or "so", guesses not yet settled holding it
    open, and each pause setting.
  - `VoiceConversationTests`, with `ALifeFakes`' scripted `SpeechListening`
    and recording `SpeechEngine`, an `AppModel`, and a
    `ServerConnection` on `URLProtocol` stubs as `ServerConnectionTests`
    has: a turn sends with `via: .siri`; a reply is said in the character's
    voice and listening comes back; a request is asked, and yes and no reach
    `respond(to:allow:)`; barge-in cuts off and counts the rest as heard;
    "stop the Builder" asks first; moving to another character keeps what
    the first was saying for a call; a call is announced only at a pause,
    and taking and declining it reach the `Narrator`; running into the
    usage limit is said once, at a pause; the two-minute end, with a paused
    character not counting as working.
  - `AgentMatcherTests`: the new overload, and "the Builder agent", "talk to
    the engineer", and two close matches.
  - `NarratorTests`: `cutOff(_:)` stops the line and lets the speaker's
    waiting lines go without touching calls; earshot from the one you're
    talking to; and `SpokenText.request(_:)`'s length and wording.
- **By hand, on a device, for voice** (phase 6 and 7b), since none of it can
  run in CI: the permission prompts and refusing them; the speech model's
  first download; a whole conversation with the phone locked in a pocket,
  with AirPods and on the speaker; barge-in on each; a phone call and Siri
  interrupting; headphones out; a request answered by voice; a call taken and
  a missed call heard; "talk to" with names that sound alike; the Action
  button through `TalkToAgentIntent`; VoiceOver on; and on a Mac, ⌘T, Escape
  and the Audio Input entitlement in a signed build.
- **The app** has no tests of its own. Each phase is checked by CI's build
  for the iOS Simulator and macOS, and by hand against a server started
  with `ALIFE_BACKEND=dummy`, which costs nothing: switch both ways with a
  character mid-job; answer a request in each; send a file; tap a
  notification and run "Open the Builder" in each interface; check that a
  reply read in the Minimal interface doesn't ring as a missed call back in
  the world; and try it on an iPhone, an iPad and a Mac. For the list: with
  several characters at work, watch that rows only move when one starts or
  finishes, not when one asks, is answered, has auto approve turned on,
  gets a call, or runs into the usage limit and carries on after it (the
  dummy backend can't hit the limit, so that one is tried against a real
  character near the end of its window, or in `CastTests` only). For
  Waiting for you: the badge's count, the button disabled
  with nobody waiting, a tap opening the request, the popover and ⌘⇧A on a
  Mac, the sheet's detents on an iPhone, and answering from another device
  while it's open until it empties and closes. For Helpers, on the dummy
  backend: a character with `changes_things` in the agents file sends one
  helper ("Measure the north corner"), so its count opens straight to it;
  one without sends two ("Search the flower beds", "Check the hedges"), so
  it opens the picker; watch rows stay
  put as they come back, a second helper starting with the first's page
  open, Stop turning them all back, Start over emptying the sheet, ⌘⇧H and
  the popover on a Mac, and the detents on an iPhone. The dummy's helpers
  have no `Agent` call in the conversation, so Show in the conversation is
  tried against a real character. For drawing: `_printChanges()` and
  Instruments' SwiftUI template as in [How it's checked](#how-its-checked).
  For which one opens: a fresh install opens in Minimal; picking the lot
  and relaunching opens the lot; `-interface world` opens the lot once
  without changing the setting; and an install updated from `main` without
  ever picking opens in Minimal.
- **The module boundaries** (from phase 2), in CI on every pull request:
  `ALifeKit`'s Linux job (nothing for drawing or sound in it);
  `swift build --package-path ALifeAppleKit
  --explicit-target-dependency-import-check error` on macOS (no module
  importing a sibling it doesn't declare); and
  `scripts/check-module-boundaries.sh` (no RealityKit in `ALifeMinimal` or
  `ALifeSharedUI`, `ALifeMinimal` imported only by `RootView.swift`, and
  `ALifeFakes` only by tests and previews). A pull request that bends a
  rule fails before anyone reviews it.
- **Previews with fakes**: every view in `ALifeMinimal` and
  `ALifeSharedUI` has `#Preview`s built from `ALifeFakes` (see [Small
  views, composed](#small-views-composed)), with no server, no network and
  no microphone. They are compiled by every CI build of the app and of
  `ALifeAppleKit`, so a view that stops building with fakes, because it
  has started reaching past what it is handed, fails CI. Looking at them
  is by hand, in Xcode.
- The server isn't touched, so its tests aren't affected.

## Risks

- **Two interfaces to keep up.** Every new feature now asks "and in
  Minimal?". Sharing the conversation and the status code in their own
  modules (phases 1 and 2) keeps that small; the README's tables should say
  which module, or the app, a file belongs to.
- **More modules to look after.** A new package's worth of set-up (the
  `ALifeAppleKit` manifest, its local package reference in the Xcode
  project, CI's extra build and script) and `public` on everything the
  interfaces use from `ALifeSharedUI`. Phase 2 does the set-up once and
  without any visible change, so a mistake in it shows on its own; the
  project file is edited by hand here and checked by CI's build, since the
  app can't be built on this machine.
- **A boundary bent for convenience.** The quick fix (`ALifeMinimal`
  reaching for `Voices`, a world file importing `ALifeMinimal`, a singleton
  for something awkward to pass down) is always nearer than the right one.
  The package graph and the boundary script catch the imports; review
  catches the rest, guided by [the rules](#the-rules) and by whether the
  view still previews with fakes.
- **The lot gone after an update.** Someone who has only ever used the
  world opens Minimal after updating, since they never picked. That is
  what was asked for; Show the Lot in the empty detail, Settings and ⌘⇧L
  bring it back in one step, and it is remembered from then on.
- **Splitting `AgentSession`'s state** into one observed property each
  means each must be copied after every `apply` and `catchUp`, and one
  forgotten would leave a view showing an old value. The copies are made
  in one place, from `state`, and `ObservationTests` and the existing
  `SessionStateTests` and `ServerConnectionTests` cover them. Keep the
  public names, so the world reads them as before.
- **Speed bought with cleverness.** Equality checks, kept counts and
  per-id call state are more code to keep right than a computed property.
  Only add each where a body count shows it's needed; the measures above
  are the ones the code as it is calls for, not a licence for more.
- **Moving state out of `WorldView`** is the riskiest step, because the
  narrator, missed calls and notification following are subtle and the app
  has no tests. Keep phase 1 a pure move, and try calls, missed calls and a
  tapped notification on a device before going on.
- **`nil` meaning two things** (the first character on the lot, nobody in
  the list). Easy to get wrong in `AppModel`; see above.
- **A request out of sight.** With waiting characters kept in place, one
  far down a long Working section can be scrolled out of view. The Waiting
  for you button's badge, always in the toolbar, is what keeps it from
  being missed, along with notifications and, in a voice conversation, the
  chime.
- **Rows moving after all.** The stable order rests on `Cast` sorting only
  by name and slot, and on its sections coming from `hasJobUnderWay`, not
  `isWaitingForYou`. Reusing `isOnTheJob` would bring back the flash into
  Idle when auto approve is turned on mid-request, and would send a
  character to Idle and back when it runs into the usage limit and when
  the limit resets; `CastTests` pin all three.
  A `List` that animates every change of its data would also look like
  movement, so only a change of section is animated.
- **Paused for hours in Working.** A character paused by the usage limit
  can sit in Working for up to five hours while doing nothing, which could
  read as "busy". The hourglass and "Back at 15:01" say otherwise at a
  glance, and Stop is there if you'd rather it didn't carry on. The rule
  rests on the server's `.usageLimit` stop reason meaning "will carry on":
  if the server ever reported `.usageLimit` without arranging to carry on,
  the character would be stuck in Working until stopped, so that stays
  true in `ClaudeCharacter` (it ends with `.endTurn` whenever it can't).
- **The sheet closing under you.** Closing itself once empty could
  surprise someone about to tap a row that has just gone; it closes only
  after showing "Nobody's waiting for you", never while anyone is listed.
- **A thin Helpers sheet.** Without updates, a helper's page is a few words
  of its task, out or back, and maybe when: less than the person hoped for
  ("possibly its updates"). It says so plainly and points to the
  conversation, and [Updates, later](#updates-later) is ready if it isn't
  enough. "Back" can't say whether a helper finished, failed or was called
  back until then either.
- **Helpers moving after all.** The order is the order first seen, which
  holds while the app follows the stream. A reconnect builds it again from
  the conversation, then `subagents`, so a helper's helper (or a dummy
  helper) seen earlier can change place then, and one that went and came
  back while the app was away isn't listed. Rare, and only on a reconnect;
  `HelperRosterTests` pin the order in between.
- **The count opening a popover on a Mac** from inside a selectable sidebar
  row: the borderless button must not select the row, and the popover needs
  an anchor that stays put while the row's content changes. Tried in phase
  5; the toolbar item and ⌘⇧H work either way.
- **Missed calls** ringing for replies already read in the Minimal
  interface, if the `Narrator` isn't shared. Covered by phase 1.
- **The world's state is lost on switching**: the camera, where your
  character stood, a building being placed. Acceptable, and the same as a
  relaunch, but worth saying in Settings.
- **The Builder without Choose where to build**: blueprints drawn from
  another device still show up for the Builder, but you can't see or tear
  them up in the Minimal interface.
- **The lot out of sight.** What the Builder and the Conservationist do
  shows only in their conversations, so you can't check at a glance what
  was built or where. That is the point of leaving the lot out; switching
  to the world shows it all.
- **Hearing itself.** On the speaker, the microphone can pick up the
  character's voice, since Phonon plays through its own engine and echo
  cancellation may not reach it. Half duplex on the speaker, and barge-in
  only with headphones, keep it safe; phase 7b tries voice processing on a
  device before anything more.
- **The audio session tug of war.** `Voices.freshPlayer()` sets the session
  to `.playback` before every line, which would turn the microphone off
  mid-conversation; RealityKit sets up sound of its own in the world. The
  listening mode in `Voices` must own the category while a voice
  conversation is on, and every interruption and route change needs trying
  on a device.
- **Misheard yeses.** Allowing a tool call by voice is a real action, said
  aloud, maybe in a noisy room or with the phone locked. The closed set of
  answers, asking again on anything else, saying back what was decided, and
  the conversation having been started by you while the device was unlocked
  keep it in check; if it still worries, approving by voice can be a setting
  of its own, or only while the device is unlocked.
- **Misheard messages.** A message is sent after a pause, not a tap. The
  moment to take it back, "over" and "send it", the pause setting, and the
  server's misheard note (`MessageOrigin.siri`) soften it; what was sent is
  always in the conversation to check.
- **Speech models.** SpeechAnalyzer's model for the language may need
  fetching, may not be there for every language or device, and its own
  permission needs are to be confirmed. `DictationTranscriber` and, at worst,
  `SFSpeechRecognizer` on the device are behind the same protocol.
- **Battery and privacy.** The microphone stays on for a whole voice
  conversation, also locked. It ends by itself after two minutes of quiet,
  only starts when you ask, shows the system's microphone indicator, and
  nothing heard leaves the device but the messages you send.
- **No tests for the app.** The voice loop's decisions are in
  `ALifeClient` and tested, but the microphone, the audio session and
  SpeechAnalyzer can only be tried by hand, on a device; the hardware here
  can't build the app at all.

## Decisions

1. **Voices in the Minimal interface: yes, and two-way.** Asked whether to
   keep voices, the person said: "yes! I want to be able to communicate with
   the agents using only audio and voice input via speech recognition." So
   voice is a must-have of the Minimal interface, not a later extra: talking
   by speech recognition, replies spoken back in the characters' voices,
   requests, stopping and calls all by voice, hands-free and eyes-free. It is
   designed in [Talking to the characters](#talking-to-the-characters) and
   built in phases 6 and 7.
2. **Waiting for you: in place, and a sheet to gather them.** Asked whether
   waiting characters should come first or have a section of their own, the
   person said: "Please keep them where they are in working but add a sheet
   that can be brought up to show the waiting agents. I don't want movement
   in the list when it's not about starting/finishing something." So a
   waiting character keeps its place in Working, marked in orange; rows
   move only when work starts or finishes, alphabetical within each
   section; and a Waiting for you button with a count opens a sheet (a
   popover on a Mac) of everyone waiting. See [Rows stay
   put](#rows-stay-put) and [Waiting for you](#waiting-for-you); built in
   phases 1, 3 and 5, and "who's waiting?" in 7a.
3. **Paused by the usage limit: in Working, marked in place.** Asked
   whether a character waiting for the usage limit to reset should be Idle
   or in a Paused section of its own, the person said: "They should stay in
   their working section, marked as waiting for usage limits." So a
   character that runs into the limit mid-job stays in Working, in its
   alphabetical place, with a `.secondary` hourglass and "Back at 15:01";
   running into the limit and the limit resetting never move its row; it
   isn't in Waiting for you or its count; and by voice it is "paused until
   15:01". The server's `.usageLimit` stop reason already says the job
   carries on, so no wire format change is needed. See [Paused by the usage
   limit](#paused-by-the-usage-limit); built in phases 1 and 3, and by
   voice in 7a.
4. **The lot: left out entirely.** Asked whether a plain, read-only list of
   what's on the lot ("The Lot: Restaurant, 12 roses, 3 unicorns…") would
   be welcome, the person said: "Leave out the lot entirely." So the
   Minimal interface has no lot list, summary or counts, and no
   lot-related views of any kind: not even the Builder's and the
   Conservationist's suggestions as a menu of titles. The agents still work
   on the lot when you ask them in words, typed or spoken, and what they
   did is only in their conversations; the world shows the lot as before.
   See [The lot, out of sight](#the-lot-out-of-sight).
5. **Helpers: a count on the row, and a sheet to pick one.** Asked whether
   a count of helpers is enough or they should be listed under their
   character, the person said: "Please bring up a sheet to select a helper
   which then brings up the list of tasks of the helper and possibly its
   updates if we have that info. If there's only 1 helper, open the task
   sheet directly." So the row keeps its count and never lists helpers, so
   it doesn't grow or shift; the count, a Helpers toolbar item (in More on
   an iPhone) and ⌘⇧H open a Helpers sheet (a popover on a Mac and an
   iPad) listing the character's helpers in this conversation, out and back,
   in the order sent off; picking one pushes its page; with exactly one out,
   or none out and one back, it opens straight to that helper. Today a
   helper is one errand, a few words of what it was sent to do, out or back,
   and when if the app saw it; the server sends no updates, so the page
   says so and points to the conversation, and sending them is a later wire
   format change. See [Helpers](#helpers); built in phases 1 and 5, and
   "what are your helpers doing?" in 7a.

6. **Opens in the Minimal interface, and remembers.** Asked whether a new
   install should start in the world or the list, and whether each device
   should remember its own choice, the person said: "Open in minimal and
   remember the choice across launches. Ui should be efficient, only
   rerender parts which have effectively changed and are on screen." So
   `Interface` defaults to `.minimal`; what you pick is kept in the
   standard defaults and opens next time; an install updated without ever
   picking opens in Minimal too, as asked, with Show the Lot close at hand;
   each device remembers its own choice, with no iCloud syncing; and
   `-interface` still opens one for a launch without saving. See [Which one
   opens](#which-one-opens). And the Minimal interface draws only what has
   changed and is on screen, with phase 1 splitting `AgentSession`'s state
   so it can; see [Drawing only what changed](#drawing-only-what-changed).
   Built in phases 1 and 3, and checked in each phase after.

7. **It is called Minimal.** Asked whether to call it "Simple list",
   "Minimal" or "Focus", the person said: "Call it 'minimal'." So it is
   **Minimal** everywhere: the Settings picker (**Minimal** and **The
   Lot**), the Mac's View menu (**Minimal**, ⌘⇧M, and **The Lot**, ⌘⇧L),
   the stored setting and the launch argument (`"minimal"`), and the code
   (`Interface.minimal`, `MinimalRootView`, `MinimalSidebar`,
   `MinimalCharacterRow` and the other `Minimal` views, and the
   `ALifeMinimal` module). See [The problem](#the-problem) and [Small views,
   composed](#small-views-composed).
8. **One app, for now.** Asked whether a lighter, separate target without
   RealityKit and Phonon would be worth having later, the person said:
   "keep both in one app for now." So Minimal and the lot stay in the one
   `ALife` app target, switched by a setting, and no separate target is
   planned. The modules keep one possible without untangling (see [The test
   of it](#the-test-of-it)), but building it is not part of this plan.
   See [Switching between the two](#switching-between-the-two).
9. **Composability and modular design come first.** The person said:
   "keeping composability and modular design in mind is king." So the plan
   is built around modules with one job each and rules for which may import
   which: `ALifeKit` gains `ALifeVoice` and `ALifeFakes` and keeps
   everything plain and tested on Linux; a new `ALifeAppleKit` package
   holds `ALifeSharedUI`, `ALifeMinimal` and `ALifeAudio`; the app is a
   thin composition root that keeps the world for now; the world and
   `ALifeMinimal` never import each other; what a view needs is handed in
   through the environment, initialisers and protocols, never singletons;
   views are small and previewed with fakes; and CI checks the rules. See
   [Built from modules](#built-from-modules); set up in phases 1 and 2, and
   kept by every phase after.

## Open questions

None are left: the naming and the lighter target were settled as
[Decisions](#decisions) 7 and 8.
