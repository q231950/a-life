# Plan: hand pictures, videos and files to the characters

## The problem

You can only type to a character. You can't show it a screenshot, a photo
of a sketch, a PDF or a log file. The person asked, in their words:

> Please make a plan for allowing media and file uploads to be handed to
> the agents. The items uploaded within a session should be listed where in
> the timeline when they were uploaded and a detail view should be
> presented like the sheet that comes up for showing permission request
> message content. The server should keep the items for as long as the
> session lasts. A clean up task should run for cleaning up dead session
> items when the server starts.

So:

- a way to pick pictures, videos and files in the conversation's message
  field and send them to the character you're talking to;
- each upload shown in the conversation at the point it was sent, in order
  with the messages, tool calls and requests;
- tapping one opens a sheet like `StepDetailView`, the one a tool call or a
  request opens, showing the item in full;
- the server keeps the files for as long as the conversation lasts, and
  throws away what belongs to dead conversations when it starts.

This plan was written against `7d10666` and carried out on `7363d81`, with
three additions the person asked for once they had read it: keep the files
of characters waiting for the usage limit, refuse files over 15 MB, and let
the characters hand files back for as long as the conversation lasts.

## What "as long as the session lasts" means here

A session in a*life is a character's, and never ends while the server runs;
what ends is its conversation. Start over (`ClaudeCharacter.reset`,
`SessionHub.startConversation`) drops it, and a restart of the server starts
every session afresh, since `SessionHub` keeps nothing on disk. The one
exception is a character waiting for the usage limit: `PendingContinues`
keeps its Claude Code session id in `continues.json` and carries on in it
after a restart.

So uploads belong to a conversation. They go when the conversation is
started over or the character is removed, and on start the server removes
every upload that doesn't belong to a conversation carried on through
`continues.json`.

## What happens now

- **Saying something.** The app's `ConversationView` (`ALife/AgentPanel.swift`)
  has a `TextField` and Send. `AgentSession.send(_:)` calls
  `ALifeServerClient.sendMessage(_:to:)`, a `POST /v1/sessions/:session/messages`
  with `SendMessageRequest { text }`. The route trims it, refuses it empty,
  and calls `SessionBackend.handleMessage(_:)`.
- **Telling Claude Code.** `ClaudeCharacter.say(_:as:)` emits
  `.message(Message(kind: .user, …))` and writes a stream-json `user` line
  whose `content` is a plain string. Claude Code also takes an array of
  content blocks there: `text` and `image` (base64) blocks.
- **The timeline.** `SessionState.conversation` is `[ConversationEntry]`:
  `.message`, `.toolUse` and `.approval`. Unknown entries are skipped when
  decoding, and unknown events become `.unknown` and are ignored, so new
  ones don't break older front ends. `ConversationHistory` draws a row per
  entry; tapping a tool use or approval sets `shownStep`, and
  `.sheet(item: $shownStep)` shows `StepDetailView` in a `NavigationStack`
  with the character's name as title, Done, and `.presentationDetents([.medium, .large])`.
- **Where the CLI works.** The character's workspace (the lot, the a*life
  checkout, or its project). Reading a file outside it asks for permission
  unless it's added with `--add-dir`.
- **What survives a restart.** Only what's in the state directory
  (`Players.stateDirectory`, `ALIFE_STATE_DIR`, `~/a-life-state`):
  `continues.json`, `usage.json`, `models.json`, `devices.json`.

## The change

### Shared model (ALifeKit, `ALifeAPI`)

