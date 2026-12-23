# Plan: a*life in the car, with CarPlay

## The problem

a*life is a lot you look at: the office, the characters at their desks,
the sheep, the sky. None of that belongs on a car's screen. But the
characters carry on working while you drive, and a drive is just when you'd
like to hear that the Builder is done, send the Engineer on its next task,
or stop someone who has gone astray, without picking up your phone.

The person asked, in their words: "Make a plan to add support for CarPlay."

So this plan is about what a*life can sensibly be in a car, what Apple
lets it be, and the order to build it in. Nothing in it has been built or
compiled yet.

## What Apple allows

CarPlay isn't a second screen for any app. It is worth being clear about
this first, since it decides everything else.

- **Only some kinds of app get a CarPlay screen of their own**, and each
  needs an entitlement Apple grants on request: audio, communication
  (messaging and calling), driving tasks, EV charging, fuelling,
  navigation, parking, public safety and quick food ordering. A life sim
  isn't one of them. The list grows now and then, so check Apple's
  [CarPlay page](https://developer.apple.com/carplay/) and the *CarPlay
  Developer Guide* for the current one before asking.
- **Even then, the screen is made of Apple's templates** (`CPListTemplate`,
  `CPGridTemplate`, `CPInformationTemplate`, `CPTabBarTemplate` and a few
  more), with how many there are, how deep they stack and how many rows a
  list has limited by the category. No SwiftUI and no RealityKit: the lot
  itself can never be drawn in the car. Only navigation apps get a map
  they draw themselves.
- **Without any entitlement**, an app still reaches the car in three ways:
  - **Siri.** App Shortcuts and App Intents work through CarPlay's Siri as
    they do on the phone. Where there's no room for a card, Siri says the
    intent's dialog instead (the Siri plan already counts on this; see
    "What Siri says after sending" in [siri-agent-tasks.md](siri-agent-tasks.md)).
  - **Notifications**, read aloud. CarPlay doesn't show other apps'
    notifications, but Siri can announce them (Announce Notifications,
    with CarPlay turned on under it), and offer to reply. Communication
    notifications and time-sensitive ones are the ones it announces.
  - **Live Activities and widgets.** Since iOS 26, CarPlay shows the
    iPhone's Live Activities and widgets on its own screen, drawn by the
    system from the same widget code, with no entitlement. Check what
    Apple says about which widget families and how they are sized there
    when we come to it.

The app already needs iOS 26 (`IPHONEOS_DEPLOYMENT_TARGET = 26.0`), so
everything above is open to it. CarPlay is iPhone only: the iPad and the
Mac app aren't part of this plan.

## What there is now

- **The intents.** `ALifeShortcuts` offers four phrases, all with "in a
  life" at the end: send an agent on a task (`SendAgentOnTaskIntent`),
  check on a task (`CheckOnTaskIntent`), who's on the lot
  (`ListAgentsIntent`) and stop an agent (`StopAgentIntent`). Each says a
  full sentence as its dialog, and has a card (`IntentSnippets.swift`) as
  well. They reach the server through `IntentServices`: the address from
  `AppGroupServerURLStore`, the token from the shared keychain group, a
  five-second timeout, and `AgentDirectory`'s cache when the server can't
  be reached.
- **Every intent needs the device unlocked today**
  (`authenticationPolicy = .requiresLocalDeviceAuthentication`), since a
  character can run commands and the device holds the server's token. In
  a car the phone is usually locked in a pocket or a cradle, so this
  changes: the person has decided that all of a*life's intents run with
  the phone locked (see "Running while locked" and Phase 1).
- **Notifications.** The server pushes `finished` and `error`
  notifications (`PushNotifier`, `JobSummary`), and `AppDelegate` gives
  them Reply and Open actions (`alife.finished`, `alife.error`), both
  with `.authenticationRequired`. They are ordinary alerts, not
  communication notifications, so Siri may not announce them in the car.
