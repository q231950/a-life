# Plan: send an agent on a task with Siri

## The problem

Today you can only give a character something to do from inside the app:
open the lot, pick the character in the agent panel and type. The person
asked, in their words:

> Make a plan to allow users to send off an agent to perform a task with
> Siri. Allow selecting one of the agents in the flow. I assume it'll need
> App Intents to achieve this — make sure you use the newest Siri AI API
> where appropriate. I'd like a harness into a*life that is as deeply
> integrated into iOS/macOS as possible.

So:

- say "Ask the Builder in a*life to build a cafe by the office", or just
  "Send an agent on a task in a*life", and Siri asks who and what, lets you
  pick from the characters on the lot, and sends it off, without opening
  the lot;
- the same as an action in Shortcuts, in Spotlight (on a Mac too), on the
  Action button and in Control Centre, with files if you like;
- follow the task afterwards without opening the app: ask Siri how it's
  going, watch it on the Lock Screen and in the Dynamic Island, and hear
  when it's done, with the reply a tap away;
- Apple Intelligence knows the characters and the tasks: Spotlight finds
  them, Siri can act on the conversation that's on screen, and the device's
  own model can help pick the right character.

This plan is written against `origin/main` (which has uploads, #73); the
`sheep-stroll-office` branch is behind it.

### Words

In the app and to Siri it is a **task**. In code it is an `Errand`: `Task`
is Swift's, and the server's `JobWatch` already uses "job" for one run of a
character, from `running` to `end_turn`. An errand is what you sent and
everything the character did about it.

## What happens now

- **Who is on the lot.** Each character is a session on a-life-server, one
  per agent: the four built-in ones in
  `a-life-server/Sources/ALifeServer/builtin-agents.yaml` (`builder`,
  `engineer`, `team-lead`, `conservationist`), the person's own from the
  agents file, and any the Team Lead adds (`AddAgent.swift`), which join
  and leave while the server runs. `Team` (an actor) keeps them and sends a
  `Roster { revision, sessions }` on `GET /v1/sessions/events` each time
  that changes. A character's id never changes and is what its URLs use.
- **What a front end knows of a character.** `SessionState`
  (`ALifeAPI/SessionEvent.swift`): `id`, `name`, `color`, `status`,
  `stopReason`, `resumesAt`, `activity`, `messages`, `approvals`, the whole
  `conversation`, `subagents` (its helpers, the sheep), `autoApprove`,
  `context`, `model`. There is nothing that says what a character is
  *for*: its `role` (in `Character`, `Cast.swift`) stays on the server.
  `GET /v1/sessions` and `GET /v1/init` send every session whole, whole
  conversations included, so they are heavy for a quick look.
- **Talking to a character.** `ALifeServerClient.sendMessage(_:attachments:to:)`,
  a `POST /v1/sessions/:session/messages` with `SendMessageRequest { text, attachments }`.
  The route answers `202` with no body. `ClaudeCharacter.say` makes the
  `Message` (with a fresh UUID), emits `upload` events, `message`, and
  `session.status running` if a turn starts. It works while the character
  is busy (it takes it up at its next step), and is refused with `409`
  while it waits for an approval. Files go first through
  `POST /v1/sessions/:session/uploads` (15 MB at most, `Upload.maxSize`);
  `AgentSession.send(_:attachments:)` with `PendingAttachment` does both.
- **Hearing back.** Everything comes as events on
  `GET /v1/sessions/:session/events`. `ServerConnection` (main actor,
  `@Observable`) takes on `GET /v1/init`, then follows every session, the
  lot, the usage and the roster, and keeps an `AgentSession` per character.
  It only connects once `WorldView` appears (`server.connect()` in its
  `.task`).
- **When the app isn't looking.** `PushNotifier` on the server runs a
  `JobWatch` per session and, when a job ends with `end_turn`, sends a
  notification through APNs to every registered device (`PUT /v1/devices/:token`):
  titled with the character, the body a `JobSummary`, never the reply or a
  command, and a `PushRoute` under `alife` (`session`, `conversation`,
  `message`, `seq`, `kind`: `finished` or `error`). Nothing is sent while a
  character waits for you. Only the iPhone and iPad app registers
  (`AppDelegate`, `PushRegistration`); tapping one goes through
  `NotificationRouter` to `WorldView.followTappedNotification()`, which
  opens the conversation at the reply.
- **Where things are kept on the device.** The server's address in
  `UserDefaults.standard` under `ALife.serverURL` (`UserDefaultsServerURLStore`),
  the push registration under `ALife.pushRegistration`. There is no login:
  the server is reached over Tailscale and anyone who can reach it can use
  it (server README, "Keep it to yourself"), so there is no secret to keep.
- **The app.** One target, `ALife`, for iOS 18 and macOS 15, Swift 5
  language mode, bundle id `dev.neoneon.alife`. `ALife.entitlements` (only
  for `iphoneos`) has `aps-environment`; the Mac app is sandboxed by build
  settings with outgoing connections allowed. `ALife-Info.plist` allows
  local networking. There are no extensions, no App Intents and no
  widgets.

## What Apple offers, and what this plan uses

The app moves to iOS 26 and macOS 26 (the first step of Phase 1), so
everything in this table is there from the start, with no `#available`
checks and no fallbacks for older systems. I know the SDKs up to iOS 26
and macOS 26 well. Whatever came with the releases after them (WWDC 2026)
has to be checked in the Xcode the person builds with before Phase 1
starts; each such point is marked **verify** below.

| What | Since | Used for |
|---|---|---|
| `AppIntent`, `AppEntity`, `EntityQuery`, `EntityStringQuery`, `AppShortcutsProvider`, `requestValue`, `requestDisambiguation`, `requestConfirmation`, `IntentFile`, `OpenIntent`, `authenticationPolicy` | iOS 16 / macOS 13 | The core: agents, sending, picking |
| `EnumerableEntityQuery`, interactive widgets, `LiveActivityIntent` | iOS 17 / macOS 14 | A free "find agents" action; buttons in widgets and Live Activities |
| ActivityKit push-to-start tokens | iOS 17.2 | Later: a task sent from the Mac shows on the iPhone |
| `IndexedEntity` and `CSSearchableIndex.indexAppEntities`, `ControlWidget`, App Intents assistant schemas (`@AssistantIntent(schema:)`, now `@AppIntent(schema:)`) | iOS 18 / macOS 15 | Spotlight, Control Centre and the Action button |
| `NSUserActivity.appEntityIdentifier` and `Transferable` entities, for onscreen awareness | iOS 18.2 / macOS 15.2 | Siri acting on the conversation on screen |
| Interactive snippets (`SnippetIntent`, `.result(snippetIntent:)`, `requestConfirmation(…snippetIntent:)`), `supportedModes` / `continueInForeground`, `TargetContentProvidingIntent` with SwiftUI's `onAppIntentExecution`, `@ComputedProperty` and `indexingKey`, App Intents in Swift packages, the Foundation Models framework (`LanguageModelSession`, `@Generable`, `DynamicGenerationSchema`), Spotlight actions on the Mac, Controls on the Mac | iOS 26 / macOS 26 | The card after sending and other result cards, the task's eight-word summary and help picking a character on the device, Mac Spotlight |
| The new Siri's personal context and actions in apps through App Intents | Announced for after iOS 18; **verify** what has shipped, and where | Natural requests without set phrases |

**Assistant schemas.** The schemas are fixed domains (mail, photos, books,
browser, camera, files, journal, presentations, spreadsheets, whiteboard,
word processing, reader, and system search), and each fixes the intent's
shape and meaning. None of them is "hand a job to someone", and pressing
`sendDraft` from the mail domain into service would teach Siri something
untrue about a*life. So the intents here are plain App Intents with App
Shortcuts, which Siri, the new Siri included, can run. **Verify** in the
current SDK whether a newer domain (anything like tasks, messaging or
agents) has appeared; if one fits, `SendAgentOnTaskIntent` and
`AgentEntity` take it on. The one existing domain worth
adopting is `.system.search` (`ShowInAppSearchResultsIntent`), for
"search a*life for the cafe", later.

**SiriKit.** `INSendMessageIntent` with the characters as recipients would
make "Message the Builder on a*life" work, but SiriKit is the old way, is
for communication apps, and Apple points new work at App Intents. Not used.

## The design

### iOS 26 and macOS 26

- **The app.** In `ALife.xcodeproj`, `IPHONEOS_DEPLOYMENT_TARGET` goes
  from 18.0 to 26.0 and `MACOSX_DEPLOYMENT_TARGET` from 15.0 to 26.0, in
  both the Debug and Release configurations of the `ALife` target (and
  the project-level ones, if set), and the same for every new target
  (`ALifeIntents`, the extensions). Anything in the app that only existed
  for older systems can go, such as `#available` checks that are now
  always true.
- **ALifeKit stays as it is** (`platforms: [.iOS(.v17), .macOS(.v14)]`).
  Its platforms are shared with the server, which depends on it and runs
  on the person's Mac as well as on Linux; giving it a macOS 26 floor would
  make the server need macOS 26 too, for nothing. The new ALifeClient code
  in this plan is plain Foundation and doesn't need 26. That is also why
  the App Intents themselves don't go into ALifeKit, although iOS 26
  allows App Intents in Swift packages: they go in the app, then in a
  framework target in the project (Phase 4).
- **CI.** `.github/workflows/build.yml` needs an Xcode with the iOS 26 and
  macOS 26 SDKs on its runner image; **verify** the image it uses has one.
- **README.md** says what the app needs: iOS 26, macOS 26, and Apple
  Intelligence for the on-device summaries (which fall back without it).

### Where the code goes

Most of the logic is plain Swift with no Apple-only frameworks, so it goes
into ALifeKit where it can be tested (and where the server can share the
wire types). The App Intents, ActivityKit, WidgetKit and Foundation Models
parts are thin wrappers round it.

- **ALifeAPI** (wire format): `SendMessageRequest.id` and `.via`,
  `Message.via` and `MessageOrigin`, `SentMessage`, `AgentSummary`, `SessionState.about`, `ErrandActivityState`,
  `LiveActivityRegistrationRequest`, `PushRoute.Kind.waiting` and
  `PushRoute.approval`. Each new field optional or left out when empty, as
  ever, so old servers and old apps keep working.
- **ALifeClient**, new files:
  - `Errand.swift`: `Errand` (session id, conversation id, message id,
    the task as said, the agent's name and colour, when it was sent) and
    `ErrandProgress`, worked out purely from a `SessionState` (see below).
  - `AgentDirectory.swift`: who is on the lot, for Siri, Shortcuts, widgets
    and the share sheet: fetches `GET /v1/agents` (falling back to
    `GET /v1/sessions` on a `404`, as `ServerConnection.initialState` does
    for `/v1/init`) with a short timeout, keeps the last answer in the App
    Group, and says whether what it gives is live or as of when.
  - `AgentMatcher.swift`: finds characters by what someone said: case and
    accents ignored, "the" and "a*life" dropped, whole words and prefixes
    ("engineer" finds "a*life Engineer", "conservation" the
    Conservationist), scored, best first.
  - `ErrandSender.swift`: the whole send, without App Intents: uploads the
    files, sends the message with a fresh id, and returns the `Errand`;
    nothing is sent if an upload fails. Its errors are an `ErrandFailure`
    with what to say: `.unreachable` ("Couldn't reach your a*life server.
    Is Tailscale on?"), `.noServer`, `.notOnTheLot(name)`,
    `.waitingForYou(name)` (the `409`), `.tooBig(filename)`, `.server(reason)`.
  - `TaskSummary.swift`: the at most eight words Siri shows for a task
    after sending it (see "What Siri says after sending"): the cap, the
    clean-up of what a model gives, and the fallback with no model.
  - `ErrandStore.swift`: the recent errands (the last 50, and none older
    than a week), in a JSON file in the App Group, with an in-memory one
    for tests, as `InMemoryServerURLStore` is.
  - `SharedStores.swift`: `AppGroupServerURLStore`, a `ServerURLStoring`
    on `UserDefaults(suiteName: "group.dev.neoneon.alife")`, which on first
    load copies over the address from `UserDefaults.standard`, so nobody
    has to enter it again.
  - `AccessToken.swift`: `AccessTokenStoring`, with `KeychainAccessTokenStore`
    (behind `#if canImport(Security)`, so ALifeKit still builds on Linux)
    and an in-memory one for tests. See "The access token".
- **The app** (`ALife/`, synchronised, so new files are in the target):
  `AgentEntity.swift`, `ErrandEntity.swift`, `AgentIntents.swift` (the
  intents), `ALifeShortcuts.swift` (the `AppShortcutsProvider`),
  `IntentSnippets.swift` (the snippet views), `OnDeviceModel.swift`
  (Foundation Models: the task's summary from Phase 1, suggesting a
  character from Phase 3). `NotificationRouter` becomes `AppRouter`:
  a tapped notification, an "open" intent, a widget or a Handoff all set
  where to go, and `WorldView` follows it as it follows a notification now.
- **New targets**, from Phase 4, which do need the project file changed
  (best done in Xcode): `ALifeWidgets` (a widget extension with the Live
  Activity, the controls and a widget), and `ALifeIntents`, a framework
  that the intents and entities move into so the app, the widget
  extension and an App Intents extension share them (a framework rather
  than ALifeKit, for the reason above).

### The App Group

The intents, the widget extension and later the share extension all need
the server's address. They get it from the App Group
`group.dev.neoneon.alife`, on iOS and on the Mac (the Mac app needs an
entitlements file of its own for that: `CODE_SIGN_ENTITLEMENTS[sdk=macosx*]`
with `com.apple.security.application-groups`, alongside the sandbox
settings it has now; **verify** the group naming the Mac wants with the
person's team). `ServerConnection()` is made with an `AppGroupServerURLStore`
in `ALifeApp.init`; the rest of `ServerConnection` doesn't change.

The access token is a secret, so it isn't in the App Group: it is in the
keychain, shared as below.

### The access token

Today anyone who can reach the server can tell the characters what to do.
With Siri, controls, widgets and extensions all sending to it, the server
gets a shared access token, in Phase 1, before Siri can send anything.

**On the server.**

- A new setting, `ALIFE_TOKEN`: a long random string, such as from
  `openssl rand -hex 32`. When it is set, every route under `/v1` asks for
  `Authorization: Bearer <token>`, through an `AccessTokenMiddleware` in a
  new `AccessToken.swift`, added in `routes.swift` round everything but
  `/health`. It compares in constant time, and answers a wrong or missing
  token with `401`, `WWW-Authenticate: Bearer`, and "This server needs its
  access token. See Access token in a-life-server/README.md." Nothing that
  isn't HTTP changes: `add-agent`, `remove-agent`, `remove-from-lot` and
  the agents file are untouched.
- `GET /health` stays open, and says whether a token is needed:
  `{"status": "ok", "token_required": true}`, so the app can tell "wrong
  address" from "needs its token".
- Read in `configure.swift` with the other settings; the Settings table
  in the server's README gets `ALIFE_TOKEN`, and a new section, "Access
  token", says how to make one, set it and put it in the app; "Keep it to
  yourself" and "Try it without a front end" (whose curl lines gain
  `-H "Authorization: Bearer $ALIFE_TOKEN"`) change to match.
- Docker: `.env.example` gets `ALIFE_TOKEN=` with a line on how to make
  one; `docker-compose.yml` already passes `.env` in (`env_file`). The
  `deploy/docker-entrypoint.sh` says, when it is empty, "ALIFE_TOKEN isn't
  set: anyone who can reach this server can use it. See Access token in
  README.md." and starts all the same.
- The server logs the same at start, without Docker too.

**How existing setups move over.** The token is opt-in on the server:
with `ALIFE_TOKEN` unset, it works exactly as now, with the warning. So
updating the server or the app breaks nothing. Then, in either order:

1. set `ALIFE_TOKEN` and restart the server (`docker compose up -d`, or
   the shell it runs in on the Mac);
2. paste the token into each device's Settings.

Between the two, a device without the token sees "This server needs its
access token" in Settings, with a field for it, and nothing else fails
silently. The app's Settings says "No access token: anyone on your tailnet
can use this server" while the server answers `token_required: false`.
Siri and the other intents work either way; they send the token when there
is one.

**On the device.**

- Settings gets an "Access token" field under the server's address,
  stored with `KeychainAccessTokenStore`: a generic password, service
  `dev.neoneon.alife.server`, account the server's address (so a token
  belongs to its server, and changing server asks for its own),
  `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` (so the intents and
  extensions can read it in the background, but it never leaves the
  device or goes into a backup), and on the Mac
  `kSecUseDataProtectionKeychain`, which access groups need there. Each
  device has it entered once; it isn't synchronised through iCloud.
- **Keychain sharing**: the app and every extension (the App Intents
  extension, the widgets, the share extension) get the
  `keychain-access-groups` entitlement with
  `$(AppIdentifierPrefix)dev.neoneon.alife.shared`, and the store reads
  and writes that group. Never in the App Group's defaults.
- `ALifeServerClient.init(baseURL:token:urlSession:)` sets
  `Authorization` in `makeRequest`, so every request has it, the event
  streams included. `ServerConnection` is made with the token store, and
  a `401` becomes a new phase, `.needsToken`, which `WorldView` answers by
  showing Settings, as it does for `.needsServer`.
- Two places load from the server without the client and must send it
  too: the pictures in a conversation (`AsyncImage(url:)` with
  `uploadURL` in `ALife/Uploads.swift`) load their data through
  `ALifeServerClient.uploadedFile` instead, and the voice model's download
  in `Voices.swift` adds the header (**verify** how it fetches today).
- `PushRegistration` and the Live Activity registration go through the
  client, so they send it with no change of their own.

### Where the intents run, and how they reach the server

- An intent never uses `ServerConnection`: that is the lot's live
  connection, on the main actor, following every stream. Each intent makes
  an `ALifeServerClient` from the App Group's address and makes one or two
  plain requests, with short timeouts (five seconds to look up the
  characters; uploads take as long as they need). One path, whether the
  app is open or not.
- **Phases 1 to 3**: the intents are in the app target. On iOS, Siri and
  Shortcuts launch the app in the background to run one; `ALifeApp.init`
  runs (registering components is cheap) but no scene, so the lot isn't
  drawn and nothing connects. Sending and checking say `supportedModes`
  `.background`. Opening a
  character's conversation is an `OpenIntent` (foreground).
- **Phase 4**: the intents move to `ALifeIntents` and run in an App
  Intents extension (`AppIntentsExtension`), which starts faster and keeps
  the RealityKit app out of it. On the Mac this matters more: an intent in
  the app's own process launches the app (**verify** how macOS 26 handles a
  background intent in a windowed app); an extension doesn't.
- The extensions need the same `NSAppTransportSecurity` and
  `NSLocalNetworkUsageDescription` as `ALife-Info.plist`, and on the Mac
  `com.apple.security.network.client`.
- Tailscale has to be connected on the iPhone. When it isn't, the request
  fails fast and Siri says so (`ErrandFailure.unreachable`), rather than
  hanging until Siri gives up.

### The agent entity

```swift
struct AgentEntity: AppEntity, IndexedEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Agent"
    static let defaultQuery = AgentQuery()
    let id: String            // the session id: builder, engineer, …
    @Property var name: String
    @Property var about: String?   // what the character does
    var color: String?
    var status: String        // "Free", "Working: Edit", "Waiting for you"
    var asOf: Date?           // nil when live, else when it was cached
}
```

- **Shown as** its name, with `about` (or its status) as the subtitle, and
  an image: a person symbol tinted its colour, or a little picture of its
  shirt rendered once and cached in the App Group (**verify** which
  `DisplayRepresentation.Image` initialisers take a tint).
- **`AgentQuery`** is an `EntityStringQuery` and an `EnumerableEntityQuery`
  (the roster is small, and the latter gives Shortcuts a "Find Agents"
  action for free; **verify** both can be adopted together):
  - `entities(for:)`: the live roster from `AgentDirectory`, and for ids
    that aren't on the lot any more, the cached one, so a saved shortcut
    still opens and shows the name; running it then fails with "The
    Builder isn't on the lot any more."
  - `entities(matching:)`: `AgentMatcher` over the roster.
  - `suggestedEntities()` and `allEntities()`: the roster in the server's
    order, the ones free to work first.
  - Offline: the cached roster with `asOf`, and the subtitle says "as of
    10:42"; with no cache at all, an empty list and Siri says it couldn't
    reach the server.
- **Spoken names.** `ALifeShortcuts.updateAppShortcutParameters()` is
  called whenever the roster changes: from `ServerConnection.adopt(_:)`'s
  caller in the app (a small `onChange(of: server.sessions.map(\.id))` in
  `ALifeApp`) and whenever `AgentDirectory` fetches a different roster.
  That's what lets Siri hear "Ask the Conservationist …" for an agent the
  Team Lead added an hour ago.
- **What the character is for.** Siri, Spotlight and the on-device model
  pick better with a line like "Builds, changes and pulls down buildings
  on the lot". That's a new optional `about` field in the agents file,
  which goes (as the repository asks of a new field) into `Character` and
  its entry in `Cast.swift`, `CastTests`, the comment at the top of
  `agents.yaml`, "The agents file" in the server's README, each of the four
  built-in agents in `builtin-agents.yaml`, and the Team Lead's recruiter
  prompt, so added agents get one. It travels as `SessionState.about` and
  in `AgentSummary`. Phase 2; until then the subtitle is the status.

### Sending an agent on a task

```swift
struct SendAgentOnTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Send an Agent on a Task"
    static let description = IntentDescription("Hands a task to one of the characters on your a*life lot.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Agent", requestValueDialog: "Who should do it?")
    var agent: AgentEntity?
    @Parameter(title: "Task", inputOptions: .init(multiline: true),
               requestValueDialog: "What should they do?")
    var task: String
    @Parameter(title: "Files", supportedContentTypes: [.item])
    var files: [IntentFile]?

    static var parameterSummary: some ParameterSummary {
        Summary("Send \(\.$agent) to \(\.$task)") { \.$files }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<ErrandEntity> & ProvidesDialog & ShowsSnippetIntent
}
```

There is **no confirmation step** before sending. The only questions Siri
asks are the ones it needs answered: who, if no character was named or the
name fits more than one, and what, if the task wasn't said. Once it has
both, the task goes, and Siri shows what it sent (below). Saying the
character and the task already is the confirmation; asking again would
only slow down every use. If it turns out to be needed later, the place
for it is `requestConfirmation(actionName: .send, snippetIntent:)` with the
same card, before step 3.

What `perform()` does:

1. **Who.** If `agent` is given, it is looked up live. If not: with
   Foundation Models available (Phase 3), the device's model suggests one
   from the task and the characters' `about` lines, and
   `$agent.requestDisambiguation(among:dialog:)` offers every character
   with the suggestion first ("The Builder, I think. Or someone else?");
   without it (and in Phase 1, before the suggestion is there),
   `$agent.requestValue()` lists them all. The model's guess only ever
   comes first in the list: you still pick, and a task is never sent to a
   character you didn't pick or name.
2. **What.** `task` is required; Siri asks for it in the agent's name
   ("What should the Builder do?") when it isn't in what you said. Set
   phrases can't carry free text, only an agent (see below), so with the
   phrases Siri always asks; whether the new Siri fills it in from "Ask the
   Builder in a*life to build a cafe" by itself is to **verify**.
3. **Send.** `ErrandSender`: each `IntentFile` is uploaded as a
   `PendingAttachment` (its `filename`, its `type`'s MIME type or
   `UploadStore`'s guess, its data; refused over 15 MB before anything
   goes), then the message, the task in full as you said it, with an id
   the device chose (see the server). At the same time, the task's summary
   is made (below), so it doesn't add to the wait.
4. **Keep.** The `Errand`, with its summary, goes into `ErrandStore` and,
   from Phase 3, into Spotlight.
5. **Follow.** On iOS, from Phase 4, the intent is also a
   `LiveActivityIntent` and starts the task's Live Activity, titled with
   the summary.
6. **Say what was sent**, as below. Returning the errand means a shortcut
   can carry on with it, such as waiting for the answer and handing it to
   the "Use Model" action.

Failures say what to do: "The Builder is waiting for you to answer a
request first. Open a*life?" (`continueInForeground`), "Couldn't reach
your a*life server. Is Tailscale on?", "Set up your server in a*life
first." Nothing is summarised for a task that wasn't sent.

### What Siri says after sending

Once the task has gone, Siri shows who was sent off and what for, in at
most eight words:

```
┌───────────────────────────────────────┐
│ (Builder's orange)  Builder           │
│ Build a cafe next to the office       │
│                       [Open]  [Stop]  │
└───────────────────────────────────────┘
```

- **The result.** `.result(value: errand, dialog: "Sent the Builder: build
  a cafe next to the office.", snippetIntent: SentTaskSnippet(errand: errand))`.
  The dialog is what Siri says aloud (and what shows where there's no
  room for a card, such as in CarPlay or on the Watch); the snippet is the
  card: the character's name in its shirt colour, with a sheep, and the
  summary under it. Its buttons are intents: Open (`OpenAgentIntent` at the
  conversation) and Stop (`StopAgentIntent`). The same card is what the
  Mac's Spotlight shows after running the action there.
- **The summary.** At most eight words, saying what the character is to do,
  in the imperative, without the character's name or "please":
  "Build a cafe next to the office", "Fix the sheep popping too early".
  It is made in two steps:
  1. **On the device's model.** `OnDeviceModel.summarise(_:)` in the app
     asks Foundation Models (`LanguageModelSession`, with instructions to
     say the task in at most eight words, as a command, leaving out who it
     is for) for a `@Generable struct TaskGist { @Guide(description: "At
     most eight words") var summary: String }`. It is given a second and a
     half; if Apple Intelligence is off or not on this device
     (`SystemLanguageModel.default.availability`), the model refuses, or
     it takes longer, it gives `nil`. A guide is a request, not a
     guarantee, so whatever comes back still goes through step 2.
  2. **`TaskSummary` in ALifeClient**, plain Swift and tested there:
     - `TaskSummary.cap(_:)` makes any text fit: one line, no quotes or
       Markdown, no full stop at the end, the first letter in capitals,
       and no more than `TaskSummary.maxWords` (8) words, counting words
       as runs of letters and digits, so "buildings/cafe.md" is one; if it
       had to cut, it cuts at the eighth word and drops a dangling "and",
       "the", "to" and the like at the end.
     - `TaskSummary.fallback(from:)` is used when there's no model answer,
       or the model's was empty after `cap`: it takes the task's first
       sentence, drops a leading "please", "could you", "can you", "I'd
       like you to" and the character's name, and caps it.
     - `TaskSummary.make(task:agentName:suggested:)` puts the two
       together: the model's summary capped if there is one that isn't
       empty, otherwise the fallback. It always returns between one and
       eight words.
  The intent calls `OnDeviceModel` for the suggestion and `TaskSummary.make`
  for the answer, so everything that decides what Siri shows, except the
  model's own wording, is in ALifeKit's tests.
- **Where else it is used.** The summary is kept on the `Errand` and is
  the task's title everywhere it needs a short one: the Live Activity,
  Spotlight, `ErrandEntity`'s display representation, and Siri's answer
  to "How's the Builder getting on?" ("Still building a cafe next to the
  office").

### Only when unlocked

Everything this plan adds works only on an unlocked device, since a
character can run commands, and the device holds the server's token:

- **Every intent** says `authenticationPolicy = .requiresLocalDeviceAuthentication`:
  sending, checking, waiting, listing, stopping, opening and denying. On
  a locked iPhone, Siri asks you to unlock it first, and the request
  carries on once you have; a device that isn't this one, such as a
  HomePod, can't run them at all.
- **Controls** in Control Centre and on the Lock Screen, and the **Action
  button**, run those same intents, so pressing one while locked asks for
  Face ID or the passcode first. **Verify** on a device that a control's
  intent gets the prompt rather than failing quietly.
- **The Live Activity's buttons** (Stop, Deny, Show) and an interactive widget's
  buttons are `LiveActivityIntent`s and `AppIntent`s with the same policy.
  **Verify** that the Lock Screen asks to unlock for them; if it doesn't,
  they only open the app, which does.
- **Notification actions** (Reply, Deny) are made with
  `.authenticationRequired`, so the system asks to unlock before the app
  is handed them.
- **The share extension** only runs unlocked anyway. On the Mac, the
  session has to be logged in and unlocked to use Spotlight or Siri.
- What shows on a locked screen, a notification or the Live Activity, is
  only the character's name, the eight-word summary and what the server
  already sends: never the reply.

### "You, through Siri"

A task sent through Siri shows in the conversation as "You, through
Siri", so that if Siri misheard you, the odd words make sense when you
read them back later.

- **Carried as** a new optional field, `via`, on `SendMessageRequest` and
  on `Message`: a `MessageOrigin`, `siri` or `share` (the share
  extension), and `unknown` for one this version doesn't know, decoded as
  `RunStatus` is. Left out for the app's own message field, so nothing
  changes for older servers or apps: an older server ignores it, an older
  app shows "You".
- **The speaker stays "You".** `JobWatch.isFromYou`, the narrator and the
  push summaries go on treating it as yours; only how it's shown changes.
- **Shown** by `Message.shownSpeaker` in ALifeAPI ("You", "You, through
  Siri", "You, through the share sheet"), which `MessageRow` in
  `AgentPanel.swift` uses in place of `message.speaker`, and the log
  (`EventLog`) too.
- **The character is told** as well: for a message `via` Siri,
  `ClaudeCharacter.say` adds a line to the turn's notes (the
  `notesForNextTurn` it already sends with a message): "This came through
  Siri, spoken and transcribed, so a word may be misheard: go by what makes
  sense." `DummyCharacter` only keeps the `via`.
- Every run of `SendAgentOnTaskIntent` says `siri`, from Siri, Shortcuts,
  Spotlight or the Action button alike, since App Intents doesn't
  reliably say how it was run. **Verify** whether the current SDK tells a
  spoken request from a typed one; if so, a typed one can go without the
  "misheard" note.

### Following a task

`ErrandProgress.of(_ errand: Errand, in state: SessionState)`, pure and in
ALifeClient, mirrors what `JobWatch` decides on the server, from a snapshot
instead of events:

- the conversation isn't the errand's any more: **started over** (or the
  server restarted);
- the message isn't in the conversation yet: **sent**;
- an approval is waiting and auto approve is off: **waiting for you**, with
  the tool's name;
- the character is running: **working**, with its `activity`, how many
  helpers are out (sheep) and how many steps it has taken since;
- stopped on the usage limit: **paused** until `resumesAt`;
- stopped on an interrupt: **stopped**;
- idle on `end_turn`: **finished** with its last reply after the message,
  or **failed** if that was an error.

The intents that use it:

- **`CheckOnTaskIntent`** ("How's the Builder getting on?"): an agent or an
  errand, defaulting to your latest errand with that agent, or your latest
  at all. Fetches the session, says its progress, and for a finished one
  reads the reply's first few sentences. Returns the `ErrandEntity`.
- **`WaitForTaskIntent`**, for Shortcuts: follows the session's events
  until the errand finishes and returns the reply as text. Intents can't
  run for ever, so it gives up after a while with the progress so far
  (**verify** how long a Shortcuts action may run in the background on
  each platform).
- **`ListAgentsIntent`** ("Who's on the lot?"): each character and what
  it's doing; returns `[AgentEntity]`.
- **`StopAgentIntent`** ("Stop the Builder"): `POST /interrupt`, after a
  confirmation, since it stops whatever the character is doing, not only
  this task.
- **`OpenAgentIntent`** (an `OpenIntent` on `AgentEntity`, and one on
  `ErrandEntity` that opens at the reply): goes through `AppRouter` to the
  conversation, as a tapped notification does. It is a
  `TargetContentProvidingIntent` handled with `onAppIntentExecution` in
  `WorldView`.
- **`DenyRequestIntent`** (Phase 4): denies the waiting tool call
  (`POST /approvals/{id}` with `allow: false`), after unlocking, from a
  notification, the Live Activity or a widget. There is no intent that
  allows one: **allowing always happens in the app**, where you can read
  what the character wants to run. Everywhere outside it, the other
  button is Show, which opens the app at the request
  (`OpenAgentIntent`, through `AppRouter`, scrolled to the approval).
  Not offered as a Siri phrase either way.

`ErrandEntity` is the task: its id is `session/conversation/message`, it
has the agent, the task, its eight-word summary (its title), when it was
sent, its progress, and (on the device only) the reply. It comes from
`ErrandStore`; its query finds errands by their text. Phase 1 has it with
what the send knows; Phase 2 adds the progress.

### Siri's phrases

```swift
struct ALifeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: SendAgentOnTaskIntent(), phrases: [
            "Send an agent on a task in \(.applicationName)",
            "Give \(\.$agent) a task in \(.applicationName)",
            "Ask \(\.$agent) in \(.applicationName)",
        ], shortTitle: "Send an Agent", systemImageName: "figure.walk")
        AppShortcut(intent: CheckOnTaskIntent(), phrases: [
            "How's \(\.$agent) getting on in \(.applicationName)",
            "Check on my task in \(.applicationName)",
        ], shortTitle: "Check on a Task", systemImageName: "hourglass")
        AppShortcut(intent: ListAgentsIntent(), phrases: [
            "Who's on the lot in \(.applicationName)",
        ], shortTitle: "Who's on the Lot", systemImageName: "person.3")
        AppShortcut(intent: StopAgentIntent(), phrases: [
            "Stop \(\.$agent) in \(.applicationName)",
        ], shortTitle: "Stop an Agent", systemImageName: "stop.circle")
    }
}
```

- Each phrase must say the app's name and can carry one parameter, an
  entity or an enum, never free text: hence "Ask the Builder in a*life" and
  Siri asking for the task.
- "a*life" is hard to say. `ALife-Info.plist` gets `CFBundleSpokenName`
  ("a life") and `INAlternativeAppNames` ("A Life", "Alife"), so Siri
  hears it either way (**verify** both still apply to App Shortcuts).
- No Siri entitlement is needed for App Intents.

### Apple Intelligence

In order of how much they give:

1. **Spotlight and semantic search** (Phase 3).
   `AgentEntity` and `ErrandEntity` are `IndexedEntity`s, their properties
   marked with `indexingKey` (name, `about`, keywords; for an errand, its
   summary as the title, the task and the reply), and the colour given as
   a thumbnail through `attributeSet`. Agents are indexed
   whenever the roster changes and taken out when they leave
   (`deleteAppEntities(identifiedBy:ofType:)`); errands when sent and when
   they finish. Spotlight then finds "the cafe I asked for", and Siri and
   Shortcuts know the entities.
2. **On the Mac, Spotlight actions** (Phase 1): the intents appear in
   Spotlight and can be run there with their parameters filled in, so
   ⌘-Space, "send agent", tab, "Engineer", tab, the task, return. That
   needs only good titles, `parameterSummary` and `isDiscoverable`, which
   they have anyway. **Verify** whether App Shortcuts' short titles become
   Spotlight's quick keys.
3. **Onscreen awareness and Handoff** (Phase 3).
   While a conversation is open in `AgentPanel`, the app advertises an
   `NSUserActivity` (`dev.neoneon.alife.conversation`, the session id in
   its `userInfo`, `isEligibleForHandoff`) with
   `appEntityIdentifier = EntityIdentifier(for: agent)`. So "Siri, tell
   this one to also add a terrace" knows who "this one" is, Siri can hand
   the conversation on to other apps (the entity is `Transferable`, as
   plain text: the task and the replies), and the same activity hands the
   conversation over from the iPhone to the Mac, which opens it through
   `AppRouter`. **Verify** where the new Siri's onscreen actions are
   available (device, region, language).
4. **Interactive snippets.** From Phase 1, the card Siri shows after
   sending (see "What Siri says after sending"). From Phase 2, the same
   kind of card for checking on a task and for who's on the lot: the
   character in its shirt colour, the summary, its helpers as sheep, and
   buttons (Open, Stop, and for a waiting character Deny, and Show, which
   opens the app at the request to allow it there). The snippets are `SnippetIntent`s that read
   `ErrandProgress`, so they show the task as it is each time they're
   drawn.
5. **The device's own model** (Foundation Models, on devices with Apple
   Intelligence on). `SystemLanguageModel.default.availability` is checked
   each time; without it, everything works, with the plain fallbacks. Two
   small uses, both in `OnDeviceModel.swift`:
   - from Phase 1, the eight-word summary of the task (see "What Siri says
     after sending"), with `TaskSummary` in ALifeClient enforcing the cap
     and giving the fallback;
   - from Phase 3, suggesting the character for a task, given each one's
     name and `about`: a `DynamicGenerationSchema` with the roster's ids as
     its choices (they are only known at run time), so the answer is
     always one of them. It only orders the disambiguation. It goes
     behind a protocol in ALifeClient, `AgentSuggesting`, with a plain
     keyword implementation (`AgentMatcher` over `about`) that the tests
     use and that devices without the model fall back on.
6. **"Use Model" in Shortcuts**: nothing to build. Because the
   intents return typed values (an `ErrandEntity`, the reply as text,
   `[AgentEntity]`), a shortcut can feed them to Apple's models, or the
   model's output into `SendAgentOnTaskIntent`.
7. **Visual intelligence** lets an app answer searches about what
   the camera or a screenshot shows; that doesn't fit handing work over,
   and isn't used. "Send this screenshot to the Engineer" comes from the
   share extension instead.

### Deeper into the system, in order

1. **Notifications with actions** (Phase 2, iOS). The server sets
   `aps.category`: `alife.finished` gets *Reply* (a text input action that
   sends a follow-up through `ErrandSender`, without opening the app) and
   *Open*; `alife.error` gets *Open*. Every action is made with
   `.authenticationRequired`. `AppDelegate` registers the
   categories and handles the actions in
   `userNotificationCenter(_:didReceive:)`. A new kind, `waiting`, is sent
   at once, as soon as a character needs you (Phase 4): "The Builder would
   like to use Write", the tool's name only, never its input, with *Deny*
   (destructive, after unlocking) and *Show*, which opens the app at the
   request. Allow isn't an action: you allow in the app, where you can see
   what you'd be allowing. While the app is open on this server, it isn't
   shown, as with `finished` (`AppDelegate.presentation(of:)`), since the
   "!" over the character already says so. Once the request is settled,
   wherever that was, the app takes the notification out of Notification
   Centre the next time it runs, as `PushPermission.removeDelivered` does
   for an opened conversation.
2. **Live Activities and the Dynamic Island** (Phase 4, iOS).
   `Activity<ErrandAttributes>`, started by `SendAgentOnTaskIntent` (a
   `LiveActivityIntent`) and by sending from the app's own message field.
   The attributes: the character's id, name, colour and the task's
   eight-word summary, as its title. The changing state is `ErrandActivityState` (in ALifeAPI, so the
   server can send it): phase, the tool being used, helpers out, files
   changed, started at, resumes at.
   - Compact: a sheep in the character's colour, with how many helpers
     are out; and the time it's been going.
   - Expanded and on the Lock Screen: the task, what it's doing ("Editing
     a file", from the tool's name only: the file's path is the tool's
     input, which doesn't go through Apple), the sheep, Stop, and when
     waiting, Deny and Show (which opens the app to allow it there); each
     button asks to unlock first (see "Only when unlocked").
   - Finished: "Done", with a tap opening the reply; dismissed after
     fifteen minutes. Stale after ten minutes without news, so a server
     gone quiet doesn't leave it saying "working" for hours.
   - Kept up to date by the app's `ServerConnection` while it runs, and
     otherwise by the server, through ActivityKit pushes (below). The Mac
     has no Live Activities of its own; macOS 26 shows the iPhone's in its
     menu bar when the two are paired.
3. **Controls and the Action button** (Phase 4, in Control Centre on iOS
   and on the Mac). A `ControlWidgetButton`, "Ask an Agent", set up
   with an agent (`AppIntentControlConfiguration`): pressing it opens the
   app on that character's message field, focused for dictation. A control
   can't ask for text itself; to be asked by voice instead, the Action
   button can run the "Send an Agent" App Shortcut, which asks who and what.
   Either way, a locked iPhone asks to be unlocked first.
4. **Share extension** (Phase 5, first, iOS and macOS). "a*life" in the share
   sheet: pick a character, add a line, send; the files go through
   `ErrandSender`, `via` `share`, with the token from the shared
   keychain group. On the Mac it is also in the Share menu and in Finder.
   Until then, anyone can make a shortcut from "Send an Agent on a Task"
   with "Show in Share Sheet", since it takes files.
5. **A menu bar extra on the Mac** (Phase 5, second): who is working and on what,
   your recent tasks, and "Send an agent…", without the lot's window.
6. **A widget** (Phase 5, third): the characters with their status, and
   an interactive row for a waiting one (Deny, Show) and a working one
   (Stop).
7. **Later, if wanted**: a Focus filter (`SetFocusFilterIntent`, "hear only
   from the Engineer at work", which needs the device's registration to say
   which characters it wants pushes for); push-to-start, so a task sent
   from the Mac shows on the iPhone's Lock Screen; Apple Watch.

## The server

- **The access token** (Phase 1): `ALIFE_TOKEN`, `AccessTokenMiddleware`,
  `token_required` on `/health`, the warnings, `.env.example`,
  `docker-entrypoint.sh` and the READMEs, as in "The access token".
- **Where a message came from** (Phase 1): `SendMessageRequest.via` goes
  through the route and `SessionBackend.handleMessage` to the `Message`,
  and a message `via` Siri gets the "may be misheard" note, as in "You,
  through Siri".
- **The device chooses the message's id.** `SendMessageRequest` gains an
  optional `id` (a UUID, left out when nil). `SessionBackend.handleMessage`
  takes it, and `ClaudeCharacter.say` and `DummyCharacter` use it for the
  `Message`. If a message with that id is already in the conversation, the
  route answers as before and sends nothing again, so Siri retrying a send
  never says it twice. The route answers `202` with a body, `SentMessage
  { message_id, conversation_id }`, which older apps ignore. A message
  with only files and no text has no `Message` to carry the id; the
  intents always send text, so this is only said in the README. Older
  servers: the client finds its message by its text, the last one of
  yours with it.
- **`GET /v1/agents`**: each character's `AgentSummary`: id, name, colour,
  `about`, status, stop reason, `resumes_at`, activity, how many approvals
  wait, helpers out, `auto_approve`, conversation id, last sequence number.
  No conversations, so it is small and quick for Siri and widgets. Built
  from `team.sessions` as `/v1/sessions` is.
- **`about`** in the agents file, as above.
- **Notification categories, and `waiting`.** `PushNotice` sets
  `aps.category` by kind. `JobWatch` learns a second kind of news besides
  a job's end: an `approval.requested` while auto approve is off (it
  follows `session.auto_approve` for that), sent at once, once per
  approval, as `PushRoute.Kind.waiting` with a new `approval` id in the
  route, whether or not a front end is following; the app hides it if it
  is open. The job goes on, so its `finished` still comes at the end.
  Privacy as now: the tool's name, never its input.
- **Live Activity pushes** (Phase 4):
  - `PUT /v1/live-activities/{token}` with `LiveActivityRegistrationRequest
    { session, message, environment, bundle_id }`, and `DELETE`. Kept in
    memory with the device registry's checks; a restart forgets them and
    the activity goes stale, which is honest.
  - A `LiveActivityNotifier` actor, beside `PushNotifier`, follows the
    sessions that have activities and sends an update when the phase
    changes (priority 10: waiting, finished, failed, stopped) or, at most
    every 15 seconds and at priority 5, when the tool or the helpers change,
    so as not to run through Apple's budget. On finishing it sends
    `"event": "end"` with a `dismissal-date`.
  - `APNSPushSender` learns the `liveactivity` push type: the
    `apns-push-type: liveactivity` header and the topic
    `<ALIFE_APNS_TOPIC>.push-type.liveactivity`. The payload's
    `content-state` is `ErrandActivityState`, encoded so ActivityKit
    decodes it: **verify** that ActivityKit decodes dates with
    `JSONDecoder`'s default (seconds since 2001), unlike the rest of the
    wire format (seconds since 1970), and encode them that way.
- Nothing else changes: interrupting, approvals and uploads are the
  routes there are.

## Phases

Each phase is useful on its own and builds on the last.

1. **Siri, Shortcuts and the Mac's Spotlight can send a task.**
   - First, the move to iOS 26 and macOS 26: the deployment targets in
     `ALife.xcodeproj`, CI's Xcode, and what README.md says the app needs.
     ALifeKit's `Package.swift` keeps its platforms.
   - Then the access token, before anything can send from outside the
     app: on the server, `ALIFE_TOKEN` and `AccessTokenMiddleware`,
     `token_required` on `/health`, `.env.example`, `docker-entrypoint.sh`
     and the server's README; in ALifeKit, the token on
     `ALifeServerClient`, `AccessTokenStoring` and the keychain store,
     `ServerConnection`'s `.needsToken`; in the app, the token field in
     Settings, the keychain access group, and the pictures and the voice
     model loading with it. Opt-in, so nothing breaks before it is set.
   - `via` on messages, the "misheard" note, and "You, through Siri" in
     the conversation and the log.
   - ALifeClient: `AppGroupServerURLStore` with the move from the
     standard defaults; `AgentDirectory` (on `/v1/sessions` for now),
     `AgentMatcher`, `ErrandSender`, `Errand`, `TaskSummary`.
   - The app: the App Group on iOS and the Mac; `ServerConnection` on the
     shared stores; `AgentEntity` and `AgentQuery`; `SendAgentOnTaskIntent`
     (agent and text, no confirmation, every intent unlocked only), with
     the sent card (`SentTaskSnippet`) and its eight-word summary from
     `OnDeviceModel` and `TaskSummary`; a first `ErrandEntity` to return;
     `OpenAgentIntent` and `AppRouter`; `ALifeShortcuts` with its phrases,
     updated on roster changes; the spoken names in `ALife-Info.plist`.
     The Mac's Spotlight actions come with these intents.
2. **Following up.** The server: message ids and `SentMessage`, `GET
   /v1/agents`, `about`, notification categories. ALifeClient:
   `ErrandProgress`, `ErrandStore`, `AgentDirectory` on `/v1/agents`. The
   app: `ErrandEntity` with its progress; files on `SendAgentOnTaskIntent`;
   `CheckOnTaskIntent`, `WaitForTaskIntent`, `ListAgentsIntent`,
   `StopAgentIntent`, with snippets for checking and for who's on the
   lot; Reply and Open on notifications.
3. **Apple Intelligence.** Spotlight indexing of agents and errands;
   onscreen awareness and Handoff from `AgentPanel`; `Transferable`
   entities; the suggested character from Foundation Models; an assistant
   schema if the current SDK has one that fits.
4. **On the Lock Screen.** The `ALifeIntents` framework and an App Intents
   extension; the `ALifeWidgets` extension with the Live Activity and the
   control; the server's Live Activity pushes and `waiting`
   notifications, sent at once; `DenyRequestIntent`, with Deny and Show
   on notifications and the Live Activity.
5. **Everywhere else**, in this order: the share extension first, then
   the Mac's menu bar extra, then the widget; later the Focus filter,
   push-to-start and the Watch.

## Tests

The app has no tests of its own, so as much as possible of each intent is
in ALifeKit and tested there, with the `StubServer` `URLProtocol` that
`ServerConnectionTests` uses.

- **ALifeKit**:
  - `AgentMatcherTests`: names with and without "the", case and accents,
    "engineer" for "a*life Engineer", prefixes, two close matches both
    returned best first, nothing for nonsense.
  - `AgentDirectoryTests`: the live roster; a `404` falls back to
    `/v1/sessions`; unreachable gives the cache marked with its time; no
    cache gives nothing; an agent that left is still found by id from the
    cache, but marked not on the lot.
  - `ErrandSenderTests`: uploads, then the message with the files' ids
    and a fresh id; a failed upload sends nothing; too big is refused
    before anything goes; `409` is `.waitingForYou`; a timeout is
    `.unreachable`; an older server's `202` without a body still gives an
    `Errand`, found by its text.
  - `TaskSummaryTests`: `cap` never gives more than eight words, for long
    tasks, one long word, paths, numbers, Markdown, quotes and several
    lines; it drops a dangling "and" or "the" where it cut; it leaves
    eight words or fewer as they are, bar the full stop and the capital;
    `fallback` drops "please", "could you" and the character's name and
    takes the first sentence; `make` takes a model's summary when there is
    one, caps a model's summary that is too long, and falls back for none
    or an empty one; it is never empty, even for a task of only "please".
  - `ErrandProgressTests`: a snapshot for each of sent, working (with
    helpers), waiting for you, waiting with auto approve on (still
    working), paused, stopped, finished with a reply, failed with an
    error, finished with a later message of yours after it, started over.
  - `ErrandStoreTests`: keeps the last 50, drops ones over a week old,
    survives a file it can't read.
  - `SharedStoresTests`: the address moves from the standard defaults
    once, with suites made for the test.
  - `AccessTokenTests`: every request `ALifeServerClient` makes carries
    `Authorization: Bearer …` when there is a token, the event streams and
    uploads included, and none without; a `401` puts `ServerConnection` in
    `.needsToken`, and setting the token connects; the in-memory store
    keeps a token per server address. (The keychain store itself needs a
    signed app, so it is tried by hand.)
  - `Message.shownSpeaker`: "You", "You, through Siri", "You, through the
    share sheet", the character's own name for its replies, and "You" for
    an origin this version doesn't know.
  - The wire: `SendMessageRequest` with and without `id` and `via`,
    `Message` with and without `via`, `SentMessage`,
    `AgentSummary`, `SessionState.about` present and missing,
    `ErrandActivityState` with its dates, `PushRoute` with `waiting` and
    `approval`, each round trip, and each decoding what older servers send.
- **Server**:
  - with `ALIFE_TOKEN` set, every `/v1` route answers `401` without the
    token or with a wrong one, and as before with it, the event streams
    included; `/health` answers either way and says `token_required`;
    without `ALIFE_TOKEN`, everything is open as now;
  - a message `via` Siri keeps its `via` in the conversation and the
    snapshot, and its turn carries the "misheard" note; one without `via`
    is as before;
  - a message with an id gets it; the same id again adds nothing and
    answers the same; the answer has `SentMessage`;
  - `GET /v1/agents` lists every character, follows the roster when one
    joins and leaves, and has `about` from the agents file;
  - `CastTests`: `about` read, optional, and in the shipped cast;
  - notifications carry their category; `waiting` is sent at once, once
    per approval, whether or not a front end follows, with the tool's name
    and not its input, never with auto approve on, and the job's
    `finished` still follows;
  - the Live Activity notifier, with a recording sender as the push tests
    have: updates on phase changes, throttled for tool changes, ends on
    finish, sends to the liveactivity topic.
- **By hand**, on a device and a Mac, at each phase: the actions in
  Shortcuts; Siri with and without the agent named, with Tailscale off,
  with a character waiting for you; on a locked iPhone, that Siri, a
  control and the Action button ask to unlock before anything is sent;
  the card after sending, with Apple Intelligence on and off, and that its
  summary is never more than eight words; a saved shortcut after its agent left;
  the build log's App Intents metadata step free of warnings; a server
  without a token, then with one before and after the device has it, and
  the intents and extensions reading it from the shared keychain group;
  a task from Siri showing as "You, through Siri"; later, Spotlight,
  Handoff, the Live Activity with the app closed, and Deny and Show from
  a locked iPhone.

## Docs

- `README.md`: the table of the app's files (the intents, entities,
  shortcuts, `AppRouter`, and later the extensions), and a new section,
  "Siri, Shortcuts and Spotlight", with the phrases and what each action
  does; and where to put the server's access token in Settings.