- `Upload`: `id`, `filename`, `contentType` (MIME), `size` (bytes),
  `speaker` ("You", or the character's name for a file it hands back),
  `path` (where the character finds it on the server, so the detail sheet
  can say so) and `sharedAt`. `Upload.maxSize` is 15 MB (15 * 1024 * 1024
  bytes), shared by the server and the front ends.
- `SessionEvent.uploaded(Upload)`, travelling as `upload`.
- `ConversationEntry.upload(Upload)`, id `"upload-" + id`, encoded with
  `type: "upload"`. `SessionState.apply` appends it once, like a message.
- `SendMessageRequest` gains `attachments: [String]` (upload ids), empty by
  default and left out when empty, so older servers still read it.

### Server (`a-life-server`)

- **`UploadStore`**, an actor owning `<state dir>/uploads/`, or
  `ALIFE_UPLOADS_DIR` if set. Files go to
  `uploads/<character>/<conversation id>/<upload id>/<sanitised filename>`.
  It saves, looks up, deletes a conversation's folder, a character's folder,
  and sweeps.
- **Routes**, in `routes.swift` under `one`:
  - `POST /v1/sessions/:session/uploads`: the file as the raw body
    (streamed to disk, not collected in memory), the filename in a query
    item or `Content-Disposition`, the type from `Content-Type`. Refuses
    more than 15 MB with 413, from `Content-Length` or as soon as the
    stream passes it. Saves it for the
    current conversation and returns the `Upload`. Doesn't emit anything
    yet: an upload that's never sent shouldn't be in the timeline.
  - `GET /v1/sessions/:session/uploads/:upload`: the file, with its type,
    for the detail sheet. 404 once its conversation is gone.
  - `messages` accepts `attachments`, and takes a message with attachments
    but no text.
- **`SessionBackend.handleMessage(_:attachments:)`**. In `ClaudeCharacter.say`,
  for each attachment: emit `.uploaded(upload)` straight before the
  `.message`, so the timeline shows it where it was sent; then build the
  `content` array: an `image` block (base64) for PNG, JPEG, GIF and WebP up
  to Claude's size limit, so the character sees it at once, and for every
  attachment a line in the `text` block like
  `Attached: screenshot.png (image/png, 240 KB) at /…/uploads/…/screenshot.png`,
  so it can open, copy or run tools on any file, video included. With no
  text, the text block is only those lines. `DummyCharacter` emits the
  events and plays its script as before.
- **Reading the files.** `ClaudeCode.launch` adds `--add-dir` with the
  character's uploads folder, so Read works without a permission request.
- **Cleaning up.**
  - On Start over (`ClaudeCharacter.reset`, `DummyCharacter.reset`), after
    `hub.startConversation()`, delete the old conversation's folder.
  - When an agent is removed (`RemoveAgent.swift`), delete its folder.
  - On start, in `configure`, before the routes take requests: delete
    every conversation folder except those `continues.json` carries on. For
    that, `PendingContinues.Entry` gains an optional `conversation_id`, and
    a character carried on after a restart keeps that id for its uploads.
    Anything else in `uploads/` that isn't a folder we made is left alone
    and logged. Logs how much it freed.
  - Shutting down doesn't delete; the next start does.
- **Docker.** The uploads live in the state directory, which is already a
  volume, so nothing new is needed; `.env.example` and the READMEs mention
  `ALIFE_UPLOADS_DIR`. There is no setting for the limit. A reverse proxy
  in front may need its body size limit raised to 15 MB.

### Characters hand files back

Added once the person had read the plan: for the duration of the
conversation, a character can hand you files the same way.

- **Where.** Each conversation's folder,
  `uploads/<character>/<conversation>/`, is the one `--add-dir` gives its
  Claude Code, and has a `for-you` folder in it. Writing there is as
  writing in its own workspace: its permission mode decides whether it
  asks (`default` asks, `acceptEdits` doesn't, `plan` can't write at all).
- **How it's told.** In its system prompt, appended to its role with
  `--append-system-prompt`: "To hand a file to the person, save it in
  `<folder>/for-you`; it shows up in the conversation." The CLI starts
  afresh with each conversation, so the folder in it is always the
  current one.
- **When it's looked at.** After each tool result (the character's or a
  helper's) and at the end of each turn; never by polling. Each regular
  file found is moved in with the others, under an upload id of its own, as
  an `Upload` with the character's name as `speaker`, and emitted as
  `upload`, so it is in the timeline where it was saved. Moved, not copied,
  so nothing has to remember what was seen; the character is told to save
  a file finished, in one go, and to save it again for a new version.
  Folders, links and hidden files are left alone.
- **Too big.** A file over 15 MB is left where it is, logged, and the
  character is told once, at the start of whatever it is told next.
- **Showing it.** The same `GET` route, `UploadRow` and detail sheet, with
  "Builder shared"; `ShareLink` saves it.
- **Cleaning up.** As with your files: Start over, an agent leaving, and
  the start-up sweep, which keeps a waiting character's.
- The dummy characters hand nothing back.

### Client (ALifeKit, `ALifeClient`)

- `ALifeServerClient.upload(_ data: Data, filename:, contentType:, to:) -> Upload`
  (files are 15 MB at most, so `Data` will do), `uploadURL(_:in:)` and
  `uploadedFile(_:in:)` for the sheet to load from.
- `AgentSession.send(_ text: String, attachments: [PendingAttachment])`:
  uploads each, then sends the message with their ids. If an upload fails,
  nothing is sent and `lastError` says which file and why; the draft and
  the attachments stay. A file over 15 MB is refused before it is uploaded,
  with `lastError` naming it.

### App (`ALife/AgentPanel.swift`, and `ALife/Uploads.swift` for the new views)

- **Composer.** A paperclip button beside the field: a menu with Photos
  (`PhotosPicker`, pictures and videos) and Files (`fileImporter`, any
  type). Picked items show as chips above the field, with a thumbnail and
  an x to take one out. Send is enabled with text, attachments, or both,
  and is disabled while the character waits for an answer, as now.
  Pictures Claude can't look at as they are (another kind than PNG, JPEG,
  GIF or WebP, too big, or over 8000 pixels) are scaled down to a 1568
  pixel JPEG on the device before upload, and only count against the
  15 MB once they are; videos and files go as they are, and one over
  15 MB is refused before it is even read.
