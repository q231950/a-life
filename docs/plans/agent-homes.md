# Plan: a home of its own for every character

## The problem

The person asked whether the characters have memory files of their own,
and whether those survive a restart and an update (`git pull`, then
`docker compose up -d --build`). Then, in their words:

> Please make a plan for all agents having their own directory with their
> memory files and whatever they might want to keep over time. I don't like
> anything being part of the Claude installation because the model provider
> should be replaceable even though currently everything is tied to Claude
> code.

So:

- every character gets a directory of its own, its **home**, for its
  memories and anything else it wants to keep over time;
- the home belongs to a\*life, not to Claude Code: it lives where a\*life
  keeps its other things, in a plain format any model could read and write;
- what is particular to Claude Code stays in the part of the server that
  starts Claude Code, so another backend could use the same home as it is.

This plan was written against `fc31215`.

## What happens now

- **Memory is Claude Code's auto-memory.** Claude Code keeps it in
  `CLAUDE_CONFIG_DIR` (`~/.claude` on a Mac, `/home/alife/.claude` in the
  container, the `claude` volume), under `projects/<slug>/memory/`. The
  slug is the session's working directory with every character that isn't
  a letter or a digit turned into `-`, so `/home/alife/a-life-lot` becomes
  `-home-alife-a-life-lot`. `MEMORY.md` is an index, one line per memory,
  and each memory is a Markdown file with YAML front matter (`name`,
  `description`, and `metadata` with `type` (`user`, `feedback`, `project`
  or `reference`), the Claude Code session it came from and when it was
  changed). Claude Code puts the index into the system prompt of every
  session in that directory, **helpers included**.
- **So memory belongs to a folder, not a character.** `ClaudeCode.launch`
  starts each CLI in its character's workspace (`Workspace`: the lot, the
  a\*life checkout, or a project). A character with a project of its own,
  cloned into `ALIFE_PROJECTS_DIR/<id>`, has a folder, and so a memory, to
  itself. Everyone else shares:
  - the Builder, the Conservationist and the Team Lead all work in the lot
    folder, and share one memory;
  - the a\*life Engineer, and any agent with `works_in: a-life`, share the
    memory of the a\*life checkout's path. On the droplet today that is the
    built-in Engineer and a second engineer the Team Lead added, and the
    folder holds only the second engineer's memories, which the a\*life
    Engineer and its a\*life expert read at the start of every session;
  - on a Mac, the a\*life checkout's memory is also that of the person's
    own Claude Code sessions in the same checkout;
  - an agent whose `project` is a `path` shares with anyone else, or any
    session of the person's, in that directory.
- **What it outlasts.** It outlasts a restart and an update in Docker,
  since the `claude` volume is kept. It is lost if the `claude` volume is
  removed, if the checkout or a project moves (a new path is a new slug), or
  if a character's id changes and its project is cloned somewhere new.
- **Nothing in a\*life knows about it.** The server never reads, writes or
  mentions it, the READMEs only mention the `claude` volume for sessions,
  and Start over, `remove-agent` and the uploads sweep don't touch it.
- **Places a\*life already keeps things, for comparison.** The lot
  (`ALIFE_LOT_DIR`), the state (`ALIFE_STATE_DIR`: `continues.json`,
  `models.json` and so on, and `uploads/`), the projects
  (`ALIFE_PROJECTS_DIR`), the cast (`ALIFE_AGENTS_FILE`,
  `ALIFE_ADDED_AGENTS_FILE`), the voice (`ALIFE_VOICE_DIR`). In Docker each
  of them is a volume of its own, named for what it holds, under
  `/home/alife`.
- **How a character is given a folder today.** `ClaudeCharacter.arguments`
  adds `--add-dir` with the conversation's uploads folder and tells the
  character about it in a section appended to its role
  (`ClaudeCharacter.handingOver(in:)`). Writing there follows its
  permission mode, so the Builder (`default`) is asked about every file it
  hands back. Its helper's definition (`Helper.definition`, given with
  `--agents`) says nothing of the folder.