- `a-life-server/README.md`: `ALIFE_TOKEN` in Settings, a new "Access
  token" section (making one, setting it, putting it in the app, moving
  an existing setup over), the `Authorization` header and `401` at the top
  of the API, `token_required` on `/health`, the curl lines in "Try it
  without a front end", and "Keep it to yourself"; the API (`id` and `via`
  and the answer on `messages`, `via` on messages, `/v1/agents`,
  `/v1/live-activities`), the push section (categories, `waiting` at once,
  Live Activities and their topic), and `about` in "The agents file"; the
  Layout table for `AccessToken.swift` and `LiveActivityNotifier.swift`.
- `a-life-server/.env.example` for `ALIFE_TOKEN`.

## Milestones

Phase 1 goes in as a stack of pull requests, each cut from the one before,
that is merged as one:

1. **M1, `siri/1-ios-26`**: the move to iOS 26 and macOS 26 (deployment
   targets, CI's Xcode, README.md), and this plan.
2. **M2**: the server's access token, with its docs: `ALIFE_TOKEN`,
   `AccessTokenMiddleware`, `token_required` on `/health`, `.env.example`,
   `docker-entrypoint.sh` and the server's README.
3. **M3**: the access token in ALifeKit and the app: the client, the
   keychain store, `.needsToken`, the Settings field, and the pictures and
   the voice model loading with it.
4. **M4**: `via` on messages, the "misheard" note, and "You, through Siri".
5. **M5**: the ALifeClient pieces, with tests: `AppGroupServerURLStore`,
   `AgentDirectory`, `AgentMatcher`, `ErrandSender`, `Errand`, `TaskSummary`.
6. **M6**: the app's App Intents: `AgentEntity` and `AgentQuery`,
   `SendAgentOnTaskIntent`, `SentTaskSnippet`, `OnDeviceModel`,
   `OpenAgentIntent` and `AppRouter`, `ALifeShortcuts`, the App Group
   entitlements and the spoken names in `ALife-Info.plist`.

Phases 2 to 5 follow later.