- **Timeline.** `UploadRow` in `ConversationHistory` for `.upload`: an icon
  by type (or a small thumbnail for pictures), the filename and size,
  "You shared" (or "Builder shared" for one handed back), as messages are.
  Tapping it sets `shownStep`.
- **Detail sheet.** `StepDetailView` gets an `.upload` case, so it keeps
  the same title, Done, detents and macOS size. It shows: a picture full
  width (zoomable); a video in `VideoPlayer`; a PDF in `PDFView`; text and
  code in the monospaced style `StepInput` uses; anything else as an icon,
  name, type and size. Under it, the size, when it was sent, where the
  character finds it on the server, and a `ShareLink` to save or share the
  file. When the conversation was started over, it says "This is no longer
  in the conversation." as it does for steps.

### Tests

- ALifeKit: `Upload` and the `upload` event and entry round trip; a
  `SessionState` built from events lists uploads in order between messages;
  a snapshot with an `upload` entry decodes in a version that skips it.
- Server: upload then message emits `upload` before `message`, and writes
  an `image` block plus a path line for a PNG and only a path line for a
  PDF; too big is 413; an unknown attachment id is 400; Start over removes
  the folder and the GET turns 404; the start-up sweep removes dead
  folders and keeps one `continues.json` carries on; a character carried on
  after a restart uses that conversation's folder; what a character saves
  in `for-you` is handed over, and one over 15 MB isn't, and it is told.

### Docs

- `README.md` (the AgentPanel row, a row for `Uploads.swift`, ALifeAPI and
  ALifeClient) and `a-life-server/README.md` (routes, the `upload` event
  and entry, the uploads folder, `ALIFE_UPLOADS_DIR`, cleanup, handing
  files back, `conversation_id` in `continues.json`).

## Open questions, resolved

- An upload is handed over only with Send: one turn per thing you say.
- The limit is a fixed 15 MB for every file, videos too, either way,
  with no setting; pictures count once scaled down.
- Characters hand files back, as described above.
- Waiting characters keep their files across a restart: `PendingContinues`
  remembers the conversation whose files the character has, the sweep
  keeps that conversation's folder, and the character carried on keeps
  using it, though the front ends see a new conversation (its event log
  starts afresh, so it can't be the same id without confusing clients
  that remember an older sequence number in it).