- **The app's lifecycle.** A SwiftUI `App` (`ALifeApp`) with one
  `WindowGroup`, and an iOS-only `AppDelegate` attached through
  `@UIApplicationDelegateAdaptor`. The scene manifest is generated
  (`INFOPLIST_KEY_UIApplicationSceneManifest_Generation` for the iOS SDKs);
  `ALife-Info.plist` adds the spoken names, local networking and the
  keychain group, and has no `UIApplicationSceneManifest` of its own.
- **Entitlements.** `ALife.entitlements` (push, the App Group, the
  keychain group) is signed into `iphoneos` builds only
  (`CODE_SIGN_ENTITLEMENTS[sdk=iphoneos*]`); the Mac has
  `ALife-macOS.entitlements`. Simulator builds get neither.
- **The data a car screen would want** is all in `ALifeClient` already,
  with no UI in it: `AgentDirectory.roster()` and `LotAgent` (name,
  shirt colour, what it is for, "Free", "Working: Edit", "Waiting for
  you", "Waiting for the usage limit"), `ErrandStoring` with the tasks
  sent from this device, `ErrandProgress` and its `sentence(agent:task:time:)`
  and `firstSentences(of:)`, and `UsageWindow` with its
  `spokenCountdown(at:)`.
- **The server** needs nothing new for any of this. `GET /v1/agents` is
  small, and the pushes are already there.

## Running while locked

The person asked: "Please update the plan to remove the requirement that
the phone needs to be unlocked in order to make use of any of the
intents. Allow them always to trigger."

So every one of a*life's App Intents runs without the phone being
unlocked, in the car and everywhere else:

- **Each intent says so.** `authenticationPolicy` becomes `.alwaysAllowed`
  (`IntentAuthenticationPolicy`) on every intent that sets it now:

  | File | Intents |
  |---|---|
  | `ALife/TaskIntents.swift` | `CheckOnTaskIntent`, `WaitForTaskIntent`, `ListAgentsIntent`, `StopAgentIntent` |
  | `ALife/AgentIntents.swift` | `SendAgentOnTaskIntent`, `OpenAgentIntent` |

  The snippet intents in `ALife/IntentSnippets.swift` (`SentTaskSnippet`,
  `TaskStatusSnippet`, `LotSnippet`) set no policy and so are allowed
  already; leave them so. Write `.alwaysAllowed` out on the six above
  rather than dropping the line, so it reads as a decision, not a default.
- **None of them opens the app on the way.** The five that do the work
  (sending, checking, waiting, listing, stopping) already run in the
  background (`supportedModes = .background`, iOS 26's replacement for
  `openAppWhenRun = false`), and stay so: no `.foreground` mode, no
  `ForegroundContinuableIntent` hand-off, nothing that asks to bring the
  app forward, since that is what makes iOS ask for the unlock.
  `OpenAgentIntent` is the one whose job is opening the app (from "Open
  the Builder" and a card's Open button). It is allowed too, but showing
  the app on a locked phone is iOS's to gate, so it isn't one of the
  car's phrases and nothing in the car relies on it.
- **What they read is there while locked.** The intents run with the
  phone locked but after it has been unlocked once since starting up, so
  everything they need has to use a class that is open then:
  - The server's token, in the shared keychain group (`AccessToken.swift`
    in ALifeClient), is saved with
    `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, which is the
    "after first unlock" class and right as it is. `SecItemUpdate` only
    changes the token, not the class, so check that no token was ever
    saved with a stricter one (`WhenUnlocked`, `WhenPasscodeSet`); if so,
    set `kSecAttrAccessible` in the update too.
  - The server address and `AgentDirectory`'s cache in the App Group's
    `UserDefaults` (`SharedStores.swift`), and the tasks in `errands.json`
    in the App Group's container (`ErrandStore.swift`), use the system's
    default file protection, which is `completeUntilFirstUserAuthentication`
    since `ALife.entitlements` sets no `com.apple.developer.default-data-protection`.
    Keep it that way: don't add that key with `NSFileProtectionComplete`,
    and don't write any of these with `.completeFileProtection`. Saying
    `.completeFileProtectionUntilFirstUserAuthentication` in
    `FileErrandStore.add` would make it plain.
  - The same goes for anything new in this plan: the notification service
    extension (Phase 2) and the widgets (Phase 3) read the same keychain
    group and App Group.
- **The trade-off is accepted.** Anyone holding the locked phone, or
  sitting in the car, can ask Siri to send a character a task, which may
  run commands on the Mac, or to stop one. The person has chosen that over
  having to unlock the phone; it isn't an open question.

What doesn't change: the notification actions in `AppDelegate`
(`alife.finished`'s Reply and Open, `alife.error`'s Open) keep
`.authenticationRequired`. They aren't intents; in the car, replying goes
by voice through Phase 2's `INSendMessageIntent`, which, like the App
Intents, mustn't ask for the unlock.

## The recommendation

Go voice first, and don't build a CarPlay screen until Apple says yes to
one.

1. Phases 0 to 2 need no entitlement and give most of what a driver wants:
   ask, hear back, reply, stop. They also make Siri and the notifications
   better off the road.
2. Phase 3, the Live Activity and a widget on the CarPlay screen, comes
   for free once the Siri plan's Phase 4 (Live Activities) is built.
3. Phase 4, a template screen of a*life's own, is only worth doing if
   Apple grants the communication entitlement. Ask for it early, since
   the answer takes a while, but plan as if it might be no: a*life talks
   to AI agents, not to people, and Apple may not see that as messaging.

## The plan

### Phase 0: find out what already works

Before writing any code, drive the app's existing phrases through CarPlay,
in the Simulator's CarPlay window and in a real car (see Testing):

- "Who's on the lot in a life?", "How's the Builder getting on in a life?",
  "Give the Builder a task in a life", "Stop the Builder in a life".
- Does Siri say the dialog in full where it would show a card?
- Does "a life" still work as the app's name over the car's microphone?
  `CFBundleSpokenName` and `INAlternativeAppNames` are in
  `ALife-Info.plist` already.
- With Announce Notifications on for CarPlay, are today's `finished`
  notifications read out at all?

Write what was found into this plan, under "What was found", before
going on.

### Phase 1: Siri in the car

Small changes to the intents, all in the app:

- **Make them work while locked.** Every intent moves to
  `.alwaysAllowed`, as set out in "Running while locked": the four in
  `TaskIntents.swift` and the two in `AgentIntents.swift`. Then try all
  four phrases with the phone locked, through CarPlay and on the phone
  alone, and make sure none asks for the unlock: not for the intent, not
  for the token, not for the server address or the tasks.
- **Words for the ear.** In the car the dialog is all there is. Go through
  each intent's dialog for what reads badly aloud: `ListAgentsIntent`
  reads every character, which is long on a full lot, so say the busy ones
  and how many are free ("The Builder is working on an edit, the Engineer
  is waiting for you, and four others are free."). `CheckOnTaskIntent`
  already reads only the first sentences of a reply.
- **No new phrases** are needed: the four there are cover the drive. A
  fifth, "Read me the Builder's reply in a life", could come later if
  Check on a Task's few sentences aren't enough.

Where it goes: `TaskIntents.swift`, `AgentIntents.swift` (and
`ErrandStore.swift`, `AccessToken.swift` if the protection classes need
saying outright); the
sentence-making for the roster goes into ALifeClient (next to
`ErrandProgress.sentence`, say `AgentListing.spokenSummary`) so it can be
tested.

### Phase 2: hear when a character finishes, and answer

Make the server's `finished` and `error` notifications ones Siri announces
in the car, and lets you reply to by voice.

- **Communication notifications.** Add the Communication Notifications
  capability (`com.apple.developer.usernotifications.communication`, which
  Xcode adds without asking Apple) to `ALife.entitlements`. A Notification
  Service Extension (`ALifeNotificationService`, a new target, iOS only)
  gets each push, makes an `INSendMessageIntent` with the character as the
  sender (`INPerson` with its name, and its shirt colour as an `INImage`
  of a sheep), and updates the content with it, so the notification shows
  as from the Builder and Siri announces it as a message: "Builder says:
  worked on 'add a cafe' for 12 minutes, changed two files." The body is
  `JobSummary`'s line, as now; the reply never goes through Apple.
- **The server** sets `mutable-content: 1` on the pushes so the extension
  runs. That is the only server change in this plan: one line in
  `PushNotice`, a test in `PushTests` that it is there, and a word in the
  server's README under Push notifications.
- **Replying by voice.** After an announcement, Siri offers to reply. That
  arrives as an `INSendMessageIntent` to the app, which hands it to the
  same `ErrandSender` the Reply action uses (`AppDelegate.send(_:to:)`),
  `via` `.siri`, so it shows as "You, through Siri" in the conversation.
  Handle it in the app (`application(_:handlerFor:)` on `AppDelegate`,
  with `INSendMessageIntent` in the target's `IntentsSupported`), not in
  a separate Intents extension, unless Phase 0 shows the app isn't
  launched in the background for it.
- **Not while you're in the app** stays as it is
  (`AppDelegate.presentation(of:)`).
- **Mind the noise.** A busy lot finishes many jobs. The person may want
  only some characters announced; see the open questions.

The extension needs the App Group and the shared keychain group, as the
app has, and the `PushRoute` decoding that is in ALifeClient already. It
runs on a locked phone, as the intents do, and so reads only what is open
after first unlock. The voice reply mustn't ask for the unlock either.

### Phase 3: on the CarPlay screen, without an entitlement

When the Siri plan's Phase 4 brings `Activity<ErrandAttributes>` and the
`ALifeWidgets` extension, check them on the CarPlay screen:

- **The Live Activity** of a task you sent: the character, the task in
  eight words, what it is doing, and "Done" when it is. Keep it legible
  at CarPlay's size; any buttons run the same intents, allowed while
  locked, and none opens the app.
- **A widget**: who is on the lot and what each is doing, from
  `AgentDirectory`'s cache, in the families CarPlay shows.

Nothing CarPlay-only is planned here; it is the same code, looked at in
the car.

### Phase 4: a CarPlay screen of its own (only with the entitlement)

If Apple grants `com.apple.developer.carplay-communication` (or another
category that fits better by then):

**What it shows.** Two tabs in a `CPTabBarTemplate`, nothing more:

1. **The lot**: a `CPListTemplate`, one row per character, its name, its
   status line from `LotAgent.status`, and an image of a sheep in its
   shirt colour. Those waiting for you first, then those working, then
   the free ones. Tapping a row opens a `CPInformationTemplate`: what it
   is for (`about`), what it is doing, your latest task with it and how it
   is getting on (`ErrandProgress.sentence`), with actions **Ask** (starts
   Siri on `SendAgentOnTaskIntent` for that character, by voice, never a
   keyboard) and **Stop** (with a `CPAlertTemplate` to confirm, as
   `StopAgentIntent` asks first).
2. **Your tasks**: the tasks sent from this device (`ErrandStoring`),
   latest first, each with its eight-word summary and how it is getting on.
   Tapping one has Siri read the first sentences of its reply
   (`CheckOnTaskIntent`).

What it doesn't show: conversations, replies in full, files, approvals.
Allowing a request stays in the app, where you can read what the character
wants to run, as everywhere else.

When the server can't be reached, both tabs say so, with the time of the
last answer (`AgentListing.asOf`), as Siri does.

**Where it goes.**

| File | What it is |
|---|---|
| `ALife/CarPlay.swift` | `CarPlaySceneDelegate`, a `CPTemplateApplicationSceneDelegate`: makes the tab bar when the car connects, and lets go of it when it disconnects. All in `#if os(iOS)`, with `import CarPlay`. |
| `ALife/CarPlayTemplates.swift` | Turns a `CarBoard` into templates and updates them in place, so a list doesn't jump while you look at it. |
| `ALifeKit/Sources/ALifeClient/CarBoard.swift` | What the car shows, with no CarPlay in it: rows for the lot and for your tasks, sorted, with their text cut to what CarPlay shows, and made from an `AgentListing`, the errands and their progress. Tested on Linux like the rest. |
| `ALife/AppDelegate.swift` | `application(_:configurationForConnecting:options:)` returns a `UISceneConfiguration` with `CarPlaySceneDelegate` for the role `.carTemplateApplication`, and the default for the rest, so the `WindowGroup` is untouched. |

**Keeping it up to date.** While the car is connected, `CarPlaySceneDelegate`
asks `AgentDirectory.roster()` every ten seconds, and the server for the
progress of your recent tasks, the way the intents do, rather than
following every session's events. The app's `ServerConnection` lives in
`ALifeApp`'s state, out of the car scene's reach, and follows whole
conversations the car doesn't need. If polling is too slow or too chatty,
a later step is a shared `ServerConnection` for the process.

**Scene configuration.** Two ways, pick one when building:

- Through the delegate, as in the table: the generated manifest stays,
  and `AppDelegate` hands out the car's scene. Simplest, and nothing in
  `ALife-Info.plist` changes, but check that the system asks the delegate
  for a CarPlay scene when no manifest names one.
- Or in `ALife-Info.plist`: a `UIApplicationSceneManifest` with
  `UIApplicationSupportsMultipleScenes` and, under `UISceneConfigurations`,
  `CPTemplateApplicationSceneSessionRoleApplication` with
  `UISceneDelegateClassName` = `$(PRODUCT_MODULE_NAME).CarPlaySceneDelegate`.
  Then check how that merges with the generated manifest, or turn the
  generation off and write the window's entry by hand too.

**Entitlements and signing.**

- Ask Apple for the entitlement, through the request form linked from
  [developer.apple.com/carplay](https://developer.apple.com/carplay/),
  for the team the app is signed with, saying what the app does in the
  car (the voice-first picture above helps the case).
- Once granted, turn it on for the App ID `dev.neoneon.alife`, make a new
  provisioning profile, and add the key to `ALife.entitlements`.
- `ALife.entitlements` is only signed into `iphoneos` builds now. The
  Simulator's CarPlay window needs the entitlement too, so add
  `CODE_SIGN_ENTITLEMENTS[sdk=iphonesimulator*]` (the same file, or a
  smaller one with only the CarPlay key, if the others get in the way of
  unsigned Simulator builds). The CI build is unsigned and shouldn't mind;
  check it.
- Until it is granted, the template code can be written and tried in the
  Simulator with the key in a Simulator-only entitlements file, but it
  can't go on a phone, in a car or in TestFlight.

**Driving rules.** The template app has to follow Apple's CarPlay
guidelines: nothing to read at length, no keyboard, no settings, short
rows, every action quick. The app's own settings (server address, token)
stay on the phone; with none set, the car says "Set up a*life on your
iPhone first."

### Documentation

- `docs/using-the-app.md`: a CarPlay section, what works in the car and
  how to turn on Announce Notifications for CarPlay.
- `docs/siri.md`: "The device has to be unlocked" in "Before you start"
  goes, replaced by a line saying the phrases work with the phone locked
  (and that anyone holding it can use them); a line about the car once
  Phase 0 is known, and the car's answers in "If it doesn't work".
- `docs/using-the-app.md`: the same for its "only runs on a device that
  is unlocked" line.
- `docs/architecture.md`: the new files, `CarBoard` in the ALifeClient
  row, and the notification service extension.
- `a-life-server/README.md`: `mutable-content` under Push notifications
  (Phase 2).
- `README.md`'s list of docs, if CarPlay gets a page of its own.

## Testing

**ALifeKit** (no CarPlay, runs on Linux):

- `AgentListing.spokenSummary`: a full lot is said in one short sentence,
  the busy ones by name and the free ones counted; a cached listing says
  "as of".
- `CarBoardTests`: rows sorted waiting, working, free; text cut at
  CarPlay's lengths at a word, with "…"; the tasks tab latest first; no
  server and an unreachable one each give the right line.

**Server**: `PushTests` checks `mutable-content` is set (Phase 2).

**By hand**, as none of this can be run on this machine:

1. **The Simulator's CarPlay window.** In the iOS Simulator, I/O >
   External Displays > CarPlay. Siri and the phrases from Phase 0 can be
   tried there. The template app (Phase 4) shows up on the CarPlay home
   screen only when its build has the entitlement.
2. **CarPlay Simulator**, the Mac app in Additional Tools for Xcode, with
   a real iPhone plugged in: the closest to a car without a car, and the
   way to try the locked phone, Siri over a microphone and announced
   notifications.
3. **A real car**, parked first: Phase 0's list, a finished job announced,
   a reply by voice arriving as "You, through Siri", and Tailscale on
   mobile data, which a car's journey will test better than a desk.
4. **Pushes into the Simulator** with `xcrun simctl push booted
   dev.neoneon.alife finished.apns` (as in the push plan), to see the
   notification service extension make a communication notification.

## Done when

- Phase 0's findings are written here.
- In a car, with the phone in a pocket, you can ask who's on the lot and
  how a task is getting on, and hear a short, clear answer.
- Every intent, sending a task and stopping a character included, works
  in the car and on the phone with the phone locked, without asking for
  the unlock.
- A finished job is announced in the car as from the character, and
  replying by voice sends the reply to it.
- The Live Activity and widget look right on the CarPlay screen, once
  they exist.
- If the entitlement is granted: the lot and your tasks on the car's
  screen, kept up to date, with Ask and Stop.
- The tests above pass along with the existing ones, the app builds for
  iOS and macOS, and the docs say what works in the car.

## Open questions

1. **Which characters are announced.** All of them, as the push plan
   decided, or a setting for which ones the car reads out (a Focus filter
   "while driving" would fit here, see the Siri plan's "Later, if
   wanted")?
2. **Asking Apple.** Is it worth asking for the communication entitlement
   at all, given the app talks to agents and not to people, and the
   chance of a no? Or is it better to stop at Phase 3?
3. **Reading replies.** Check on a Task reads the first sentences. Should
   there be a way to hear a whole reply in the car, with the characters'
   own voices (`Voices`), and is that sensible while driving?
4. **Waiting for you.** A character waiting for an approval is stuck until
   you answer, which in a car may be an hour. Announce those too (the
   push plan's `waiting`, not yet built), even though they can't be
   answered from the car?

## Risks

- **No entitlement.** Apple may not grant one for this app; Phase 4 then
  doesn't happen, and the plan is still worth it through Phases 0 to 3.
- **Siri's own lock setting.** The intents allow themselves on a locked
  phone, but Siri only listens then if "Allow Siri When Locked" is on in
  Settings; `docs/siri.md` should say so. A phone that hasn't been
  unlocked since it started can't read the token at all, and the intents
  should say plainly that it needs unlocking once.
- **A locked phone can send tasks.** Anyone holding it, or in the car, can
  have a character run commands on the Mac. The person has accepted this
  (see "Running while locked").
- **Announcements are Siri's to decide.** Whether a communication
  notification is read out depends on the person's settings and on Siri;
  the app can only make it eligible.
- **Tailscale on the road.** The phone reaches the server over the
  tailnet; on mobile data with poor signal, the five-second timeout will
  often hit. The cached roster and "as of" answers soften it.
- **Can't build here.** Nothing in this plan has been compiled, and the
  CarPlay framework, the Simulator and CarPlay Simulator need a Mac with
  Xcode.