## The plan

### Where the homes live

- **A setting of its own, `ALIFE_HOMES_DIR`**, with a folder per character
  in it, named after its id: `ALIFE_HOMES_DIR/builder`,
  `ALIFE_HOMES_DIR/engineer` and so on. The name follows `ALIFE_PROJECTS_DIR`
  and `ALIFE_UPLOADS_DIR`, which also hold a folder per character.
- **Unless set, `~/a-life-homes`**, on a Mac and on Linux, as the lot,
  the state, the voice and the projects are in the home directory of
  whoever runs the server. It is made when the first home is.
- **In Docker, a volume of its own, `homes`**, at `/home/alife/a-life-homes`,
  made in the Dockerfile with the others so it starts out belonging to
  `alife`. Not a folder in `state`, though uploads are there, because:
  - `state` is the server's own bookkeeping, which can be thrown away to
    start afresh at little cost; the homes are what the characters have
    learnt, and shouldn't go with it;
  - the homes are worth backing up, restoring and moving on their own, such
    as copying the characters' memories from the droplet to a Mac;
  - every other kind of thing a\*life keeps has a volume named for it, so
    the table in What it keeps, and where stays easy to read.
- **Keyed by id, never by name or folder.** The id is what the server
  already keys a character by (URLs, `models.json`, `continues.json`,
  uploads, the projects' clones), and it doesn't change when a character
  is renamed, as the a\*life Engineer kept `engineer` when it was.

### What is in a home

```
a-life-homes/
  builder/
    HOME.md
    memory/
      MEMORY.md
      prefers-small-buildings.md
      ...
    notes/
      ...
  .departed/
    painter-2026-12-24/
      ...
```

- **`HOME.md`**, written by the server: a few lines of YAML, as the lot's
  buildings start, then a short paragraph saying what the home is, for the
  person who opens it.

  ```markdown
  ---
  id: builder
  name: Builder
  format: 1
  made: 2026-12-24
  brought_over: [claude-code:-home-alife-a-life-lot]
  ---
  # The Builder's home

  What the Builder keeps from one conversation to the next: its memories in
  memory/, with MEMORY.md as their index, and anything else in notes/.
  a*life gives it to the Builder whichever model plays it.
  ```

  `format` is there so a later server can tell an old home and bring it up
  to date. `name` is brought up to date when the server starts, if the
  character was renamed. `brought_over` says which old memories were
  brought into it (see Bringing the old memories over), so they are only
  brought over once. The server only ever writes the front matter, and
  leaves the rest of the file alone once it is there.
- **`memory/`**, the character's memories, in the same shape Claude Code's
  auto-memory has, which is a good one and makes bringing them over a copy:
  - `MEMORY.md`, the index: one line per memory, `- [Title](file.md): what
    it is about, in a few words`. Plain Markdown, no front matter. It is
    what the character is shown when it starts, so it is kept short.
  - one Markdown file per memory, with front matter:

    ```markdown
    ---
    name: prefers-small-buildings
    description: The person likes small buildings near the office, unless they say otherwise
    type: feedback
    updated: 2026-12-24
    ---
    ...
    ```

    `type` is one of `user` (about the person), `feedback` (how they want
    the work done), `project` (about the work under way) and `reference`
    (where to find things). Nothing in it is Claude Code's: no session ids,
    no `node_type`.
- **`notes/`**, anything else the character wants to keep: checklists,
  drafts, a log of what it did, things it found out. The server doesn't
  look inside; the character keeps its own order there.
- **Nothing of a\*life's own state goes in a home.** Models, avatars, who
  waits for the usage limit and the uploads stay in the state directory;
  the home is the character's, and the server only writes `HOME.md`.

### How a character is told about its home, and given it

The same for every character: the built-in ones, the agents file's and the
ones the Team Lead adds. There is no new field in the agents file; every
character has a home (see the open questions).

- **When it is made.** The server makes each character's home, with its
  `HOME.md` and an empty `memory/MEMORY.md`, when it makes the character's
  session (`makeSession` in `configure.swift`), for those there at the
  start and for each that joins later. Making one that is there already
  only brings `name` in `HOME.md` up to date. The dummy characters get
  homes too, since making one costs nothing and the dummies are for trying
  the server out, but their scripts don't use them.
- **What it is told**, in its system prompt, after its role, as the uploads
  section is now. Written by the provider-neutral part (`AgentHome`, below),
  so every backend says the same:

  > \# Your home
  >
  > You have a home of your own at `/home/alife/a-life-homes/builder`, which
  > nobody else uses, and which is kept when the server restarts or is
  > updated, and whichever conversation you're in. Keep what you want to
  > remember there. Start over and the next conversation starts from what's
  > in it.
  >
  > Your memories are in `memory/`, one Markdown file each, starting with a
  > few lines of YAML (`name`, `description`, `type`: user, feedback,
  > project or reference, and `updated`), and listed, one line each, in
  > `memory/MEMORY.md`, which is below. Remember what will help in a later
  > conversation: what the person told you about themselves and how they
  > like the work done, and what you learnt that isn't in your workspace.
  > Don't remember what the workspace says already, or what only matters
  > now. Change or delete a memory that has turned out wrong, and keep
  > `MEMORY.md` up to date with them, and short.
  >
  > Keep anything else you'd like to have later in `notes/`. You can read
  > and write in your home without asking.
  >
  > \## memory/MEMORY.md
  >
  > (the index, as it is when the session starts)

  The index is read when the CLI starts, and cut off after 200 lines (with
  a line saying so), as Claude Code does with its own. It isn't read again
  during the conversation: the character knows about the memories it writes
  there, since it wrote them.
- **Its helper is told too.** Each character's helper does most of the
  work, and today reads the same auto-memory. `Helper.definition` gets a
  shorter section at the end of its `prompt`: where the home is, that it
  is its character's, to read `memory/MEMORY.md` before it starts, and that
  it may add or change memories and notes there in the same way. (See the
  open questions about letting helpers write.)
- **Where it finds it, whatever it runs.** The session's environment has
  `ALIFE_HOME`, the home's path, alongside `ALIFE_CHARACTER` and
  `ALIFE_LOT_DIR`, so a script or a command it runs finds it too.
- **Access, for Claude Code.** In `ClaudeCharacter.arguments`:
  - `--add-dir <home>`, so the home counts as a working directory of the
    session's, for it and its helpers;
  - `--settings` with allow rules for the home, so reading and writing there
    is never asked about, whatever its permission mode:
    `{"permissions": {"allow": ["Read(//home/alife/a-life-homes/builder/**)",
    "Edit(//home/alife/a-life-homes/builder/**)"]}}` (Claude Code's rules
    for an absolute path start with `//`; `Edit` covers every tool that
    writes a file). Only the character's own home, never the homes folder.
  - **A backstop in the server.** Should Claude Code still ask
    (`can_use_tool`) about Read, Write, Edit or MultiEdit on a path in the
    home, `handleControlRequest` allows it straight away and emits no
    approval, so nobody is asked about a memory. The path is made absolute
    and standardised first, with links resolved, so `home/../lot` and a
    link out of the home are still asked about. This is a\*life's own
    rule, in the provider-neutral part, and works for any backend that asks
    the server about tools.
  - **`plan` mode.** A character in `plan` mode can't write at all, and the
    allow rules may not change that. It can still read its home. See the
    open questions.
- **Claude Code's auto-memory goes off**, for the characters' sessions
  only, so there is one place memories are kept and the character isn't
  told about two: `ClaudeCode.launch` sets `CLAUDE_CODE_DISABLE_AUTO_MEMORY=1`
  in the environment of each CLI it starts. The step that does it checks,
  against the Claude Code in the image, that this is the switch it reads;
  if not, `"autoMemoryEnabled": false` in the same `--settings` does it.
  The person's own sessions, on a Mac or with `claude` in the container,
  are left as they are. `CLAUDE.md` files in a workspace stay as they are:
  they belong to the project, not to a character.

### The seam between a\*life and Claude Code

What is a\*life's, and would serve another backend as it is, goes in files
that never mention Claude:

- **`AgentHomes.swift`**: `AgentHomes`, the folder of homes
  (`ALIFE_HOMES_DIR`), with `home(for: Character) throws -> AgentHome`
  (making it, or bringing `HOME.md` up to date), `depart(_ id:)` and
  `unclaimed(by cast:)`; and `AgentHome`, one character's home: `root`,
  `memory`, `index`, `notes`, `instructions(includingIndex:)` (the section
  above), `helperInstructions`, and `allowsWithoutAsking(path:)`. Plain
  Foundation, no Vapor and no actors needed, like `LotFiles`.
- **What a backend is handed.** A character's backend gets its `AgentHome`
  when it is made, as it gets its `UploadStore` now: `ClaudeCharacter` and
  `DummyCharacter` take `home: AgentHome?`. `SessionBackend` itself doesn't
  change; the home is a\*life's to give, not something the routes call.

What is Claude Code's stays in the two files that are about it:

- **`ClaudeCharacter.swift`**: turning the home into `--add-dir`, the
  `--settings` allow rules and the sections appended to the role and to
  the helper's prompt, and asking `AgentHome.allowsWithoutAsking` in
  `handleControlRequest`.
- **`ClaudeCode.swift`**: `ALIFE_HOME` and turning auto-memory off in the
  environment of each CLI, and the slug Claude Code gives a working
  directory, for bringing the old memories over.
- **`ClaudeMemoryImport.swift`**: bringing Claude Code's auto-memory into
  the homes, the one part that reads `CLAUDE_CONFIG_DIR`. It can be deleted
  once nobody has old memories left, without touching anything else.

A backend for another provider would take the same `AgentHome`, put
`instructions` into its system prompt however that provider takes one, give
its model file tools for the home, and ask `allowsWithoutAsking` before
asking you. The home, its format and the memories in it stay as they are.

### Bringing the old memories over

- **Which folders are whose.** For every character on the lot, the importer
  works out its working directory as `ClaudeCode.launch` would (the lot,
  the a\*life checkout, the project's directory or clone), and the slug
  Claude Code gives it, and looks for `CLAUDE_CONFIG_DIR/projects/<slug>/memory/`
  (`~/.claude` if `CLAUDE_CONFIG_DIR` isn't set). Several characters with
  the same working directory share one folder.
- **One character's folder** is copied into its home: each memory file with
  its front matter made plain (`name`, `description`, `type` from
  `metadata.type`, `updated` from `metadata.modified`; the session id and
  `node_type` left out), and `MEMORY.md` as it is.
- **A shared folder** is copied into the home of every character that
  shares it, since nothing says which of them wrote what: Claude Code
  records the session a memory came from, but its transcripts don't record
  the role a\*life appended, so the session can't be tied to a character.
  In each, the memories go in as they are, and the index gets a heading
  above them: "Brought over from the memory you shared with the
  Conservationist and the Team Lead. Delete the ones that aren't yours."
  Each character will meet the heading in its index and can tidy up after
  itself; the person can also tidy up by hand, or ask a character to.
- **When.** Once for each home, when it is made: a home made for a
  character that has a Claude Code memory folder brings it over, and says
  so in `HOME.md` (`brought_over`) and in the log. A home that is there
  already is never brought over into again, so a memory deleted from a
  home doesn't come back. Folders no character on the lot works in, such
  as one for an agent taken away or a directory of the person's own, are
  left alone, and listed once in the log.
- **By hand, to look first.** `ALifeServer import-memories` says, for each
  character, which folder it would bring over and whether it is shared,
  and changes nothing; `import-memories --confirmed` brings over into the
  homes that have none yet, as the server would when it starts. In Docker:
  `docker compose run --rm a-life import-memories`. It follows
  `remove-agent`'s pattern of saying first, then doing with `--confirmed`.
- **Nothing is deleted.** The old folders stay in `CLAUDE_CONFIG_DIR`, and
  nothing reads them once auto-memory is off. The READMEs say they can be
  deleted once the homes look right.
- **On a Mac**, the a\*life checkout's memory folder may be the person's
  own as well as the Engineer's. It is brought over like any shared folder,
  with the heading, and the README says to look through it.

### Renaming, leaving, and coming back

- **Renamed** (the same id, a new name): `HOME.md`'s `name` is brought up
  to date when its session is made. Nothing moves.
- **A new id** is a new character with an empty home. To keep the old
  memories, the person moves the folder before restarting:
  `mv ~/a-life-homes/old-id ~/a-life-homes/new-id`. The READMEs say so,
  and the server logs homes no character on the lot has, at every start,
  with how to do it.
- **Taken away by the Team Lead** (`remove-agent`, which the server sees as
  the agent leaving the `Team`): its home is moved to
  `.departed/<id>-<date>/`, not deleted, in the `left` handler in
  `configure.swift` beside the uploads. So an agent added later with the
  same id, who may be someone else, starts with an empty home, and the
  memories are still there to move back by hand. `remove-agent`'s message
  says where the home went.
- **Taken out of the agents file by hand**: the server doesn't see it
  leave, only that it isn't there at the next start, so its home stays
  where it is and is listed as unclaimed in the log. Put back with the same
  id, it finds its home again.
- **Built-in agents** never leave, so their homes are always there.
- **Start over** doesn't touch the home: that is what it is for.

### Backups, Docker and the docs

- **`docker-compose.yml`**: the `homes` volume at `/home/alife/a-life-homes`,
  with a comment ("What each character keeps: its memories and notes").
- **`Dockerfile`**: `/home/alife/a-life-homes` among the folders made for
  the volumes, and `ALIFE_HOMES_DIR` in the `ENV` with the others, and
  the comment above it.
- **`.env.example`**: nothing to set; a commented `ALIFE_HOMES_DIR` line
  like `ALIFE_UPLOADS_DIR`'s, saying somewhere else would be lost with the
  container.
- **`a-life-server/README.md`**:
  - Settings: a row for `ALIFE_HOMES_DIR`.
  - What it keeps, and where: a row for `homes`, and the `claude` row no
    longer says or implies that memories are there.
  - Updating: homes are kept, like the other volumes, and the first start
    of a server with homes brings the old memories over.
  - Backups: `homes` in the loop, and among the volumes you'd miss most.
  - Without Docker: the homes are in `alife`'s home, like the rest.
  - The characters: a section, "A home of its own", saying what this plan
    says, shorter: where it is, what is in it, that it is told, that it
    isn't asked about it, that it outlasts everything but being taken away,
    how the old memories were brought over, and renaming.
  - The Team Lead and the added agents: what happens to the home of one
    taken away.
  - The API: nothing changes.
  - Layout: rows for `AgentHomes.swift` and `ClaudeMemoryImport.swift`.
- **`README.md`**: the line or two about the server's files and settings,
  where they mention them.
- **`docs/architecture.md`**: in The server, a sentence that each
  character's home is a\*life's, not the model provider's, and that the
  backends are handed it.
- **The built-in agents' roles** (`builtin-agents.yaml`) don't change: the
  home section is added to every role by the server, so the roles don't
  repeat it, and nor does the Team Lead's recruiter need to write it into
  the agents it adds.

### Tests

In `a-life-server/Tests/ALifeServerTests`, in a new `AgentHomesTests.swift`
unless said otherwise, each with a temporary folder:

- **The homes.** A home is made with `HOME.md` (its id, name, `format: 1`)
  and an empty `memory/MEMORY.md`; making it again changes nothing but a
  new name; what is in `memory/` and `notes/`, and any text after
  `HOME.md`'s front matter, is left alone; `depart` moves it to
  `.departed/<id>-<date>`, and a second departure on the same day doesn't
  overwrite the first; `unclaimed` lists the homes no character in the
  cast has.
- **Inside or not.** `allowsWithoutAsking` is true for a file in the home
  and in `notes/`, and false for the homes folder, another character's
  home, `home/../lot/x`, a link in the home that points out of it, and a
  path that only starts with the same letters (`builder-2`).
- **What it is told.** `instructions` has the home's path and the index;
  an index over 200 lines is cut off, saying so.
- **The settings.** `ALIFE_HOMES_DIR` is read, `~` expanded, and
  `~/a-life-homes` used unless it is set (in `ConfigurationTests.swift`).
- **Claude Code** (in `ClaudeCharacterTests.swift`, with the stand-in
  launcher as the uploads tests have): the arguments have `--add-dir` with
  the home, `--settings` with the two allow rules for it and no other
  path, the role followed by the home section, and the helper's prompt
  followed by its own; a `can_use_tool` for Write in the home is allowed
  with no `approval.requested`, and one for Write on the lot, or out of the
  home through `..`, is still asked about. `ClaudeCode`'s environment
  (pulled out of `launch` as a function so it can be tested) has
  `ALIFE_HOME` and auto-memory turned off.
- **Bringing the old memories over** (`ClaudeMemoryImportTests.swift`, with
  a made-up `CLAUDE_CONFIG_DIR`): the slug of `/home/alife/a-life-lot` is
  `-home-alife-a-life-lot`; a character's own folder is copied with its
  front matter made plain; a shared folder goes to each character sharing
  it, under the heading naming the others; a home that is there already
  gets nothing; folders nobody works in are left and reported; nothing in
  `CLAUDE_CONFIG_DIR` is changed or deleted; without `--confirmed` nothing
  is written.
- **Leaving** (in `TeamTests.swift`): an added agent taken away has its
  home moved to `.departed`; a built-in agent's and the agents file's homes
  are never moved.
- The shipped cast still reads (`ShippedCast.swift`), unchanged.

Not to be run here: the hardware is too weak. `LiveClaudeCodeTests` with
`ALIFE_LIVE_CLAUDE=1`, run once by the person on their Mac, is the way to
see that Claude Code reads the auto-memory switch and the allow rules
(see step 3).

## Steps

Each step is a pull request of its own, and leaves the server working.

1. **Homes on disk.** `AgentHomes.swift`; `ALIFE_HOMES_DIR` and its
   default; `configure.swift` makes each character's home when it makes its
   session and logs unclaimed homes; the `homes` volume, the Dockerfile and
   `.env.example`; the tests for the homes, inside or not, and the setting;
   Settings, What it keeps, and where, Backups and Layout in the server's
   README. The characters aren't told yet, so nothing they do changes.
2. **Bringing the old memories over.** `ClaudeMemoryImport.swift`, the
   `import-memories` command, and bringing over into each home as it is
   made; the import tests; Updating and the command in the server's README.
   Still nothing the characters do changes, and the person can look at
   their homes, and tidy the shared memories, before step 3.
3. **The characters live in their homes.** The home handed to
   `ClaudeCharacter` and `DummyCharacter`; the role's and the helper's
   sections, `--add-dir`, `--settings`, `ALIFE_HOME` and the backstop in
   `handleControlRequest`; auto-memory off. The Claude Code tests; the
   section A home of its own in the server's README; `docs/architecture.md`.
   This is the switch from one source of memory to the other, so both go in
   together. Before it is merged, the person runs `LiveClaudeCodeTests` once
   on their Mac, with a test added there that a character writes a memory
   in its home without an approval, and that nothing appears under
   `projects/<slug>/memory`.
4. **Leaving.** Moving a departed agent's home to `.departed`,
   `remove-agent`'s message, the Team Lead section of the README, and the
   `TeamTests`.

Later, and not part of this plan: showing a character's memories in the
app (a read-only list under its conversation, from a new route), and
editing them there.

## Open questions

Each with what I'd recommend.

1. **The setting's name.** `ALIFE_HOMES_DIR` or `ALIFE_AGENTS_HOME_DIR`?
   *Recommended:* `ALIFE_HOMES_DIR` and `~/a-life-homes`, which read like
   `ALIFE_PROJECTS_DIR` and `~/a-life-projects` beside them.
2. **A volume of its own, or a folder in `state`?** *Recommended:* a volume
   of its own, `homes`, for the reasons under Where the homes live. A
   folder in `state` would need no change to `docker-compose.yml`, but
   would tie the characters' memories to the server's bookkeeping.
3. **Can every character opt out?** A `home: false` in the agents file
   would let an agent run without one. *Recommended:* no, not now: a home
   costs nothing until it is used, and a field means changes to `Cast`,
   `CastTests`, `agents.yaml` and the README for no one who needs it yet.
4. **Do helpers write to the home, or only read it?** *Recommended:* both,
   as they read and write the auto-memory now. A helper that has to tell
   its character to remember something for it loses what it learnt
   whenever the character doesn't bother.
5. **Characters in `plan` mode.** If Claude Code's `plan` mode refuses
   writes despite the allow rules, they can't remember anything.
   *Recommended:* let them read only, and say so in their home section, and
   have step 3 check what `plan` mode does. None of the built-in agents
   uses it.
6. **Shared memories: copied to everyone, or to nobody until the person
   says?** *Recommended:* copied to everyone who shared them, under the
   heading, since losing a memory is worse than a character seeing one
   that isn't its own for a while, which is how it is today. The dry run
   of `import-memories` lets the person see it first.
7. **Bring over on its own at start, or only by the command?**
   *Recommended:* on its own, once for each home, so an update is all it
   takes, with the command for looking first and for a server that was
   running when the homes came.
8. **Departed homes: kept for ever, or cleared after a while?**
   *Recommended:* kept until the person deletes them; they are small, and
   memory is hard to make again.
9. **History.** Each home could be a git repository the server commits to
   after each turn, so a memory deleted by mistake can be got back.
   *Recommended:* not now. The backups cover it, and it would mean the
   server running git in every home.
10. **The old memory folders.** Delete them once brought over?
    *Recommended:* no: leave them in `CLAUDE_CONFIG_DIR`, which nothing
    reads any more, and tell the person they can delete them.

## Done when

- Every character has a home in `ALIFE_HOMES_DIR` (the `homes` volume in
  Docker), named after its id, with `HOME.md`, `memory/MEMORY.md` and
  `notes/`, that outlasts a restart, an update and Start over.
- Each character and its helper are told about their home, and shown its
  index, whichever model plays them, and read and write in it without
  being asked.
- Nothing new is written under `CLAUDE_CONFIG_DIR/projects/*/memory`, and a
  character is told about one memory, not two.
- The memories that were there are in the homes, those that were shared in
  every home that shared them, marked as such.
- An agent taken away leaves its home in `.departed`; an agent renamed
  keeps its home.
- The Claude Code specifics are in `ClaudeCharacter.swift`, `ClaudeCode.swift`
  and `ClaudeMemoryImport.swift`; the homes and their format in
  `AgentHomes.swift`, which doesn't mention Claude.
- The tests above pass, and the READMEs and `docs/architecture.md` say how
  it is.
