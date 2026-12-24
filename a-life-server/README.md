# a-life-server

The backend the a*life front ends talk to. It is a [Vapor](https://vapor.codes) server meant to run on your own Mac, or on a Linux server of your own (see [Run it on a server](#run-it-on-a-server)), and be reached over [Tailscale](https://tailscale.com).

It holds one session per character on the lot. **Each character is a Claude Code session of its own**, run by the Claude Code installed where the server runs: its conversation, what it is doing, the helpers (subagents) it has sent off, and any tool call it is waiting on you to allow. Front ends follow every session over a stream of events, and talk to each character directly. No character coordinates the others; that's up to you.

The characters work on a *lot*: a directory they share, `~/a-life-lot` unless you say otherwise. The Builder's buildings and the Conservationist's beds are Markdown files in it, and the server sends the front ends what stands where, so a restaurant the Builder builds appears on the lot in the app. See [The lot](#the-lot). The a\*life Engineer works on a\*life itself instead, in your a\*life checkout. See [The characters](#the-characters).

If you'd rather not spend tokens, the server can also run dummy characters that play a short script. See [The dummy characters](#the-dummy-characters).

## Architecture

### Who talks to whom

The front ends never talk to Claude themselves. They talk to the server, over HTTPS on your tailnet, and the server runs one Claude Code CLI per character, which talks to the Anthropic API on your Claude subscription. Everything a character does comes back to the front ends as events on its session's stream.

```mermaid
flowchart TB
    subgraph fronts["Front ends, on your devices"]
        app["a*life app, iOS or macOS<br/>ALifeClient: ServerConnection,<br/>an AgentSession per character"]
        curl["curl, or any HTTP client"]
    end

    serve["tailscale serve<br/>HTTPS on your tailnet"]

    subgraph alife["a-life-server, Vapor, on 127.0.0.1:8080"]
        routes["routes.swift<br/>/v1/init, /v1/sessions/..., /v1/sessions/events, /v1/lot, /v1/usage,<br/>/v1/models, /v1/avatars, /v1/voice/..."]
        hub["SessionHub, one per character<br/>event log, snapshot, open streams"]
        team["Team<br/>who is on the lot, live"]
        character["ClaudeCharacter, one per agent<br/>built in, in agents.yaml or added"]
        lothub["LotHub<br/>looks at the lot every second"]
        usagehub["UsageHub<br/>the 5-hour usage window"]
        models["ModelCatalog and ModelChoices"]
        avatars["AvatarCatalogue and AvatarChoices"]
    end

    subgraph claudes["Claude Code, one process per character"]
        cli["claude --print<br/>--input-format stream-json<br/>--output-format stream-json<br/>--permission-prompt-tool stdio<br/>--permission-mode<br/>--append-system-prompt, its role<br/>--agents, its helper<br/>--model<br/>--resume"]
        helper["its helper, a subagent,<br/>in the same process"]
    end

    anthropic["Anthropic API<br/>your subscription's OAuth token,<br/>or the Mac's Claude Code login"]

    subgraph disk["Files where the server runs"]
        lot["the lot, ALIFE_LOT_DIR<br/>buildings/, garden/, lot.md"]
        repos["the a*life Engineer's checkout, ALIFE_REPO_DIR<br/>the project clones, ALIFE_PROJECTS_DIR"]
        state["ALIFE_STATE_DIR<br/>continues.json, usage.json, models.json, avatars.json, devices.json, blueprints.json"]
        cast["agents.yaml, ALIFE_AGENTS_FILE<br/>your own agents, which only you edit"]
        added["added-agents.yaml, ALIFE_ADDED_AGENTS_FILE<br/>the agents the Team Lead adds"]
        overrides["agent-overrides.yaml, ALIFE_AGENT_OVERRIDES_FILE<br/>the Team Lead's changes to the built-in agents and yours"]
        voice["the voice model, ALIFE_VOICE_DIR"]
        claudedir["~/.claude<br/>Claude Code's settings and sessions"]
    end

    app -->|"HTTPS: requests, and server-sent events back"| serve
    curl --> serve
    serve -->|"HTTP to 127.0.0.1:8080"| routes
    routes -->|"messages, approvals, interrupt,<br/>auto approve, model, reset"| character
    routes <-->|"snapshots, and the /events streams"| hub
    character -->|"hub.emit, one event per thing that happens"| hub
    routes <-->|"/v1/lot and its stream"| lothub
    routes <-->|"/v1/usage and its stream"| usagehub
    routes --> models
    routes -->|"/v1/voice/..."| voice
    character -->|"the five_hour window of each rate_limit_event"| usagehub
    character <-->|"stream-json, one message per line,<br/>on its stdin and stdout"| cli
    models -.->|"initialize, for the models' versions"| cli
    cli --- helper
    cli -->|"HTTPS"| anthropic
    helper -->|"writes buildings and beds"| lot
    lothub -->|"reads buildings/ and garden/, writes lot.md"| lot
    cli -->|"works in the lot, a*life or a project"| repos
    cli --> claudedir
    character --> state
    usagehub --> state
    models --> state
    builtin["the built-in agents,<br/>in the server itself"] -->|"always there"| team
    cast -->|"read once at the start"| team
    added -->|"read at the start,<br/>and watched: agents join<br/>and leave the lot as it changes"| team
    overrides -->|"laid over the built-in agents and yours,<br/>and watched: a changed agent<br/>comes back as it is now"| team
    team -->|"a session for each agent"| character
    team -->|"the roster, on /v1/sessions/events"| routes
    cli -->|"the recruiter runs add-agent, edit-agent<br/>and remove-agent, which write to it"| added
    cli -->|"the recruiter runs edit-agent<br/>and reset-agent, which write to it"| overrides
```

- **The front ends** use `ALifeClient`: a `ServerConnection` reads `GET /v1/init` to take on who is on the lot and everything as it is now in one go, opens one event stream per session, and follows `/v1/lot/events` and `/v1/usage/events` too. Each character is an `AgentSession`, which sends what you say and your answers as plain HTTP requests. See [The API](#the-api).
- **The server** keeps a `SessionHub` per character, which holds its events and sends them to every stream that's open, and a backend per character that plays it: `ClaudeCharacter`, or the [dummies](#the-dummy-characters). A `Team` keeps who is on the lot, and lets agents the Team Lead adds join it, ones it changes come back as they are now, and ones it takes away leave it, while the server runs. See [How it fits together](#how-it-fits-together).
- **Each character** is a `claude` process of its own, started with the first thing you say to it, in the directory it works in, and kept running between turns. Its helper is a subagent in that same process, defined with `--agents`. When a CLI has stopped, the next thing you say starts it again with `--resume`, in the same Claude Code session. See [The characters](#the-characters).
- **The files** are all where the server runs: the lot the characters build and plant on, which `LotHub` reads every second; the checkouts and clones they work in; what the server remembers between starts; the agents file, the added agents file and the overrides file; the voice model; and Claude Code's own sessions.

### One round trip

Here you tell the Builder to build a restaurant. It sends its construction worker off, which asks before it writes the building, you allow it, and the restaurant appears on the lot. Every arrow back to the app is an event on one of the streams it follows.

```mermaid
sequenceDiagram
    autonumber
    actor You
    participant App as a*life app, ALifeClient
    participant Routes as routes.swift
    participant Builder as ClaudeCharacter, the Builder
    participant Hub as SessionHub, builder
    participant CLI as the Builder's claude CLI
    participant API as Anthropic API
    participant Lot as the lot directory
    participant LotHub
    participant Usage as UsageHub

    App->>Routes: GET /v1/init
    Routes-->>App: every session, the lot and the usage, as they are
    App->>Routes: GET /v1/sessions/builder/events?after=n&conversation=id
    App->>Routes: GET /v1/lot/events and GET /v1/usage/events
    Note over App,Routes: The streams stay open, with a ping every 15 seconds

    You->>App: Build me a restaurant
    App->>Routes: POST /v1/sessions/builder/messages with the text
    Routes->>Builder: handleMessage
    Routes-->>App: 202 Accepted
    Builder->>Hub: message from You, session.status running
    Hub-->>App: message, session.status running
    Builder->>CLI: starts it if it isn't running, with --resume if it ran before
    Builder->>CLI: a user message, on its stdin
    CLI->>API: the conversation so far
    API-->>CLI: a call to the Agent tool, subagent_type construction-worker
    CLI-->>Builder: an assistant message with that tool_use, on its stdout
    Builder->>Hub: tool.used, subagent.started, session.activity agent
    Hub-->>App: subagent.started, and a sheep pops up in the Builder's room

    Note over CLI,API: The construction worker runs in the same CLI and calls the model itself
    CLI-->>Builder: control_request can_use_tool, Write buildings/restaurant.md
    Builder->>Hub: approval.requested, session.status idle requires_action
    Hub-->>App: approval.requested, and a ! over the Builder
    App->>You: Allow or Deny
    You->>App: Allow
    App->>Routes: POST /v1/sessions/builder/approvals/{approval id} with allow true
    Routes->>Builder: decide
    Routes-->>App: 202 Accepted
    Builder->>CLI: control_response with behavior allow
    Builder->>Hub: approval.resolved allowed, session.status running
    Hub-->>App: approval.resolved, session.status running

    CLI->>Lot: writes buildings/restaurant.md
    loop every second
        LotHub->>Lot: reads buildings/ and garden/, writes lot.md
    end
    LotHub-->>App: lot, and the restaurant appears

    CLI-->>Builder: the Agent call's tool_result
    Builder->>Hub: subagent.finished
    Hub-->>App: subagent.finished, and the sheep pops
    CLI->>API: the conversation, with the construction worker's report
    API-->>CLI: the Builder's reply
    CLI-->>Builder: an assistant message with the text
    Builder->>Hub: message from the Builder
    Hub-->>App: message
    CLI-->>Builder: rate_limit_event, with unifiedWindows
    Builder->>Usage: record, the five_hour window
    Note over Usage: kept in usage.json
    Usage-->>App: usage
    CLI-->>Builder: result
    Builder->>Hub: session.status idle end_turn
    Builder->>CLI: control_request get_context_usage
    CLI-->>Builder: control_response, how full the session is
    Builder->>Hub: session.context
    Hub-->>App: session.context
```

Claude Code writes a `rate_limit_event` whenever what it knows about the limits changes, which is on every turn, so the usage can arrive at any point in a turn, not only at the end. With auto approve on, nobody is asked: the server answers `can_use_tool` itself, straight after `approval.requested`, so steps 19 to 23 don't happen, the session stays `running`, and the approval is resolved as `auto_approved`. The table in [The characters](#the-characters) has the rest of how Claude Code's messages become events.

### On a droplet

This is the setup in [Run it on a server](#run-it-on-a-server): a DigitalOcean droplet, with the server in a Docker container, shared with your tailnet by `tailscale serve`. The container publishes its port on the droplet's `127.0.0.1` only, so nothing reaches the server but what comes in through Tailscale.

```mermaid
flowchart TB
    subgraph tailnet["Your tailnet: the trust boundary. Whoever is in it can drive the characters"]
        phone["iPhone or iPad<br/>a*life app"]
        mac["Mac<br/>a*life app"]

        subgraph droplet["DigitalOcean droplet, Ubuntu LTS"]
            tailscaled["tailscaled, signed in to your tailnet<br/>tailscale serve --bg 8080<br/>https://my-droplet.my-tailnet.ts.net"]
            loopback["127.0.0.1:8080 on the droplet<br/>the only port docker-compose.yml publishes"]
            envfile[".env, chmod 600<br/>CLAUDE_CODE_OAUTH_TOKEN, GITHUB_TOKEN,<br/>GIT_AUTHOR_NAME and the like, ALIFE_REPO_URL"]

            subgraph container["Docker container a-life: user alife, never root, init: true, restart: unless-stopped"]
                entry["deploy/docker-entrypoint.sh<br/>git gets GITHUB_TOKEN for github.com<br/>from a credential helper,<br/>clones ALIFE_REPO_URL the first time,<br/>copies agents.yaml, your own agents, the first time"]
                server["ALifeServer serve<br/>--hostname 0.0.0.0 --port 8080"]
                clis["a claude CLI per character<br/>Claude Code from npm, on Node,<br/>with Swift for swift build and swift test"]
            end

            subgraph volumes["Docker volumes, in /home/alife"]
                vlot["lot: a-life-lot<br/>buildings/, garden/, lot.md"]
                vstate["state: a-life-state<br/>continues.json, usage.json, models.json, avatars.json, devices.json, blueprints.json"]
                vvoice["voice: a-life-voice<br/>from fetch-voice.sh"]
                vprojects["projects: a-life-projects<br/>the projects' clones"]
                vcheckout["checkout: a-life<br/>the a*life Engineer's checkout"]
                vcast["cast: a-life-cast<br/>agents.yaml, added-agents.yaml, agent-overrides.yaml"]
                vhomes["homes: a-life-homes<br/>each character's home"]
                vclaude["claude: .claude<br/>CLAUDE_CONFIG_DIR, Claude Code's sessions"]
            end
        end
    end

    internet["The internet"]
    anthropic["Anthropic API"]
    github["GitHub"]

    phone -->|"HTTPS over Tailscale"| tailscaled
    mac -->|"HTTPS over Tailscale"| tailscaled
    tailscaled -->|"HTTP"| loopback
    loopback --> server
    envfile -.->|"env_file"| container
    entry -->|"then runs"| server
    server <-->|"stream-json"| clis
    server --- vlot
    server --- vstate
    server --- vvoice
    server --- vcast
    server --- vhomes
    clis --- vlot
    clis --- vcheckout
    clis --- vprojects
    clis --- vclaude
    clis -->|"HTTPS, with CLAUDE_CODE_OAUTH_TOKEN"| anthropic
    clis -->|"git fetch and push, and gh, with GITHUB_TOKEN"| github
    entry -->|"git clone"| github
    server -->|"git clone of the projects"| github
    internet -.->|"SSH only, behind a cloud firewall.<br/>Port 8080 is never published"| droplet
```

- **The trust boundary is your tailnet.** The server has no login, only [device tokens](#device-tokens): any device with one that can reach `https://my-droplet.my-tailnet.ts.net` can tell the characters what to do and answer their approvals, and so run commands in the container, on your subscription and with your GitHub token. That's why the port is published on `127.0.0.1` only, and why it is `tailscale serve`, and `tailscale funnel` only for a device that can't join the tailnet, which leaves the device tokens as the only guard. See [Keep it to yourself](#keep-it-to-yourself) and [Open it to the internet with Funnel](#open-it-to-the-internet-with-funnel).
- **Inside the container** the server listens on `0.0.0.0`, which only Docker's port mapping can reach. `init: true` reaps whatever the characters' Claude Code sessions leave behind. The container has the Swift toolchain in it, so the characters can build and test the Swift packages they work on, as long as those build on Linux.
- **Going out**, the droplet only talks to the Anthropic API, for the characters' calls to the model, and to GitHub, for the a\*life Engineer's checkout and the projects' clones, and whatever else the characters fetch or push.
- **What matters is on the volumes**, so a new image keeps it. See [What it keeps, and where](#what-it-keeps-and-where).

[Without Docker](#without-docker) it is the same picture without the container: the server runs under systemd as the user `alife`, on `127.0.0.1:8080`, with its settings in `/home/alife/a-life.env` and its files in `alife`'s home.

### On your Mac

On your own Mac, the server runs natively with `swift run ALifeServer`, on your Claude Code login, or in Docker with the same `docker-compose.yml` and a `.env` with your token. The app on the same Mac, or the iOS Simulator, uses `http://localhost:8080` without Tailscale; your other devices come in through `tailscale serve`, as they would to a droplet.

```mermaid
flowchart LR
    subgraph tailnet["Your tailnet: the trust boundary"]
        phone["iPhone or iPad<br/>a*life app"]

        subgraph mac["Your Mac"]
            localapp["a*life app on macOS,<br/>or in the iOS Simulator"]
            ts["tailscale serve --bg 8080<br/>https://my-mac.my-tailnet.ts.net"]
            port["127.0.0.1:8080"]

            subgraph either["Either"]
                native["swift run ALifeServer<br/>with your Claude Code login,<br/>in ~/a-life-lot, ~/a-life-state, ~/a-life-voice,<br/>~/a-life-projects and your a*life checkout"]
                docker["docker compose up -d<br/>with CLAUDE_CODE_OAUTH_TOKEN in .env,<br/>and the files on Docker's volumes"]
            end

            clis["a claude CLI per character"]
        end
    end

    anthropic["Anthropic API"]

    localapp -->|"http://localhost:8080"| port
    phone -->|"HTTPS over Tailscale"| ts
    ts -->|"HTTP"| port
    port --> native
    port --> docker
    native <-->|"stream-json"| clis
    docker <-->|"stream-json"| clis
    clis -->|"HTTPS"| anthropic
```

Natively, the a\*life Engineer works in the checkout you ran `swift run` in, and the Team Lead's added agents and its changes to the others are in `added-agents.yaml` and `agent-overrides.yaml` in your state directory; in Docker, both are on the container's volumes, as on a droplet. Either way the server listens on `127.0.0.1`, which only this Mac can reach, until `tailscale serve` shares it with your tailnet. See [Make it reachable over Tailscale](#make-it-reachable-over-tailscale).

## Run it

You need Swift 6 (Xcode 16 or later) on macOS 14 or later, or Swift 6 on Linux, and [Claude Code](https://code.claude.com) installed and logged in: `claude` in a terminal should start a session. The characters use that login and its settings, each on the model the [agents file](#the-agents-file) gives it (which the app's model picker can change), and what they do counts towards your usage like any other Claude Code session.

```sh
cd a-life-server
swift run ALifeServer
```

The server finds the `claude` command on your `PATH`, or where its installer puts it, and says which one it uses and where the lot is when it starts. It starts a character's session with the first thing you say to it.

The server listens on `http://127.0.0.1:8080`, which only this Mac can reach. Check it:

```sh
curl http://127.0.0.1:8080/health
# {"status":"ok","token_required":true}
```

Everything else needs a [device token](#device-tokens), and until there is one the server refuses every request but `/health`, and says so when it starts. Add one for each device that uses the server, and put it in that device's Settings:

```sh
swift run ALifeServer add-device mac
```

To use another port: `swift run ALifeServer serve --port 9000`.

### Try it without a front end

curl needs a [device token](#device-tokens) too. Make one for it, and keep it in your shell as `DEVICE_TOKEN` (not `ALIFE_TOKEN`, which the server won't start with):

```sh
swift run ALifeServer add-device curl
export DEVICE_TOKEN=…   # the token it printed
```

See who is on the lot:

```sh
curl -H "Authorization: Bearer $DEVICE_TOKEN" http://127.0.0.1:8080/v1/sessions
```

In one terminal, follow the Builder's session:

```sh
curl -N -H "Authorization: Bearer $DEVICE_TOKEN" http://127.0.0.1:8080/v1/sessions/builder/events
```

In another, tell the Builder what to do, then answer the approval it asks for:

```sh
curl -X POST -H "Authorization: Bearer $DEVICE_TOKEN" http://127.0.0.1:8080/v1/sessions/builder/messages \
  -H 'Content-Type: application/json' -d '{"text":"Build me an office"}'

# the Builder sends its construction worker off (subagent.started), which
# asks before it writes buildings/office.md; look up the approval's id ...
curl -H "Authorization: Bearer $DEVICE_TOKEN" http://127.0.0.1:8080/v1/sessions/builder

# ... and allow it
curl -X POST -H "Authorization: Bearer $DEVICE_TOKEN" http://127.0.0.1:8080/v1/sessions/builder/approvals/<id> \
  -H 'Content-Type: application/json' -d '{"allow":true}'
```

The Conservationist's session is at `/v1/sessions/conservationist`, and carries on independently. Ask it to plant something or put out animals and it sends its keeper off.

See what stands on the lot, and follow it as it changes:

```sh
curl -H "Authorization: Bearer $DEVICE_TOKEN" http://127.0.0.1:8080/v1/lot
curl -N -H "Authorization: Bearer $DEVICE_TOKEN" http://127.0.0.1:8080/v1/lot/events
```

### Settings

All optional, as environment variables:

| Variable | What it does |
|---|---|
| `ALIFE_TOKEN` | Retired: the one shared token the server used to have. The server won't start while it is set (and not empty), and says how to move to [device tokens](#device-tokens). |
| `ALIFE_LOT_DIR` | The directory the characters work in, and whose buildings and beds the front ends show. `~/a-life-lot` unless set; it is made if it isn't there. The dummy characters don't change it, but the front ends still show what's on it. |
| `ALIFE_REPO_DIR` | The a\*life checkout the a\*life Engineer works in. The checkout the server was built from unless set. See [The a\*life Engineer and the a\*life checkout](#the-alife-engineer-and-the-alife-checkout). |
| `ALIFE_CLAUDE_PATH` | The `claude` command, if the server doesn't find it by itself on the `PATH`, in `~/.local/bin`, `/opt/homebrew/bin`, `/usr/local/bin`, `/usr/bin` or npm's global `bin`. |
| `ALIFE_BACKEND` | `claude` (the default), or `dummy` for the scripted dummies. |
| `ALIFE_AGENTS_FILE` | Your own agents: the characters you want on the lot all the time, besides the built-in ones. Only you edit it; the Team Lead never writes to it and can't take its agents away (its changes to them go in `ALIFE_AGENT_OVERRIDES_FILE`). It needn't be there, or list any agents. Set it to a file of your own, such as `~/.config/a-life/agents.yaml`, to keep it outside the checkout. Unless set, [`Sources/ALifeServer/agents.yaml`](Sources/ALifeServer/agents.yaml) in the checkout the server was built from, or the copy the server ships with if that checkout is gone. See [The agents file](#the-agents-file). |
| `ALIFE_ADDED_AGENTS_FILE` | The agents the Team Lead adds, and takes away again, written as the agents file is. The server watches it, so they join and leave the lot as it changes. `added-agents.yaml` in `ALIFE_STATE_DIR` unless set (in Docker, in the `cast` volume). See [The Team Lead and the added agents](#the-team-lead-and-the-added-agents). |
| `ALIFE_AGENT_OVERRIDES_FILE` | The Team Lead's changes to the built-in agents and to yours, only the fields it changed, by agent id, which the server lays over them, so neither the built-in agents nor your agents file are ever written. The server watches it, so a changed agent comes back as it is now. `agent-overrides.yaml` in `ALIFE_STATE_DIR` unless set (in Docker, in the `cast` volume). See [The Team Lead and the added agents](#the-team-lead-and-the-added-agents). |
| `ALIFE_VOICE_DIR` | The voice model the server offers the front ends, for the characters to speak with. `~/a-life-voice` unless set. See [Voices](#voices). |
| `ALIFE_STATE_DIR` | Where the server keeps what it remembers between starts: the characters waiting for the usage limit to reset, in `continues.json`, the last usage reading, in `usage.json`, the models chosen in the app, in `models.json`, the avatars chosen in the app, in `avatars.json`, the devices registered for notifications, with the server's own id, in `devices.json`, the blueprints on the lot, in `blueprints.json`, and the [device tokens](#device-tokens), in `device-tokens.json`, with when each was last used, in `device-tokens-last-used.json`. `~/a-life-state` unless set; it is made when there is something to keep. See [The usage limit](#the-usage-limit). |
| `ALIFE_UPLOADS_DIR` | Where the files handed over in the conversations are kept, both ways, for as long as each conversation lasts: a folder per character, with a folder per conversation in it. `uploads` in `ALIFE_STATE_DIR` unless set. See [Files in the conversations](#files-in-the-conversations). |
| `ALIFE_PROJECTS_DIR` | Where the server clones the projects that are git repositories, one directory per character, named after its id (with a clone of each repository in it, for a project of several). `~/a-life-projects` unless set. See [A character for another project](#a-character-for-another-project). |
| `ALIFE_HOMES_DIR` | Where each character's home is: a folder of its own, named after its id, for what it keeps from one conversation to the next, with `HOME.md`, which says whose it is, its memories in `memory/` (with `MEMORY.md` as their index) and anything else in `notes/`. The server makes a character's home when it makes its session, and leaves what is in it alone, but for the name in `HOME.md`, which it brings up to date when a character is renamed; it lists in the log the homes no character on the lot has, such as one whose id changed, which you can move to its new id while the server is stopped. When it makes a home, it brings over the memories Claude Code kept for the character before (see [Updating](#updating)). `~/a-life-homes` unless set; it is made when the first home is. Each character is told about its home and reads and writes in it without asking: see [A home of its own](#a-home-of-its-own). |
| `ALIFE_DEPLOY_DIR` | The folder the server shares with the machine it runs on, for deploying it from the app: the server leaves a `request` there, and reads back `status` and `deploy.log`, which the machine writes. Unless set, the server can't be deployed from the app, and says so. `docker-compose.yml` sets it to `/home/alife/a-life-deploy`, its `deploy-shared` folder. See [Deploying from the app](#deploying-from-the-app). |
| `ALIFE_COMMIT` | The commit the server was built from, which the app shows. Not one to set yourself: `pull-and-build.sh` passes it to the image as it builds it. |
| `ALIFE_APNS_KEY_FILE` | The `.p8` key file from your Apple developer account, for sending push notifications. See [Push notifications](#push-notifications). |
| `ALIFE_APNS_KEY_ID` | That key's id, ten characters. |
| `ALIFE_APNS_TEAM_ID` | Your Apple developer team's id. |
| `ALIFE_APNS_TOPIC` | The app's bundle id, `dev.neoneon.alife` unless you build it under your own. Devices registering for another app are refused. |

```sh
ALIFE_LOT_DIR=~/Desktop/lot swift run ALifeServer
```

There's no setting for the model: each character has its own, in the agents file (`model`), and the app's model picker can change it. `ALIFE_CLAUDE_MODEL`, which chose one model for every character, isn't read any more; the server says so if it is still set.

### Device tokens

Every device that uses the server has a token of its own: your iPhone, your Mac, a Light Phone, curl. Every request but `GET /health` needs one, as `Authorization: Bearer <token>`: every route under `/v1`, the event streams, the uploads, the blueprints and the voice model's files included. A request without one, or with one the server doesn't know, is answered with `401`, `WWW-Authenticate: Bearer` and "This server needs a device token. Run add-device on the server and put the token in Settings. See Device tokens in a-life-server/README.md." There is no open mode: until you add a device, the server refuses every request but `/health`, and says so when it starts. `/health` stays open, and says `"token_required": true`, so a front end can tell a wrong address from a wrong token. (These aren't the device tokens Apple gives a phone for [push notifications](#push-notifications), which are something else.)

Three commands look after them. Each needs nothing else of the server, so they work whether it is running or not, and a running server notices what they change at once:

| Command | What it does |
|---|---|
| `add-device <name>` | Adds a device, such as `add-device iphone` or `add-device light-phone`, with a new token of 32 random bytes in hex, which it prints once and never again. A name is letters, digits, `-`, `_` and `.`, and each device's is its own. |
| `list-devices` | Says each device's name, when it was added, and when it last used the server, which the server notes at most once a minute. |
| `remove-device <name>` | Takes a device's token away, as when the device is lost. The server refuses it from then on, and closes the event streams it has open within a second. The other devices carry on. |

Run them as the server runs, so they find its state directory (`ALIFE_STATE_DIR`, or `~/a-life-state`):

- On a Mac: `swift run ALifeServer add-device mac`, in `a-life-server`.
- In Docker: `docker compose run --rm a-life add-device iphone`, next to `docker-compose.yml`.
- Under systemd: `sudo -u alife /home/alife/a-life/a-life-server/.build/release/ALifeServer add-device iphone`, with `ALIFE_STATE_DIR` set as in `/home/alife/a-life.env` if it is set there.

To let a device in:

1. Add it on the server, with `add-device <name>`, and copy the token it prints.
2. In the a\*life app on that device, open Settings and paste the token under Device token. It is kept in the device's keychain, for that server only.

The server keeps only each token's SHA-256 hash, with the device's name and when it was added, in `device-tokens.json` in the state directory, and when each was last used in `device-tokens-last-used.json` next to it, both readable by their owner only (mode 600). A token given with a request is hashed and compared with each in constant time. The server reads the file again whenever a request comes in, and every second besides. A token that is lost can't be shown again: take the device away and add it again for a new one. A device that is lost is taken away with `remove-device`, and nothing changes for the others.

Treat each token like `CLAUDE_CODE_OAUTH_TOKEN`: whoever has one can tell the characters what to do. It is only as private as the connection, so it goes with Tailscale (or HTTPS), not instead of it.

#### Moving from ALIFE_TOKEN

The server used to have one shared, optional token, `ALIFE_TOKEN`. It is retired: the server won't start while it is still set, so it isn't left in place thinking it keeps anyone out, and says what to do instead:

1. Add each device that uses the server with `add-device <name>`. This works while the server won't start.
2. Paste each device's token into that device's Settings, under Device token.
3. Take `ALIFE_TOKEN` out of `.env` (Docker), `/home/alife/a-life.env` (systemd) or your shell, and start the server again: `docker compose up -d`, or `sudo systemctl restart a-life-server`.

## Make it reachable over Tailscale

The front ends on your other devices reach the server through your tailnet. `tailscale serve` puts an HTTPS address in front of the local port, so the server itself can keep listening on `127.0.0.1` only.

1. Install Tailscale on this Mac and on each device that runs a front end, and sign them in to the same tailnet.
2. In the Tailscale admin console, on the DNS page, turn on **MagicDNS** and **HTTPS Certificates**. `tailscale serve` needs both.
3. Start the server (`swift run ALifeServer`).
4. Share the port with the tailnet:

   ```sh
   tailscale serve --bg 8080
   ```

   It prints the address, which looks like `https://my-mac.my-tailnet.ts.net`. `--bg` keeps it running after the terminal closes and across restarts.
5. From another device on the tailnet, check it: open `https://my-mac.my-tailnet.ts.net/health`.
6. In the app, open the settings (the gear at the top), enter that address and press **Connect**.

Useful afterwards:

```sh
tailscale serve status   # what is being shared
tailscale serve reset    # stop sharing
```

Notes:

- If the `tailscale` command isn't found, the Mac app ships it at `/Applications/Tailscale.app/Contents/MacOS/Tailscale`; the app's settings can also install the command for you.
- These commands are for current Tailscale versions. If yours differs, `tailscale serve --help` shows the syntax.
- **There is no login on this server, only [device tokens](#device-tokens).** Anyone with a device's token who can reach the address can instruct the characters and answer their approvals, and the characters are Claude Code sessions on your Mac, using your login: they can have them run commands there. With `tailscale serve` only the devices in your tailnet can reach it, subject to its access rules. `tailscale funnel` publishes the address to the whole internet, leaving the device tokens as the only guard: see [Open it to the internet with Funnel](#open-it-to-the-internet-with-funnel) before you do.

### Open it to the internet with Funnel

`tailscale serve` is the setup to use, and keeps the server private to your tailnet. Some devices can't join a tailnet, though: the Light Phone, for one, can't run Tailscale, so the [a\*life tool for it](https://github.com/q231950/a-life-light) can't reach a `tailscale serve` address. For such a device, `tailscale funnel` gives the server a public HTTPS address on `ts.net` that anything on the internet can reach.

**Know what you are opening.** With Funnel, anyone on the internet can reach the server, and the [device tokens](#device-tokens) are all that keeps them out. Whoever has one can drive the characters, who run commands on the server with your Claude subscription, and your GitHub token if it has one. The server refuses every request but `/health` without a token it knows, and has no open mode, so it is never open without one; still, only add the devices you need, keep their tokens as safe as `CLAUDE_CODE_OAUTH_TOKEN`, and take a lost device's away with `remove-device` at once. If you'd rather not take that on, keep to `tailscale serve`, and leave out the devices that can't join your tailnet.

1. **The device tokens first.** Add a token for each device, the one that can't join the tailnet included, such as `add-device light-phone`, as in [Device tokens](#device-tokens), and check with `list-devices` that there are no devices you don't know. `ALIFE_TOKEN` must not be set: it is retired, and the server won't start with it (see [Moving from ALIFE_TOKEN](#moving-from-alife_token)). Restart the server (`docker compose up -d`, or `sudo systemctl restart a-life-server`) and check that its log says "Every request but /health needs a device token", with the devices you added.
2. **Let the tailnet use Funnel.** In the Tailscale admin console, on the DNS page, turn on **MagicDNS** and **HTTPS Certificates**, if they aren't on already. Then allow Funnel for the server's machine: either let the console add it for you, with **Enable Funnel** where it offers it (the first `tailscale funnel` prints a link to it too), or add the `funnel` node attribute to your tailnet's policy file yourself:

   ```json
   "nodeAttrs": [
     { "target": ["autogroup:member"], "attr": ["funnel"] }
   ]
   ```

3. **On the server,** stop sharing it with `tailscale serve`, open it with `tailscale funnel` instead, and check what is open:

   ```sh
   tailscale serve reset
   tailscale funnel --bg 8080
   tailscale funnel status
   ```

   The address is the same as with `tailscale serve`, such as `https://my-droplet.my-tailnet.ts.net`, and `tailscale funnel status` says it is open to the internet. Its public DNS name can take about ten minutes to reach the rest of the internet.
4. **It stays open.** `tailscaled` remembers it, and opens it again after the machine or the server restarts, with nothing to add to the server's settings, `docker-compose.yml` or `a-life-server.service`. To close it again, `tailscale funnel reset`, and `tailscale serve --bg 8080` for the tailnet.
5. **Check it from a device that isn't on your tailnet,** such as a phone with Wi-Fi off and Tailscale disconnected:

   ```sh
   curl https://my-droplet.my-tailnet.ts.net/health
   # {"status":"ok","token_required":true}
   curl -i https://my-droplet.my-tailnet.ts.net/v1/agents
   # HTTP/2 401, without a token
   curl -H "Authorization: Bearer $DEVICE_TOKEN" https://my-droplet.my-tailnet.ts.net/v1/agents
   # the characters, with one
   ```

   If anything but `/health` answers without a token, close it with `tailscale funnel reset` straight away, and find out why before you open it again.

### Without HTTPS

If you can't turn on HTTPS certificates, the server can listen on the Mac's Tailscale address directly:

```sh
tailscale ip -4                                              # e.g. 100.101.102.103
swift run ALifeServer serve --hostname 100.101.102.103 --port 8080
```

Then use `http://100.101.102.103:8080` in the app. The app allows plain HTTP to IP addresses and local names for this purpose. Traffic inside a tailnet is encrypted by Tailscale either way.

### On the same Mac

The macOS app and the iOS simulator can use `http://localhost:8080` with no Tailscale involved. The settings have a button for it.

## Run it on a server

The server can run on a Linux server of your own rather than on your Mac, so that the characters carry on while your Mac is asleep or away. It is the same server, reached the same way, over your tailnet. These steps use a [DigitalOcean](https://www.digitalocean.com) droplet with Ubuntu LTS and Docker, but any Linux machine you can install Docker and Tailscale on will do. If you'd rather not use Docker, see [Without Docker](#without-docker).

**One person, one server.** a\*life isn't a shared service. Everyone who uses it runs their own server, on their own tailnet, with their own Claude subscription. The server has no accounts and no login: whoever can reach it with one of your [device tokens](#device-tokens) is you, as far as it knows. Read [Keep it to yourself](#keep-it-to-yourself) before you start.

### 1. Make a droplet

In DigitalOcean, create a droplet:

- **Image**: Ubuntu, the latest LTS (24.04 at the time of writing).
- **Size**: about 4 GB of memory. Each character's session is a Claude Code process of its own, which keeps running between turns, so several characters at once need room; building the server needs some too.
- **Authentication**: your SSH key.

Log in to it, and add some swap, so that building the server doesn't run out of memory:

```sh
ssh root@<the droplet's address>
fallocate -l 4G /swapfile && chmod 600 /swapfile && mkswap /swapfile && swapon /swapfile
echo '/swapfile none swap sw 0 0' >> /etc/fstab
```

Nothing on the droplet needs to be reachable from the internet but SSH. A DigitalOcean cloud firewall that lets in SSH and nothing else is a good idea; the server's port is never published there anyway (see below).

### 2. Install Docker and Tailscale

```sh
curl -fsSL https://get.docker.com | sh
curl -fsSL https://tailscale.com/install.sh | sh
tailscale up
```

`tailscale up` prints a link: open it and sign the droplet in to your tailnet, the same one as the devices you run the app on. In the Tailscale admin console, on the DNS page, turn on **MagicDNS** and **HTTPS Certificates**, if you haven't already for your Mac.

### 3. Get your Claude token

The characters run on your Claude Pro or Max subscription. On your own computer, where Claude Code is installed and logged in, run:

```sh
claude setup-token
```

It has you log in in the browser and prints a long-lived token, starting `sk-ant-oat`. That token is your subscription: keep it secret, and don't put it anywhere but the server's `.env` below.

### 4. Get a\*life and fill in `.env`

On the droplet:

```sh
git clone https://github.com/q231950/a-life.git
cd a-life/a-life-server
cp .env.example .env
chmod 600 .env
nano .env
```

Put your token after `CLAUDE_CODE_OAUTH_TOKEN=`. Who may use the server isn't in `.env`: each device gets a [device token](#device-tokens) of its own once the server is up. The other settings in [`.env.example`](.env.example) are optional: a GitHub token for the characters who work on repositories (see [Git on the server](#git-on-the-server)), who they commit as, and the a\*life repository the a\*life Engineer works on. `.env` stays on the droplet: git leaves it out.

### 5. Start it

```sh
docker compose up -d
docker compose logs -f
```

The first start builds the server's image, which takes a while: it builds the server with Swift, then puts it, Node, [Claude Code](https://www.npmjs.com/package/@anthropic-ai/claude-code) and git into an image to run in, along with the Swift toolchain itself, so that the characters can build and test Swift packages (`swift build`, `swift test`) in their projects, as long as those build on Linux. Swift makes the image about 1.5 GB bigger than it would be without it. It's Swift 6.2 unless you set `SWIFT_VERSION` in `.env` to another version that has an official `swift:<version>-bookworm` image, such as `6.1`, and build the image again. Once it's up, the log says who is on the lot and where each character works; press Ctrl-C to stop following it. Check it:

```sh
curl http://127.0.0.1:8080/health
# {"status":"ok","token_required":true}
```

It starts again by itself after a reboot, or if it stops.

Then add a [device token](#device-tokens) for each device that will use it, and keep each token it prints for that device's Settings:

```sh
docker compose run --rm a-life add-device iphone
docker compose run --rm a-life add-device mac
```

### 6. Fetch the voice model

For the characters to speak (see [Voices](#voices)), fetch the voice model into the server's voice volume, and restart it:

```sh
docker compose exec a-life fetch-voice.sh
docker compose restart
```

### 7. Share it with your tailnet

```sh
tailscale serve --bg 8080
```

It prints the address, which looks like `https://my-droplet.my-tailnet.ts.net`. From a device on your tailnet, open `https://my-droplet.my-tailnet.ts.net/health` to check it. Then, in the app, open the settings (the gear at the top), enter that address and press **Connect**.

For a device that can't join your tailnet, such as a Light Phone, see [Open it to the internet with Funnel](#open-it-to-the-internet-with-funnel).

### What it keeps, and where

The server runs as the user `alife` in its container, never root, and keeps everything that matters on Docker volumes, so that it outlasts a new image:

| Volume | In the container | What's in it |
|---|---|---|
| `lot` | `/home/alife/a-life-lot` | The lot: what the characters build and plant. |
| `state` | `/home/alife/a-life-state` | Who is waiting for the usage limit, the last usage reading, the models and avatars chosen in the app, the devices registered for notifications, the blueprints on the lot, and the files handed over in the conversations going on (`uploads`). |
| `voice` | `/home/alife/a-life-voice` | The voice model. |
| `projects` | `/home/alife/a-life-projects` | The clones of the projects the characters work on. |
| `checkout` | `/home/alife/a-life` | The a\*life Engineer's a\*life checkout. |
| `cast` | `/home/alife/a-life-cast` | The agents file, the agents the Team Lead adds (`added-agents.yaml`) and its changes to the others (`agent-overrides.yaml`). |
| `homes` | `/home/alife/a-life-homes` | Each character's home, a folder named after its id, with its memories and notes (`ALIFE_HOMES_DIR`). |
| `claude` | `/home/alife/.claude` | Claude Code's settings and sessions (`CLAUDE_CONFIG_DIR`), so that a character waiting for the usage limit can resume its session after a restart, and `claude --resume` in the container finds the characters' conversations. Not what the characters remember, which is in `homes`: Claude Code's own memory is off for them. |

**Your own agents** are in the agents file, which is copied from the one the server ships with (a template with no agents, only an example) the first time it starts, into the `cast` volume, and is yours from then on: only you edit it, and a new image doesn't change it. **The built-in agents** (the Team Lead, the Builder, the Conservationist and the a\*life Engineer) are part of the server, not of that file, so a new image updates their roles. An agents file copied by an older server may still list them: the server uses its own and logs a warning for each such entry, which you can take out. **The agents the Team Lead adds** are in `added-agents.yaml` in the same volume (`ALIFE_ADDED_AGENTS_FILE`), which the image sets and the Team Lead writes to, so they outlast a new image too, and so do its changes to the built-in agents and yours, in `agent-overrides.yaml` (`ALIFE_AGENT_OVERRIDES_FILE`). To edit your own agents, take a copy out, change it, and put it back:

```sh
docker compose exec a-life cat /home/alife/a-life-cast/agents.yaml > agents.yaml
nano agents.yaml
docker compose exec -T a-life sh -c 'cat > /home/alife/a-life-cast/agents.yaml' < agents.yaml
docker compose restart
```

To use a cast of your own instead, such as the one you keep on your Mac in `~/.config/a-life/agents.yaml`, copy it to the droplet and put it in the volume the same way, with the last two lines. (The image already sets `ALIFE_AGENTS_FILE`, `ALIFE_ADDED_AGENTS_FILE` and `ALIFE_AGENT_OVERRIDES_FILE` to files in the volume, so there is nothing to add to `.env`.) The built-in agents work for anyone; add your own with the Team Lead, which it keeps in the added file, or by editing the agents file to keep them for good, with projects of your own (see [A character for another project](#a-character-for-another-project)). Their repositories are cloned with `GITHUB_TOKEN`, so give it access to each of them.

### Git on the server

The characters who work on repositories clone, fetch and push with git on the server, which has none of your Mac's keys. Give it access to only the repositories they work on:

- **A fine-grained GitHub token** is the simplest. On GitHub, under Settings, Developer settings, Personal access tokens, Fine-grained tokens, make one with access to only those repositories, and **Contents: Read and write** (Read is enough if they never push). Put it in `.env` as `GITHUB_TOKEN`. The container then has git use it for every GitHub address, the ssh ones in the agents file (`git@github.com:you/my-app.git`) as well as https ones, without writing it to a file: the ssh addresses become plain https ones, and git gets the token from a credential helper that reads it from the environment each time, so it never shows in a remote's address, in `git remote -v` or in git's errors. The characters' sessions can use it too, which is the point: keep its access to what they need.
- **The GitHub CLI, `gh`,** is in the image as well, and signs in with the same `GITHUB_TOKEN` by itself, with no `gh auth login`. For the characters to open pull requests with it, give the token **Pull requests: Read and write** as well as Contents, and **Issues: Read and write** if they should open or comment on issues too. Leave those out and `gh` can still read what the token can see.
- **A deploy key** works as well, for a single repository: an SSH key made on the server, added to the repository under Settings, Deploy keys (with write access if they push). A deploy key only opens one repository, so for several, use the token. With Docker, the key has to be in the container user's `~/.ssh`; the token is easier.

To have them commit as you, set `GIT_AUTHOR_NAME`, `GIT_AUTHOR_EMAIL`, `GIT_COMMITTER_NAME` and `GIT_COMMITTER_EMAIL` in `.env`.

**The a\*life Engineer** works on a\*life in the server's own a\*life checkout, since your Mac's isn't there. The container clones it the first time it starts, from `ALIFE_REPO_URL` (the a\*life repository on GitHub unless you set it) into the `checkout` volume (`ALIFE_REPO_DIR`), and uses it as it is after that. To have the a\*life Engineer push its work, point `ALIFE_REPO_URL` at your own fork, and give your GitHub token access to it. To start afresh, remove the volume (`docker compose down`, then `docker volume rm a-life-server_checkout`) and start it again. The image has Swift in it, so the a\*life Engineer's a\*life expert can build the server and ALifeKit there and run their tests; the app itself needs Xcode, so it can change the app's code but not build it.

### Updating

There are two ways: by hand, over SSH, or from the app's Settings, once you have set the droplet up for it.

**By hand.** From the checkout:

```sh
cd ~/a-life
nohup sh -c './pull-and-build.sh; echo "FINISHED exit code $?"' > build.log 2>&1 &
```

[`pull-and-build.sh`](../pull-and-build.sh) pulls the latest code, builds the server again with `docker compose up -d --build`, starts it, keeping the volumes, and clears out old images and build cache. It pulls with `git pull --autostash`, so changes of your own in the checkout, such as an agents file copied over the template, are put aside while it pulls and put back afterwards, with no `git stash` and `git stash pop` by hand. If they can't be put back without conflicts, it stops before building and says so; your changes are safe in the stash (see [If a deploy fails](#if-a-deploy-fails)). Only one runs at a time: one started while another is running says so and stops. It tells the image which commit it was built from (`ALIFE_COMMIT`), which the app shows. The build takes a long time, so `nohup` lets you log out while it runs; `tail -n 5 build.log` ends with `FINISHED exit code 0` once it has worked. The plain `git pull` and `docker compose up -d --build` in `a-life-server` still work too, but the server then doesn't know its commit.

The Claude Code in the image is the one that was newest when the image was built, and doesn't update itself; to fetch a newer one, build it from scratch with `docker compose build --no-cache` and then `docker compose up -d`. Your agents file and the a\*life Engineer's checkout aren't changed by an update.

#### Deploying from the app

Settings in the app has **Deploy latest main**, which has the droplet pull the latest `main`, build the server again and restart it, as `pull-and-build.sh` does by hand. The server itself can't do that, and mustn't be able to: the characters run commands in its container, so it has no Docker socket and nothing of the droplet's but one small folder, `a-life-server/deploy-shared`, next to `docker-compose.yml`, which it sees as `/home/alife/a-life-deploy` (`ALIFE_DEPLOY_DIR`). When you press the button, the server leaves a file called `request` there, with nothing in it but the time. A systemd path unit on the droplet, `a-life-deploy.path`, watches for that file and starts `a-life-deploy.service`, which takes the request away and runs `pull-and-build.sh --deploy-dir` with the folder, as the user that owns the checkout. The script writes how it is going into the same folder, `status` and `deploy.log`, which the server reads and the app shows. The droplet writes them, not the server, so they're still there while the server is down for its restart, and once it's back.

Set it up once, on the droplet, as the user the checkout belongs to (root, if you followed [Run it on a server](#run-it-on-a-server); the checkout is then `/root/a-life`):

1. **Bring the checkout up to date by hand, one last time**, so it has the new `docker-compose.yml`, the units and the new `pull-and-build.sh`. Don't build yet.

   ```sh
   cd ~/a-life
   git stash
   git pull
   git stash pop
   ```

   (`git stash` and `git stash pop` keep your own changes, such as your agents file; skip them if `git status` shows none.)

2. **Make the shared folder**, and let the server's user in the container write in it. That user is `alife`, with uid and gid 1000, so the folder belongs to you and to group 1000:

   ```sh
   cd ~/a-life/a-life-server
   mkdir -p deploy-shared
   chown "$(id -un)":1000 deploy-shared
   chmod 775 deploy-shared
   ```

   `docker-compose.yml` already has the line that shares it, under `volumes:`, and sets `ALIFE_DEPLOY_DIR`; there's nothing to add to it or to `.env`:

   ```yaml
         - ./deploy-shared:/home/alife/a-life-deploy
   ```

   If the server started before you made the folder, Docker made it for root, and the app says the server can't write in it: run the `chown` and `chmod` above, and it can.

3. **Install the systemd units.** They're written for root and a checkout in `/root/a-life`. If yours is elsewhere, or belongs to another user, change the path in `PathExists=` in `a-life-deploy.path`, and `User=`, `Group=`, `WorkingDirectory=`, `Environment=HOME=` and both paths in `ExecStart=` in `a-life-deploy.service`, after copying them; another user also has to be in the `docker` group (`sudo usermod -aG docker <user>`).

   ```sh
   sudo cp ~/a-life/a-life-server/deploy/a-life-deploy.path ~/a-life/a-life-server/deploy/a-life-deploy.service /etc/systemd/system/
   sudo nano /etc/systemd/system/a-life-deploy.path       # only if the paths differ
   sudo nano /etc/systemd/system/a-life-deploy.service    # only if the paths or the user differ
   sudo systemctl daemon-reload
   sudo systemctl enable --now a-life-deploy.path
   systemctl status a-life-deploy.path
   ```

   The last line should say `active (waiting)`. Only the path unit is enabled: it starts the service when it's wanted.

4. **Build it once more by hand**, with the new script, so the server runs with the folder and knows its commit:

   ```sh
   cd ~/a-life
   nohup sh -c './pull-and-build.sh; echo "FINISHED exit code $?"' > build.log 2>&1 &
   ```

5. **Check it in the app.** Once it's back, Settings has a Deploy section, with Running, the commit the server was built from, and **Deploy latest main**, which is on.

From then on, press **Deploy latest main** in Settings, and **Deploy** to say yes. The app says it's waiting for the droplet, then that it's running, then, while the server is down for its restart, that it's restarting, and once it's back, how it went: "Deployed 30cc68f" and when, or, if it failed, why, with the last lines of its log. You can close Settings meanwhile: the deploy carries on without the app, and Settings shows how it went next time. Every character's session stops when the server restarts, as with any restart, so pick a moment when nobody is in the middle of something; those waiting for the usage limit carry on afterwards.

On the droplet, the whole log of the last deploy from the app is in `~/a-life/a-life-server/deploy-shared/deploy.log`, how it went in `status` next to it, and what systemd saw in `journalctl -u a-life-deploy`. A deploy by hand still writes to the `build.log` you give it, and not to the shared folder, so the app's Last deploy is then still the last one from the app, while Running shows the commit the hand one built. The two never run at once.

A server without the folder, such as one on your Mac or [without Docker](#without-docker), can't be deployed from the app, and its Settings says so.

#### If a deploy fails

- **"couldn't put your local changes back without conflicts"**: the new code changed a file you had changed too. It pulled, but built nothing, and the server runs as it was. Sort it out by hand: `cd ~/a-life`, `git status` shows the file with the conflict; fix it, then `git stash drop`, since your changes are in the file now (`git stash list` shows what is kept). Then deploy again.
- **"on <branch>, not main"**: the checkout isn't on `main`, which is all the app deploys. `git switch main`, then deploy again.
- **"The server can't write in …"**: the shared folder belongs to someone else; see step 2.
- **It waits and never starts**: after a minute the app asks whether `a-life-deploy.path` is enabled. Check with `systemctl status a-life-deploy.path` and `journalctl -u a-life-deploy`. A request nobody takes for ten minutes is let go, and you can ask again.
- **Anything else**: the app shows the last lines of the log, and `deploy.log` has all of it. A deploy that has said it is running for three hours counts as stuck, such as after the droplet rebooted halfway, and you can ask for another.

**The characters' memories.** Claude Code keeps what the characters remember in its own folder, `CLAUDE_CONFIG_DIR` (the `claude` volume), by the directory each works in, so the characters who work in the same directory share theirs: the Builder, the Conservationist and the Team Lead, who all work on the lot, share one, and the a\*life Engineer shares the a\*life checkout's with any agent that works on a\*life. Each character now has a home of its own instead (`ALIFE_HOMES_DIR`, the `homes` volume), and when the server makes a character's home it brings that memory over into it: each memory, with what is Claude Code's own taken out of its front matter (the session it came from, and so on), and the index, `MEMORY.md`, as it is. A memory that was shared goes into the home of each character that shared it, with a heading at the top of the index naming the others, since nothing says which of them wrote what; each can delete those that aren't its own, and so can you. `HOME.md` says what was brought over (`brought_over`), and it is only ever brought into a home with no memories yet, so a memory deleted from a home doesn't come back. The folders no character on the lot works in, such as one of an agent taken away, are left alone, and listed once in the log. Nothing in `CLAUDE_CONFIG_DIR` is changed or deleted. From then on the characters remember in their homes, and Claude Code's own memory is off for them, so nothing new goes into its folders, which you can delete once the homes look right (see [A home of its own](#a-home-of-its-own)).

A server that made the homes before it brought memories over has homes with nothing in them, and doesn't bring anything into them by itself. `import-memories` says, for each character, which folder it would bring over and whether it was shared, and changes nothing; with `--confirmed`, it brings them over into the homes that have no memories yet, as the server does when it makes one:

```sh
docker compose run --rm a-life import-memories              # only says what it would bring over
docker compose run --rm a-life import-memories --confirmed  # brings them over
```

Without Docker, or on a Mac, run `swift run ALifeServer import-memories` with the server's settings. On a Mac, the a\*life checkout's memory is also that of your own Claude Code sessions in it, so look through the a\*life Engineer's home once it's there.

If your image is from before Swift was added to it, the characters won't find `swift` until you build it again. `docker compose up -d --build` above does that; or build it and start it in two steps, with `docker compose build` and then `docker compose up -d`. The same goes for changing `SWIFT_VERSION` in `.env`.

### Backups

What you'd miss is on the volumes, above all `lot`, `cast`, `homes` and `state`, and the clones in `projects` with work you haven't pushed. To back them all up into the current directory, stop the server for a moment and pack each one:

```sh
docker compose stop
for volume in lot state voice projects checkout cast homes claude; do
  docker run --rm -v "a-life-server_$volume:/data:ro" -v "$PWD:/backup" debian:bookworm-slim \
    tar czf "/backup/a-life-$volume.tar.gz" -C /data .
done
docker compose start
```

Copy the archives somewhere off the droplet. `claude` has the characters' conversations in it, so keep the backups as private as the server. DigitalOcean's own droplet backups cover the volumes too. To restore one, unpack it into the volume the same way, with `tar xzf` in place of `tar czf`.

### Keep it to yourself

- **There is no login, only [device tokens](#device-tokens).** Anyone with a device's token who can reach the server can tell the characters what to do and answer their approvals, so they can have it run commands on the droplet, with your Claude subscription, and your GitHub token if it has one. Give each device its own, and take a lost device's away with `remove-device`.
- **Keep it on your tailnet.** `docker-compose.yml` publishes the server's port on the droplet's `127.0.0.1` only, so nothing outside the droplet reaches it but through `tailscale serve`. Don't change that to `8080:8080` or `0.0.0.0`: Docker opens a published port to the internet, past `ufw`. If others share your tailnet, Tailscale's access rules can keep them away from the droplet.
- **Funnel only with care.** `tailscale funnel` publishes the server to the whole internet, for a device that can't join your tailnet, such as a Light Phone. Then the device tokens are the only guard, so read [Open it to the internet with Funnel](#open-it-to-the-internet-with-funnel), add only the devices you need, and check from off the tailnet that everything but `/health` answers `401` without a token.
- **Deploying from the app shares one folder, and nothing more.** The container never gets the Docker socket or anything else of the droplet's but `deploy-shared`, and nothing written there is run: the droplet only looks for the request file, and always deploys `main` as it is on GitHub. The characters run as the same user as the server, so they could ask for a deploy too, but only of `main`, which they can't change unless your GitHub token lets them push to it. See [Deploying from the app](#deploying-from-the-app).
- **Your token is yours alone.** The server runs on your Claude subscription, so don't share your instance or your token with anyone; let them run a server of their own. Keep `.env` readable only by you (`chmod 600 .env`), and if the token gets out, revoke it in your Claude account and make a new one.

### Without Docker

The server also runs straight on the droplet, under systemd, as a user of its own. Then it is much as on a Mac: the a\*life Engineer works in the checkout the server was built from, and the agents file is that checkout's, with no agents in it, unless you set `ALIFE_AGENTS_FILE` in `/home/alife/a-life.env` to a file of your own, such as `/home/alife/.config/a-life/agents.yaml`; the agents the Team Lead adds are in `added-agents.yaml` in the state directory.

1. Make the user, and install git, Node 18 or later, and Claude Code:

   ```sh
   adduser --disabled-password --gecos '' alife
   apt-get install -y git curl unzip nodejs npm
   npm install -g @anthropic-ai/claude-code
   ```

2. Install Swift 6 for the user `alife`, as [swift.org](https://www.swift.org/install/linux/) describes.

3. As `alife` (`su - alife`), get a\*life, build the server and fetch the voice model:

   ```sh
   git clone https://github.com/q231950/a-life.git ~/a-life
   swift build --package-path ~/a-life/a-life-server -c release --static-swift-stdlib
   ~/a-life/a-life-server/fetch-voice.sh
   ```

   `--static-swift-stdlib` builds the Swift runtime into the server, so it doesn't depend on the Swift you built it with staying where it is.

4. Put the settings in `/home/alife/a-life.env`, as in [`.env.example`](.env.example), with at least `CLAUDE_CODE_OAUTH_TOKEN`, and keep it to `alife`: `chmod 600 /home/alife/a-life.env`. The lot, the state, the voice model, the projects and the characters' homes go in `alife`'s home, as on a Mac (see [Settings](#settings)).

5. As root, install [`deploy/a-life-server.service`](deploy/a-life-server.service), which runs the server as `alife`, listening on `127.0.0.1:8080` only, and start it:

   ```sh
   cp /home/alife/a-life/a-life-server/deploy/a-life-server.service /etc/systemd/system/
   systemctl daemon-reload
   systemctl enable --now a-life-server
   journalctl -u a-life-server -f
   ```

6. Share it with `tailscale serve --bg 8080`, as above.

`GITHUB_TOKEN` only does anything for git in the container, whose entrypoint sets up the credential helper. Without Docker, give `alife` its own git access: an SSH key (`ssh-keygen` as `alife`) added as a deploy key to a repository, or for several, the fine-grained token. One way is git's credential store, which keeps the token in a file of its own in `alife`'s home, readable only by `alife`; another is the container's way, a credential helper that reads `GITHUB_TOKEN` from the environment (see [`deploy/docker-entrypoint.sh`](deploy/docker-entrypoint.sh)). With the store:

```sh
git config --global credential.helper store
printf 'https://x-access-token:%s@github.com\n' '<your token>' > ~/.git-credentials
chmod 600 ~/.git-credentials
git config --global url."https://github.com/".insteadOf git@github.com:
```

To update, `git pull` in `~/a-life`, build it again, and `systemctl restart a-life-server`. Without Docker, the server can't be deployed from the app; its Settings says so.

## The API

Every route but `/health` needs a device's token, as `Authorization: Bearer <token>`, and is answered with `401` and `WWW-Authenticate: Bearer` without one the server knows. An event stream ends as soon as its device's token is taken away. See [Device tokens](#device-tokens).

All bodies are JSON. The types are defined once, in the `ALifeAPI` module of [`../ALifeKit`](../ALifeKit), and used by both the server and the clients.

A session's `{id}` is its character's, such as `builder` or `engineer`, and never changes.

| Method | Path | Body | What it does |
|---|---|---|---|
| `GET` | `/health` | | `{"status":"ok","token_required":true}`: that the server is up. `token_required` is always `true`, and kept for the front ends that read it. The only route that never asks for a [device token](#device-tokens). |
| `GET` | `/v1/init` | | Everything as it is right now, for a front end to take on in one go when it launches or reconnects: `{"sessions": […], "lot": {…}, "usage": {…}}`, each as `GET /v1/sessions`, `GET /v1/lot` and `GET /v1/usage` give them. See [Connecting](#connecting). |
| `GET` | `/v1/agents` | | Who is on the lot in brief, one entry per character in the same order as `/v1/sessions`, for Siri, Shortcuts and widgets, which don't want every conversation: `id`, `name`, `color`, the avatar it wears (`avatar`, by its id), what it is for (`about`), `status`, `stop_reason`, `resumes_at` (seconds since 1970), `activity`, how many requests wait (`approvals`) and helpers are out (`subagents`), `auto_approve`, `conversation_id` and `last_seq`. Each of the optional ones is left out when it has no value. |
| `GET` | `/v1/agents/{id}/configuration` | | How one character is set up, as its Claude Code is started (so it shows what is run): `id`, `name`, `about`, `source` (`built-in`, `agents-file` or `added`), `role` (the whole text added to Claude Code's system prompt, with what it is told about handing files over once its conversation has a folder), `permission_mode`, `model` (the one it runs on, left out for Claude Code's default) and `file_model`, `workspace` (`kind`: `lot`, `a-life` or `project`, and for a project its `detail`), `helper` (`name`, `description`, `prompt`, `tools` and `model`, left out when it inherits its character's), `extra_directories`, and `tools`, the ones Claude Code says the session has, left out until it has started. `404` for a character that isn't on the lot. |
| `GET` | `/v1/sessions` | | Every session as it is right now, one per character: id, name, colour (`#RRGGBB`, the character's shirt), what it is for (`about`, from the agents file; left out when it has none), status, what it is doing, messages, pending approvals, the whole conversation (`conversation`, see below), helpers out, whether auto approve is on (`auto_approve`), how full the character's Claude Code session is and the model playing it (`context`, see `session.context` below; left out until its session has said), the model it runs on (`model`, see `session.model` below) and the one the agents file gives it (`file_model`), each left out for Claude Code's own default, the avatar it wears (`avatar`, see `session.avatar` below) and the one the agents file gives it (`file_avatar`), each left out for none, last sequence number. |
| `GET` | `/v1/sessions/events` | | Who is on the lot, as a stream (server-sent events): the roster as it is now, then again each time an agent joins or leaves. See [Who is on the lot](#who-is-on-the-lot-and-its-stream). |
| `GET` | `/v1/sessions/{id}` | | One session as it is right now. |
| `GET` | `/v1/sessions/{id}/events` | | The session's event stream (server-sent events). See below. |
| `POST` | `/v1/sessions/{id}/messages` | `{"text": "…", "attachments": ["…"], "id": "…", "via": "siri"}` | Says something to the character. Works while it is busy: it answers at its next step. `attachments`, the ids of files uploaded for it, in order, can be left out; with some, `text` may be empty. `id`, a UUID the sender chooses, becomes the message's id; a message the conversation has with that id already is not said again, and is answered as the first time, so a send that is tried again never says it twice. `via` (`siri` or `share`) says how it got here, if not from a front end's own message field: it shows as "You, through Siri", and for `siri` the character is told it may have been misheard; the speaker is still `You`. Both can be left out, and older servers ignore them. Answers `202` with `{"message_id": "…", "conversation_id": "…"}`, the message's id (the one given, or one the server made; left out for files with no text, which make no message) and the conversation it is in. Older servers answer with nothing. Each file is in the conversation straight before what was said (an `upload` event). `400` for nothing at all, or for an upload this conversation doesn't have (it was started over, or the file is another character's). `409` while it waits for an approval. See [Files in the conversations](#files-in-the-conversations). |
| `POST` | `/v1/sessions/{id}/uploads?filename=…` | the file itself | Keeps a file for the character's conversation, to go with a message, and answers with it: `{"id", "filename", "content_type", "size", "speaker": "You", "path", "shared_at"}`. The body is the file as it is, with its `Content-Type`, streamed to disk; the name is in `filename` (or a `Content-Disposition`'s). `413` for a file over 15 MB, as soon as it is clear. Nothing shows in the conversation until a message names it. |
| `GET` | `/v1/sessions/{id}/uploads/{upload id}` | | A file handed over in the conversation, by you or the character, with its type. `404` once the conversation is started over, and for another character's. |
| `POST` | `/v1/sessions/{id}/interrupt` | | Stops whatever the character is doing, and withdraws a pending approval. |
| `POST` | `/v1/sessions/{id}/approvals/{approval id}` | `{"allow": true}` | Answers a tool call that is waiting. `404` if there is no such approval. |
| `PUT` | `/v1/sessions/{id}/auto-approve` | `{"enabled": true}` | Turns auto approve on or off for this character only. While it's on, each tool call that asks is allowed straight away, and still shows in the conversation, settled as `auto_approved`. Turning it on allows whatever is waiting, too. It stays as it is when the session is started over, and is off when the server starts. |
| `PUT` | `/v1/sessions/{id}/model` | `{"model": "opus"}` | Changes the model the character runs on, for every front end: `fable`, `opus`, `sonnet` or `haiku`, or `null` to go back to the agents file's. While its Claude Code runs, it switches at once (`set_model`), from its next call to the model, even mid-turn and while it waits for you; otherwise it starts on it next time. It stays across starting over, and across a restart of the server, in `models.json`, until the agents file gives the character another model. `400` for any other name. See [The model](#the-model). |
| `GET` | `/v1/models` | | The models a character can be switched to, strongest first: `model`, and, once Claude Code has said, `name` with the version it stands for (`"Opus 5.5"`), `description` and `resolved` (`claude-opus-5-5`). |
| `PUT` | `/v1/sessions/{id}/avatar` | `{"avatar": "fang"}` | Changes the avatar the character wears, for every front end, by its id, or `null` to go back to the agents file's (or to none, if it gives none). It stays across starting over, and across a restart of the server, in `avatars.json`, until the agents file gives the character another avatar. `400` for an id that isn't one of `GET /v1/avatars`. See [Avatars](#avatars). |
| `GET` | `/v1/avatars` | | Every avatar a character can wear, the robots and then the monsters, for the front ends to draw themselves: `id` (short, lowercase and fixed, such as `bolt`), `name` (`"Bolt"`), `kind` (`robot` or `monster`) and `rows`, the 12 by 12 grid, top row first, each row 12 pixels of `#` (ink) and `.` (blank). See [Avatars](#avatars). |
| `POST` | `/v1/sessions/{id}/reset` | | Ends the session's conversation and starts an empty one, for every front end. The other sessions carry on. |
| `GET` | `/v1/lot` | | Everything built and planted on the lot. See [below](#the-lot-and-its-stream). |
| `GET` | `/v1/lot/events` | | The lot's stream (server-sent events): the lot as it is now, then again each time it changes. |
| `POST` | `/v1/lot/blueprints` | `{"kind": "restaurant", "name": "Luigi's", "area": {"x": 38, "y": 22, "width": 5, "depth": 4}, "moves": {"garden/roses.md": {"x": 43, "y": 22, "width": 3, "depth": 1}}}` | Puts down a blueprint: keeps `area` for a new building, moves each thing in its way where `moves` says, and tells the Builder to build exactly there, as if you had said it. `moves` is what `MakeRoom.arrangement(for:on:)` worked out on the lot the front end has; the server works it out again on the lot as it is, and answers `409`, changing nothing, if it can't go there or the moves differ (the lot changed). Answers with the `Blueprint`. See [Blueprints](#blueprints). |
| `DELETE` | `/v1/lot/blueprints/{id}` | | Tears up a blueprint, so its tiles are free again, and tells the Builder not to build it. What was pushed aside for it stays where it went. `204`, or `404` if it was built or torn up already. |
| `GET` | `/v1/usage` | | How much of Claude's 5-hour usage window is used, as the server last heard. See [below](#the-usage-and-its-stream). |
| `GET` | `/v1/usage/events` | | The usage's stream (server-sent events): the usage as it is now, then again each time it changes. |
| `GET` | `/v1/voice/{path}` | | The voice model's files, as they are in `ALIFE_VOICE_DIR`: `bundle.json`, then each file it lists. `404` for anything else, and for everything if there's no model. See [Voices](#voices). |
| `GET` | `/v1/deploy` | | Whether the server can be deployed from the app, and how the last deploy went: `available`, `unavailable_reason` when it isn't, `built_from` (the commit the server was built from, if known), `requested_at` (seconds since 1970) while a deploy is waiting for the machine to start it, and `last`, the last deploy the machine wrote of, if any: `state` (`running`, `finished` or `failed`), `started_at`, `finished_at`, `commit`, `exit_code`, `message` and `log`, the last 40 lines of its log. See [Deploying from the app](#deploying-from-the-app). |
| `POST` | `/v1/deploy` | | Asks the server's machine to deploy the latest `main`: pull it, build the server again and restart it. Answers `202` with the status, as `GET /v1/deploy` gives it, with `requested_at`. `409` while a deploy is waiting or running already, and `503` if the server can't be deployed from the app, each with the reason. Nothing from the request goes to the machine but when it was made. |
| `PUT` | `/v1/devices/{token}` | `{"environment": "sandbox", "bundle_id": "dev.neoneon.alife", "name": "iPhone"}` | Registers a device for push notifications by its APNs token, in hex, or registers it again, which says it was seen: the app does it on every launch. `environment` is `sandbox` or `production`, the one its token belongs to, and `name` is only for the log. Answers `{"server_id": "…", "push_enabled": true}`: the server's own id, which its notifications carry, and whether it is set up to send. A device is taken while it isn't, so it hears once it is. `400` for a token that isn't hex, another environment, or a bundle id other than `ALIFE_APNS_TOPIC`. See [Push notifications](#push-notifications). |
| `DELETE` | `/v1/devices/{token}` | | Forgets the device. `204`, also if it wasn't registered. |
| `POST` | `/v1/devices/{token}/test` | | Sends the device a test notification, "a*life can reach you.", for the app's Send a test and for trying it with curl. `204` once Apple has taken it, `404` for a device that isn't registered, `410` if Apple says its token is gone (it is forgotten), `502` if Apple turned it away for another reason, and `503` if the server isn't set up to send. |

An unknown session id gets a `404`. The `POST` and `PUT` routes on sessions answer `202 Accepted` as soon as the request is taken; what happens next arrives on the event stream. Errors look like `{"error": true, "reason": "…"}`.

### The event stream

`GET /v1/sessions/{id}/events` stays open and sends one event per thing that happens in that session:

```
id: 4
event: session.activity
data: {"seq":4,"event":{"type":"session.activity","activity":"read"},"time":1795000000.25}
```

Every event has a sequence number that only goes up within its session. Its `time` is when it happened, by the server's clock, in seconds since 1970, so a front end catching up on what it missed can say when; servers from before it leave it out. A client applies events in order to build its picture of the session, and remembers the last number it saw. When it reconnects it passes that number and the conversation's id:

```
GET /v1/sessions/builder/events?after=4&conversation=<conversation id>
```

The server then sends everything after 4 and carries on live, so nothing is missed or repeated. If the conversation id isn't the current one (the session was started over, or the server restarted), or none is given, the server sends the current conversation from its start. A comment line (`: ping`) goes out every 15 seconds to keep the connection open.

### Connecting

A front end follows every session at once. When it launches, and each time it reconnects, it reads `GET /v1/init` and takes on everything in it at once: every session as it is, with its whole conversation, the helpers out now and the approvals waiting now, the lot and the usage. It doesn't go through what happened meanwhile event by event, so a helper that came and went while you were away never shows, and nothing pops up, rings or is said out loud for it.

Each session in it says where it had got to, `conversation_id` and `last_seq`, and the front end then opens one stream per session. It follows each from where it had got to before (`after` and `conversation` as it last saw them, or none on its first launch), so the server sends what it missed and then carries on live, with nothing missed or repeated in between:

- events up to the snapshot's `last_seq` are in the snapshot already, so the a*life app only writes them down in its log, as while you were away;
- events after it happened since the snapshot was taken, and are shown as they come.

A front end that only wants where things stand can follow on from the snapshot's own `last_seq` and `conversation_id` instead. The lot's and the usage's streams start with the lot and the usage as they are, which the a*life app skips if they are what `GET /v1/init` said. The roster's stream starts with who is on the lot, which the a*life app skips if it is who `GET /v1/init` listed; when it differs, the app takes everything on again, without dropping the connection. The a*life app falls back to `GET /v1/sessions`, which has every session in full too, for a server from before there was `GET /v1/init`.

| Event | Carries | Meaning |
|---|---|---|
| `conversation.started` | `conversation_id` | A new conversation began in the session. Drop everything known about the old one. |
| `session.status` | `status`, `stop_reason`, `resumes_at` | The character is `running` or `idle`. When idle, `stop_reason` is `end_turn`, `requires_action` (an approval is waiting), `interrupted`, or `usage_limit`: it ran into the 5-hour usage limit and carries on by itself at `resumes_at` (seconds since 1970), which only that one has. See [The usage limit](#the-usage-limit). |
| `session.activity` | `activity` | What the character is doing right now, such as the tool it is using. Absent when it isn't doing anything in particular. |
| `message` | `message` | A line of the conversation: `id`, `kind` (`user`, `agent`, `error`), `speaker`, `text`. `via` (`siri` or `share`) too, for something you said through Siri or the share sheet, left out otherwise; a front end shows it as "You, through Siri". A value a front end doesn't know reads as `unknown`. Everything the character says is one, along the way as well as at the end. |
| `tool.used` | `tool_use` | The character used a tool, so you can follow along: `id`, `tool_name`, `input` (a few words of what it does, such as a command or a file's path). Its helpers' tools aren't sent. |
| `approval.requested` | `approval` | A tool call needs a yes or no: `id`, `tool_name`, `input`, and `tool_use_id`, the call it asks about. |
| `approval.resolved` | `approval_id`, `outcome` | It was settled. `outcome` is `allowed` or `denied` when you answered, `auto_approved` when auto approve allowed it, and `withdrawn` when it no longer needed an answer, such as after Stop or Start over. Older servers leave `outcome` out. |
| `subagent.started` | `subagent` | The character sent a helper (a subagent) off to do part of its work: `id`, `task`. |
| `subagent.finished` | `subagent_id` | The helper reported back to the character, or was called back because the character was stopped or started over. |
| `session.auto_approve` | `auto_approve` | Auto approve was turned on (`true`) or off for the session. A new conversation starts with it off, so a server that keeps it on sends this again straight after `conversation.started`. |
| `session.avatar` | `avatar`, `file_avatar` | The avatar the character wears changed, by its id, or `null` for none, with the one the agents file gives it. It stays across `conversation.started`, and a new conversation says it again. See [Avatars](#avatars). |
| `session.model` | `model` | The model the character runs on changed: `fable`, `opus`, `sonnet` or `haiku`, or `null` for Claude Code's own default. It stays across `conversation.started`. See [The model](#the-model). |
| `session.context` | `context` | How full the character's Claude Code session is, and the model playing it: `model`, `used_tokens` (what its context holds as of its last call; its helpers' don't count), `compacts_at` (the tokens at which Claude Code compacts the conversation by itself), `context_window`, `auto_compact` (whether it does), and `spent_tokens` (the tokens the session has gone through in all, every call's, its helpers' included). Each is left out until it is known. A new conversation starts without one. See [How full a session is](#how-full-a-session-is). |
| `upload` | `upload` | A file was handed over: by you, straight before the message it went with, or by the character, as it saved it for you. `id`, `filename`, `content_type`, `size` (bytes), `speaker` (`You`, or the character's name), `path` (where it is on the server, and where the character finds it) and `shared_at` (seconds since 1970). Fetch it with `GET …/uploads/{id}`. See [Files in the conversations](#files-in-the-conversations). |

Clients skip event types they don't know, so new ones can be added.

A session's `conversation` is the whole conversation so far, oldest first, built from these events: each entry has a `type` of `message` (with `message`), `tool_use` (with `tool_use`), `approval` (with `approval`, and `outcome` once it was settled) or `upload` (with `upload`). An approval takes the place of the `tool_use` with its `tool_use_id`, so a call that asks first is in the conversation once. Answered approvals stay in it; `approvals` lists only the ones still waiting. Clients skip entries they don't know, and make a conversation from `messages` and `approvals` if a server from before it doesn't send one.

### Who is on the lot and its stream

The characters on the lot change while the server runs: an agent the Team Lead adds joins it, and one it takes away leaves it, with no restart (see [The Team Lead and the added agents](#the-team-lead-and-the-added-agents)). A joining agent's session starts with its first empty conversation, so `GET /v1/sessions` and `GET /v1/init` list it from then on; a leaving agent's session ends, its streams close, and its `/v1/sessions/{id}` routes answer `404`.

`GET /v1/sessions/events` tells a front end when that happens. It sends the roster as it is now, then again each time it changes, as an event of type `roster` whose `id` is the revision:

```
id: 2
event: roster
data: {"revision":2,"sessions":["builder","engineer","team-lead","conservationist","painter"]}
```

`sessions` has the id of each session, in the order the characters are on the lot, and `revision` goes up by one each time it changes, starting at 1. A front end compares `sessions` with the sessions it follows, and when they differ takes on everything again from `GET /v1/init`, as it does when it reconnects. A server from before agents could join and leave answers `404`, and a front end then only takes on who is there when it connects. An agent can't have `events` as its id.

### The lot and its stream

`GET /v1/lot` answers with everything built and planted:

```json
{
  "revision": 3,
  "items": [
    {"id": "buildings/restaurant.md", "category": "building", "kind": "restaurant", "name": "Luigi's",
     "x": 38, "y": 22, "width": 5, "depth": 4},
    {"id": "garden/roses.md", "category": "plant", "kind": "rose", "name": "Rose bed",
     "x": 20, "y": 30, "width": 3, "depth": 1, "color": "#D7263D"}
  ],
  "problems": ["buildings/office.md: it isn't on the lot: it doesn't start with the lines that say its kind and where it stands. See lot.md."],
  "blueprints": [
    {"id": "6F1C…", "kind": "cafe", "name": "Bean there", "file": "buildings/bean-there.md",
     "area": {"x": 18, "y": 28, "width": 4, "depth": 4}}
  ]
}
```

Each item is a file in the lot: its `category` is `building` or `plant`, its `kind` is in lowercase, `x` and `y` are its top left tile and `width` and `depth` how many tiles it covers, and `color` is `#RRGGBB` if it was given one. `problems` says what couldn't be put on the lot, and why. `blueprints` are the buildings you chose a spot for that the Builder is yet to build (see [Blueprints](#blueprints)); a front end takes a lot without them, from an older server, as having none. `revision` goes up by one each time anything changes; it is 1 once the server has looked at the lot, and starts again when the server restarts.

`GET /v1/lot/events` sends the whole lot as one `lot` event when it connects, and again each time it changes:

```
id: 3
event: lot
data: {"revision":3,"items":[…],"problems":[]}
```

There is nothing to catch up on: a client that reconnects is sent the lot as it is. Older front ends don't ask for the lot, and newer ones carry on without it if a server doesn't have one.

### The usage and its stream

`GET /v1/usage` answers with the last reading of Claude's 5-hour usage window, which the app shows as a ring and a countdown, and which its day follows:

```json
{
  "revision": 4,
  "window": {"utilization": 0.46, "resets_at": 1795366800, "started_at": 1795348800, "read_at": 1795359600}
}
```

`utilization` is how much of the window is used, from 0 to 1, and is left out if the reading only said when the window resets. `resets_at` is when it resets, `started_at` five hours before, and `read_at` when the reading came in, all in seconds since 1970. With nothing read yet, there's no `window`, and `revision` is 0. The window stays after it resets, until a run reports a new one, so the app knows its day is over.

The server reads it from what Claude Code says on every turn of a character's run (see [The usage limit](#the-usage-limit)), so it only hears while one of the characters is running: what your other Claude sessions use isn't seen until the next run here. The latest reading wins, whichever character it came from, and it is kept in `usage.json` in `ALIFE_STATE_DIR`, so a restart still knows it. The dummy characters make up a little use each time they're told something, in a window of their own that isn't kept.

`GET /v1/usage/events` sends the usage as one `usage` event when it connects, and again each time it changes:

```
id: 4
event: usage
data: {"revision":4,"window":{…}}
```

Older front ends don't ask for it, and newer ones carry on without it if a server doesn't have it.

## Voices

The app says what the characters say out loud, while you stand near them, with [Phonon](https://github.com/gradium-ai/xn-ptts) text to speech on the device. It needs a voice model, which it downloads from the server the first time: Phonon 31m, English, under the Apache 2.0 licence, with several dozen voices, a few of which go to the characters. Fetch it onto this Mac once:

```sh
./fetch-voice.sh
```

That downloads the model from the Phonon release the app is built against, checks it, and unpacks it into `~/a-life-voice` (or `ALIFE_VOICE_DIR`). Restart the server: it says whether it has found the model, and offers it at `/v1/voice/`. The app downloads it from there (about 160 MB, checked file by file), keeps it in its Application Support, and doesn't download it again unless the model there changes. Without a model the server answers `404`, and the characters keep quiet. Any other Phonon Core ML model bundle will do in its place, such as one you exported with voices of your own.

## Push notifications

The iPhone and iPad app can be told when a character finishes its work, while it is in the background or closed. Every character notifies: one notification per job, when it ends with nothing more to do (subtitled "Finished") or on an error (subtitled "Stopped"). Stopping a character, a job that runs into the usage limit (it carries on by itself, and that turn notifies when it ends) and a character waiting for your answer to a tool call don't notify. Only a job the server saw start notifies, so nothing is sent for what happened before it started.

The app registers the device with the server it is connected to when you turn on **Tell me when a character finishes** in its settings, and only devices registered with this server hear from it. The server keeps them in `devices.json` in `ALIFE_STATE_DIR`, with its own id, so a restart doesn't forget them, and forgets a device not seen for 90 days, or one Apple says is gone (such as after the app was deleted). The app registers again on every launch, so a phone in use is never forgotten.

### What a notification says, and what goes through Apple

The notification is titled with the character's name and says what it has been working on in that job, in a line the server puts together from the job's own events, without asking a model, so it costs nothing and is there the moment the job ends:

> Worked on “Add a plan for push notifications” for 12 min: changed push-notifications.md and README.md, ran 4 commands, sent 2 helpers.

That is the first line of what you asked to start the job (cut at a word near 60 characters, with its Markdown taken out), the names of the files it changed (`Edit`, `MultiEdit`, `Write` and `NotebookEdit`; up to three, then "and 4 more"), how many commands it ran and helpers it sent, and how long it took, at most 178 characters in all. A job that stopped on an error says "Stopped after 3 min, working on “…”." and not what the error was. With nothing to say, as for a question answered without any tools, it says "Engineer finished their work." That, and the character's name, is all that goes through Apple's push notification service: never the character's reply, the commands, the other tools' inputs or the errors. The payload carries only the reply's id (under `alife`, with the server's id, the character's, the conversation's and the event's), and tapping the notification opens the app on that character's conversation, at its reply, which the app loads from the server as it loads everything else.

The payload, as it goes to Apple:

```json
{
  "aps": {
    "alert": {"title": "Engineer", "subtitle": "Finished", "body": "Worked on “Add a plan for push notifications” for 12 min: …"},
    "sound": "default",
    "thread-id": "engineer",
    "category": "alife.finished",
    "interruption-level": "active"
  },
  "alife": {"server_id": "6B0E…", "session": "engineer", "conversation": "1F3C…", "message": "9A21…", "seq": 482, "kind": "finished"}
}
```

`thread-id` groups each character's notifications together. `category` says which actions the app offers on it: `alife.finished` for a job that finished (Reply and Open) and `alife.error` for one that stopped on an error (Open); the app registers them, and a kind this version doesn't know has none. Reply sends what you typed as an ordinary message to the character, through `POST /v1/sessions/{id}/messages` with an id of its own and no `via`, so it shows in the conversation as "You". The server doesn't know about the actions: it only sets the category. There's no badge, since the server can't know what you've seen, and each goes with `apns-priority` 10 and expires a day later, so a phone that was off for longer isn't sent yesterday's news. A notification Apple doesn't take, or turns away for being busy, isn't sent again.

### Setting it up

It needs an Apple developer account, and these steps can only be done by you:

1. **The App ID.** In Certificates, Identifiers & Profiles, under Identifiers, open `dev.neoneon.alife` (or your own bundle id) and turn on Push Notifications. Xcode does this for you if it manages signing.
2. **The key.** Under Keys, make a new key with Apple Push Notifications service (APNs), for sandbox and production. Download the `.p8` file (Apple lets you only once), and note its Key ID and your Team ID. One key serves every app and environment of your team.
3. **The app.** The project already has the Push Notifications entitlement (`ALife.entitlements`, with `aps-environment`), for iPhone and iPad builds only, so the Mac app is as it was. Build it onto your iPhone with your team, as for any other device build. A development build gets sandbox tokens; TestFlight and App Store builds get production ones, and the server sends to whichever each device registered with.
4. **The server.** Put the key where the server runs, set the four `ALIFE_APNS_*` settings (see [Settings](#settings)), and restart it. It says "Push notifications are on" as it starts.

```sh
ALIFE_APNS_KEY_FILE=~/AuthKey_ABC1234567.p8 \
ALIFE_APNS_KEY_ID=ABC1234567 \
ALIFE_APNS_TEAM_ID=TEAM123456 \
ALIFE_APNS_TOPIC=dev.neoneon.alife \
swift run ALifeServer
```

With none of them set, the server says "Push notifications are off" once and works as ever; devices can still register, and hear once it is set up. With some set but not all, or a key it can't read, it says which and carries on with notifications off, rather than not starting. If Apple turns the key, the team or the key id down, the server says so once in its log and keeps the devices.

The server reaches `api.push.apple.com` (or `api.sandbox.push.apple.com`) on port 443, going out. Nothing has to reach it from the internet, so it stays on your tailnet only.

- **In Docker,** copy the key next to `docker-compose.yml` as `AuthKey.p8`, for the container's `alife` (uid 1000) only (`chown 1000 AuthKey.p8 && chmod 600 AuthKey.p8`), uncomment its line under `volumes` there, which mounts it read-only at `/home/alife/a-life-apns/AuthKey.p8`, and the four lines in `.env` (see [`.env.example`](.env.example)), and `docker compose up -d`.
- **Without Docker,** put the key in `/home/alife/a-life-apns.p8`, readable by `alife` only (`chmod 600`), add the four lines to `/home/alife/a-life.env` with `ALIFE_APNS_KEY_FILE=/home/alife/a-life-apns.p8`, and `systemctl restart a-life-server`.
- **On a Mac,** set them as any other setting.

To try it: in the app's settings, once it says the server will tell this device, press **Send a test**, or with curl, with the device's token in hex:

```sh
curl -X POST http://localhost:8080/v1/devices/<token>/test
```

To try tapping one without a server, run the app in the iOS Simulator and drop a payload on it with `xcrun simctl push booted dev.neoneon.alife finished.apns`, where `finished.apns` is a payload like the one above, with the `alife` route of a character that is on the lot and a `server_id` the app has registered with.

## The characters

The characters are the built-in agents, the ones in the [agents file](#the-agents-file) and the ones the Team Lead adds, which are [explained below](#the-team-lead-and-the-added-agents). The table is of the built-in ones. Each character is one Claude Code session, started the way the Agent SDK starts one: the `claude` CLI in print mode, with stream-json going in on its stdin and coming out of its stdout, in the lot's directory (the a\*life Engineer's in your a\*life checkout). Each character is told who it is (`--append-system-prompt`), and has one helper of its own, a subagent defined for its session with `--agents`:

| Character | Its helper | What the helper does | Asks you before |
|---|---|---|---|
| **Builder** | `construction-worker` | Builds buildings: reads `lot.md` for room, then writes `buildings/<name>.md` with its kind and where it stands at the top, so it appears on the lot, and its rooms and a floor plan; or edits one that's there. Pulls one down with the server's `remove-from-lot` command, which deletes its file. | every change and command (Claude Code's `default` permission mode) |
| **a\*life Engineer** | `a-life-expert` | Changes a\*life itself, the app, `ALifeKit` and this server, in your a\*life checkout: knows its way around all of it, makes the change, keeps the tests and READMEs in step, and runs the tests. | every change and command (`default`) |
| **Team Lead** | `recruiter` | Adds a new agent, which joins the lot straight away: reads who is there, writes the new agent as the others are written, and adds it with the server's `add-agent` command, which checks it and leaves everyone else as they are. Changes any agent, the built-in ones too, once you've said yes, with `show-agent` and `edit-agent`, and puts one back with `reset-agent`. Takes away an agent it added, once you've said yes, with `remove-agent`, which never takes away a built-in agent or one in your agents file. See [The Team Lead and the added agents](#the-team-lead-and-the-added-agents). | every command (`default`) |
| **Conservationist** | `keeper` | Plants beds and puts out animals: reads `lot.md` for room and for the animals the app draws, then writes `garden/<bed>.md` with its kind and where it is at the top; or edits one that's there. Digs one up, or takes the animals in, with `remove-from-lot`. | every command, but not changes to files (`acceptEdits`) |

Each character has a colour of its own, which the front ends dress it in: the Builder's shirt is orange, the a\*life Engineer's purple, the Team Lead's teal and the Conservationist's green. Its helpers' sheep wear the same colour. Each speaks in a voice of its own too, chosen by its place on the lot.

Say "build me an office" to the Builder and it sends its construction worker off to build it: Claude Code calls its `Agent` tool with `subagent_type` `construction-worker`, which a front end sees as `subagent.started`, a sheep on the lot. The construction worker asks before it writes the file, as an approval on the Builder's session, labelled with who is asking (`construction-worker: buildings/office.md`). Once it reports back (`subagent.finished`), the Builder tells you what was built. The Conservationist works the same way with its keeper, but its changes to files on the lot go ahead without asking. Their helpers have Read, Glob, Grep, Write and Edit, and the characters are told to leave the building and the planting to them.

Their helpers have Bash too, but are told to use it for one thing only: taking a building or a bed off the lot, which they can't do by writing or editing a file. Say "pull down the barn" to the Builder and its construction worker runs the server's own command:

```sh
"$ALIFE_SERVER_COMMAND" remove-from-lot buildings/barn.md
```

`remove-from-lot` deletes the one file it is given, as `lot.md` lists it (or by its name alone), and nothing else: only a Markdown file directly in the character's own folder of the lot, `buildings/` for the Builder and `garden/` for the Conservationist. The server tells every session the lot it works on, in `ALIFE_LOT_DIR`, and whose session it is, in `ALIFE_CHARACTER`, and the command goes by that, so the keeper can never take a building away, nor the construction worker a bed, and no other character can use it at all. It refuses another folder, a path that climbs out of the folder or into one below it, a link (or a folder that is one), a file that isn't Markdown and one that isn't there, says why, and leaves everything as it is. Like any command, it asks you first, on the Builder's session and on the Conservationist's alike (`construction-worker: "$ALIFE_SERVER_COMMAND" remove-from-lot buildings/barn.md`), and the building or bed leaves the lot within a second of your yes. You can run it yourself as `ALIFE_CHARACTER=builder swift run ALifeServer remove-from-lot buildings/barn.md`, with `ALIFE_LOT_DIR` set if your lot isn't `~/a-life-lot`.

How a session maps onto the events:

| Claude Code | Event |
|---|---|
| Something you say | `message` from `You`, sent to the CLI as a user message. Said mid-turn, Claude Code takes it up at its next step. |
| A text reply from the character | `message` from the character, each one in a turn, not only the last. Its helpers' own replies stay with the character. |
| A tool call | `tool.used`, and `session.activity`: the tool's name, such as `bash`, or `agent` while a helper is out |
| A call to the `Agent` tool, or `Task` in older versions | `subagent.started`, until the call returns or Claude Code reports the task done: `subagent.finished` |
| A permission request (`can_use_tool`) | Nothing, if it is to read or write a file in the character's home: Claude Code is told yes at once (see [A home of its own](#a-home-of-its-own)). Otherwise `approval.requested`, and the session is idle with `requires_action` until you answer. Allowing or denying goes back to Claude Code as the answer, and is `approval.resolved` with `allowed` or `denied`; with auto approve on, Claude Code is told yes at once and it is `auto_approved`, without waiting; one Claude Code no longer needs is `withdrawn`. |
| The end of a turn (`result`) | `session.status` idle with `end_turn`. If it ended in an error, such as not being logged in, the error is a `message` of kind `error`. |
| Switching the model (`PUT …/model`) | `session.model`, and the control request `set_model`, while its Claude Code runs; its answer's `model`, the full id, goes to `session.context`. See [The model](#the-model). |
| The model (the `init` message's `model`), the usage on each of the character's own replies (and its helpers', for the tokens spent), and `get_context_usage`'s answers | `session.context`. See [How full a session is](#how-full-a-session-is). |
| The 5-hour usage limit (a `rate_limit_event` that is `rejected`, then the error `rate_limit`) | `session.status` idle with `usage_limit` and `resumes_at`, and later a `message` from `a*life`, "please continue". See [The usage limit](#the-usage-limit). |

- **Talking to a character** while it works is fine: Claude Code takes what you say up at its next step. While it waits for an approval, messages to it are refused with `409` until the approval is answered.
- **Interrupting** stops the character's turn, withdraws a pending approval and calls its helpers back. The others carry on.
- **Starting over** stops the character's Claude Code session; the next thing you say starts a new one. What was built stays on the lot, and what it remembers stays in its home.
- **If Claude Code stops by itself**, the error is shown in the conversation and the next thing you say resumes the same session (`--resume`).
- Helpers run in the foreground (`CLAUDE_CODE_DISABLE_BACKGROUND_TASKS=1`): the character waits for its helper to report back before it carries on, so it stays at work in the office meanwhile. Helpers that Claude Code runs in the background anyway are followed until they report back.
- Each session is saved like any other Claude Code session. The server logs each one's id when it starts, so `claude --resume <id>` in the directory the character works in (the lot, or the a\*life Engineer's checkout) picks the conversation up in a terminal. The server itself keeps no conversations: after a restart, every character starts a new session, unless it was waiting for the usage limit.

### The model

Each character runs on the model the agents file gives it (`model`), by Claude Code's simple name for the latest of each family: `fable`, `opus`, `sonnet` or `haiku`; one without runs on Claude Code's own default. The server starts its Claude Code with `--model`. Its helper runs on the same model, unless the agents file gives the helper one of its own.

The app's model picker, by the field you type in, changes it (`PUT /v1/sessions/{id}/model`), for every front end (`session.model`):

- **At once, while its Claude Code runs**: the server sends the control request `set_model`, and Claude Code switches from its next call to the model, even in the middle of a turn, and while it waits for you or for the usage limit. The conversation goes on, in the same session. Its answer says the model it runs on now, as a full id such as `claude-opus-5-5`, which goes to the context ring. If it refuses, the character stays on the model it had, and the conversation says why.
- **Otherwise from its next start**, with `--model`; the ring shows the new model's version straight away if it is known.
- **It stays** across starting over, and across a restart of the server: a choice is kept in `models.json` in `ALIFE_STATE_DIR`, with the agents file's model at the time, until the agents file gives the character another model, which then wins. Choosing the agents file's own model, or "As in the agents file", forgets it.

The versions the simple names stand for, such as Opus 5.5 for `opus`, come from Claude Code's answer to `initialize`, its `models`. The server asks a Claude Code of its own once when it starts, with nothing else to do (so it takes no turn and calls no model), and again each time a character's Claude Code starts, and offers them at `GET /v1/models`. Until it has an answer, the models go by their plain names. The dummy characters take a model from the picker but run on none, and their choices aren't kept.

### Avatars

Each character can wear an avatar: a little black-and-white pixel picture, a robot or a monster, that the front ends show it by, in the list of characters and at the top of its conversation. The server keeps them, sixteen in all, in `AvatarCatalogue.swift`, and only there: `GET /v1/avatars` hands each front end every one, with its `id`, `name`, `kind` and its rows of 12 pixels, and the front end draws it itself, so the a\*life apps and the Light Phone tool always draw the same ones. The server checks them when it starts, and says in its log if one isn't right.

| Robots | Monsters |
|---|---|
| `bolt`, `gearhead`, `sentry`, `blinky`, `rivet`, `tin`, `sparky`, `chip` | `fang`, `grub`, `peeper`, `inky`, `gloop`, `grumble`, `spike`, `boo` |

A character wears one by its id, which never changes, whatever its name. The agents file gives it one with `avatar` (see [The agents file](#the-agents-file)); one the server doesn't have is ignored, with a warning in the log, and the character wears none. The front ends take ids as they are, so other kinds of id could come later.

The avatar picker in each front end (Choose avatar in the conversation's More menu, and Avatar in the Light Phone tool's More) changes it (`PUT /v1/sessions/{id}/avatar`), for every front end (`session.avatar`). As with [the model](#the-model), the choice stays across starting over, and across a restart of the server: it is kept in `avatars.json` in `ALIFE_STATE_DIR`, with the agents file's avatar at the time, until the agents file gives the character another one, which then wins, or until the server no longer has the avatar chosen. Going back to the agents file's forgets it. The dummy characters' choices aren't kept.

A character without an avatar, and every character on a server from before there were any, shows as it always has: its colour and its name.

### How full a session is

The app shows how full the session of the character you're talking to is, as a ring under the usage gauge: how far its context is to the point where Claude Code compacts the conversation by itself. The screen on each working character's desk shows it too, with the tokens its session has gone through. The server tells it in `session.context`:

- **Where it compacts** is Claude Code's to say, as it depends on the model's window, a margin it keeps for the summary, `CLAUDE_CODE_AUTO_COMPACT_WINDOW`, `CLAUDE_AUTOCOMPACT_PCT_OVERRIDE`, the `autoCompactWindow` setting (`/autocompact`) and more besides. So the server asks it, with the control request `get_context_usage`, the one behind `/context` and the Agent SDK's `getContextUsage()`: when the CLI starts, after each turn, and after it compacts (`compact_boundary`), one question at a time. From the answer it takes `model`, `totalTokens`, `autoCompactThreshold` (`compacts_at`), `isAutoCompactEnabled` (`auto_compact`) and `maxTokens` (`context_window`).
- **Between answers** the tokens follow the usage on each of the character's own replies: `input_tokens`, `cache_creation_input_tokens`, `cache_read_input_tokens` and `output_tokens` added up. Its helpers' replies have contexts of their own and are left out. The model comes from the `init` message, and from each reply.
- **The tokens spent** (`spent_tokens`) add up the same four on every call to the model, the character's and its helpers' alike. Claude Code writes a line for each part of a reply, each with the whole call's usage, so the lines of one call, by the message's `id`, count once. The dummy characters add up what their made-up context holds after each step.
- **If Claude Code won't say** (it answers the request with an error), it isn't asked again until the CLI starts again, and the ring measures against the whole window instead, from the `contextWindow` of the character's model in the turn's `modelUsage`. With auto-compact off, there's no `compacts_at`, and the ring measures against the window too.
- The characters compact by your own Claude Code settings: nothing in the agents file changes them.
- Starting over forgets it; a session that is resumed after the CLI stopped keeps it until the new run says otherwise. Nothing of it is kept across a restart of the server.
- This was written from what Claude Code 2.1.323's own code says about these messages, not yet checked against a real run.

### The usage limit

When a character's turn ends on Claude's 5-hour usage limit, it doesn't give up: it waits for the limit to reset, and a minute after, the server says "please continue" into the same Claude Code session, on the CLI if it is still running, or resuming it with `--resume` if it has exited. Meanwhile the session is idle with `usage_limit`, and `resumes_at` says when it carries on; the app shows "Back at 15:01". What Claude Code said about the limit isn't shown as an error. "please continue" is a `message` of kind `user` from `a*life`, so you can tell it from what you said. If the character runs into the limit again, it waits again.

- **Telling it anything yourself**, stopping it or starting it over calls the wait off.
- **Only the 5-hour limit** is waited out: Claude Code's `rate_limit_event` with `rateLimitType` `five_hour`, or a limit of no known type that resets within five hours. The weekly limits, and spend limits and the like, are shown as an error, as before.
- **How it tells.** Claude Code 2.1 writes a `rate_limit_event` whenever what it knows about the limits changes, with `rate_limit_info`: its `status` (`allowed`, `allowed_warning` or `rejected`), `resetsAt` in seconds since 1970 and `rateLimitType`. The turn then fails with an assistant message whose `error` is `rate_limit`, saying something like "You've hit your session limit · resets 3pm (Europe/Berlin)", and an error `result`. Without the event, the server reads when it resets from that line, or from the older "Claude AI usage limit reached|<seconds since 1970>".
- **Across a restart.** Who is waiting is kept in `continues.json` in `ALIFE_STATE_DIR` (`~/a-life-state`): for each character, its id, its Claude Code session, the conversation whose files it has (see [Files in the conversations](#files-in-the-conversations); servers from before it leave it out) and when the limit resets, in seconds since 1970. The server reads it when it starts, keeps that conversation's files, and waits again, or carries on ten seconds after starting if the limit has reset meanwhile, with the same files. An entry goes once the character has been told to carry on, or the wait is called off, and the file goes once nobody is waiting:

```json
[
  {
    "character" : "builder",
    "claude_session_id" : "1f0c2b6e-…",
    "conversation_id" : "8d2e41aa-…",
    "resets_at" : 1763820000
  }
]
```

- **How much is used.** Every turn, even an ordinary one, Claude Code 2.1 writes a `rate_limit_event` from the `anthropic-ratelimit-unified-*` headers of its responses, and its `rate_limit_info` has `unifiedWindows`: for `five_hour` and `seven_day`, `utilization` (a share: 0.46 is 46%), `resetsAt` and `status`. The `five_hour` window becomes the server's usage reading (see [The usage and its stream](#the-usage-and-its-stream)); without it, a `five_hour` `rateLimitType` gives when it resets, and how much is used stays as it was for that window. A turn that ends on the 5-hour limit reads as all used. `seven_day` is read, but not shown yet.

### Files in the conversations

Pictures, videos and other files go both ways in a conversation, and the server keeps them for as long as the conversation lasts, in `ALIFE_UPLOADS_DIR` (`uploads` in `ALIFE_STATE_DIR` unless set), a folder per character with a folder per conversation in it:

```
uploads/<character>/<conversation>/<upload id>/<file name>   what was handed over, either way
uploads/<character>/<conversation>/for-you/                  what the character saves for you
```

A file can be 15 MB at most (`Upload.maxSize` in `ALifeAPI`), either way. Each shows in the conversation where it was handed over, as an `upload` event and entry.

- **You to the character.** A front end uploads each file (`POST …/uploads`), then sends the message with their ids (`attachments`). The character is told with what you said: a picture block for each PNG, JPEG, GIF or WebP small enough for Claude to look at, so it sees it straight away, and for every file a line such as `Attached: plan.pdf (application/pdf, 240 KB) at /…/uploads/builder/…/plan.pdf`, so it can open, copy or run tools on any file, a video too. The a\*life app scales a picture down before it uploads it if Claude couldn't look at it as it is.
- **The character to you.** Its Claude Code is given the conversation's folder with `--add-dir`, and told, in its system prompt with its role: "To hand a file to the person, save it in `…/for-you`; it shows up in the conversation." The server looks in `for-you` after each tool's result and at the end of each turn (not all the time), and moves each file it finds in with the others, as the character's, in an `upload` event. Folders, links and hidden files stay where they are. A file over 15 MB stays too, is logged, and the character is told so, once, with whatever it is told next. Its permission mode decides whether saving there asks, as in its own workspace: with `default` its Write asks you, with `acceptEdits` it goes ahead, and in `plan` mode it can't save at all. Reading what you handed it never asks.
- **How long they're kept.** A conversation's files go when the character is started over, and all of a character's when it leaves the lot. When the server starts, before it takes any request, it throws away every conversation's files but those of the characters waiting for the usage limit, which carry on in theirs after the restart (`conversation_id` in `continues.json`, above); what else is in the folder is left alone, and logged. Stopping the server throws nothing away; the next start does.
- **In Docker** they're in the `state` volume, with the rest. A reverse proxy in front of the server, other than `tailscale serve`, may need its limit on the size of a request raised to 15 MB.
- The dummy characters take files as Claude Code sessions do, and hand none back.

### A home of its own

Each character has a home, a folder of its own in `ALIFE_HOMES_DIR` (`~/a-life-homes` unless set, the `homes` volume in Docker), named after its id, where it keeps what it wants to remember from one conversation to the next:

```
a-life-homes/<id>/HOME.md               whose home it is, for you
a-life-homes/<id>/memory/MEMORY.md      the index of its memories, a line each
a-life-homes/<id>/memory/<memory>.md    a memory each, starting with name, description, type and updated
a-life-homes/<id>/notes/                anything else it keeps
```

The home is a\*life's, not Claude Code's: plain Markdown, which whatever model plays the character could read and write as it is.

- **It is told.** After its role, each character is told where its home is, what to remember there and how, and shown `MEMORY.md` as it is when its Claude Code starts, cut off after 200 lines, saying so. Its helper is told at the end of its own prompt: where the home is, to read the index before it starts, and to add or change memories and notes there in the same way. A helper without Write or Edit, such as the recruiter, is told to say what is worth remembering when it reports back instead. Whatever it runs finds the home in `ALIFE_HOME`.
- **It isn't asked about it.** The home is one of the session's directories (`--add-dir`), and the session starts with settings (`--settings`) that let it and its helper read and write there whatever its permission mode: `Read(//<home>/**)` and `Edit(//<home>/**)`, for its own home only, never the folder of homes or another character's. Should Claude Code ask all the same, the server lets Read, Write, Edit and MultiEdit through without asking you, and nothing shows in the conversation, as long as the file is really in the home: `home/../lot` and a link out of the home are asked about as ever. Shell commands in the home are asked about as any are.
- **In `plan` mode** a character can't write at all, so it is only let read its home, and is told so; its helper too.
- **Claude Code's own memory is off** for the characters' sessions (`CLAUDE_CODE_DISABLE_AUTO_MEMORY=1`, and `autoMemoryEnabled: false` in the same settings), so there is one place they remember things, and they aren't told about two. Your own Claude Code sessions, on your Mac or with `claude` in the container, keep theirs. The memories Claude Code kept for the characters before were brought over into their homes (see [Updating](#updating)); its old folders, in `projects/<slug>/memory` in `CLAUDE_CONFIG_DIR`, aren't read any more, and you can delete them once the homes look right.
- **It outlasts** a restart, an update and starting over, whichever conversation the character is in. An agent taken out of the agents file by hand leaves its home where it is, and finds it again if it comes back with the same id. An agent the Team Lead takes away leaves its home in `.departed` (see [The Team Lead and the added agents](#the-team-lead-and-the-added-agents)). The built-in agents never leave, so their homes are always there.
- **Renamed**, with the same id, a character keeps its home, and the server brings the name in `HOME.md` up to date. Given a new id, it starts with an empty home: to keep its memories, stop the server and move the folder, such as `mv ~/a-life-homes/old-id ~/a-life-homes/new-id`. The server lists, at every start, the homes no character on the lot has.
- The dummy characters have homes too, but their scripts don't use them.

### The a\*life Engineer and the a\*life checkout

The a\*life Engineer doesn't work on the lot. It works on a\*life itself, the app, `ALifeKit` and this server, as an ordinary Claude Code session in your a\*life checkout (`works_in: a-life` in the [agents file](#the-agents-file)). That is the checkout the server was built from, the one you ran `swift run` in, unless you point `ALIFE_REPO_DIR` at another, such as a second clone or a worktree that you'd rather it changed:

```sh
ALIFE_REPO_DIR=~/code/a-life-workshop swift run ALifeServer
```

The server says where the a\*life Engineer works when it starts, or warns that it can't find a checkout; the a\*life Engineer can't start until it has one. On a server of your own, it has a checkout there: see [Git on the server](#git-on-the-server).

Tell it "make the sheep jump when they take off" and it works out what's wanted and sends its a\*life expert off: the `a-life-expert` subagent, which knows a\*life inside out, from what each file of the app, the package and the server does to how the code and its READMEs are written and which tests cover what. The a\*life Engineer sends it for anything that changes a\*life, and answers questions about how a\*life works itself, by reading the code. The a\*life expert has Read, Glob, Grep, Write, Edit and Bash. It looks at `git status` first, so it doesn't undo changes of your own, makes the change with its tests, runs `swift test` for the packages it touched, and reports back what it changed and how the tests went. The a\*life Engineer's session runs in the `default` permission mode, so its changes and commands ask you first, labelled with who is asking (`a-life-expert: swift test --package-path a-life-server`).

It leaves its changes in the working tree for you to look over, and doesn't commit, push or switch branches unless you ask it to. A change to the server takes effect once you restart it, and a change to the app once you build it again.

### A character for another project

A character can work on a project of your own instead of the lot or a\*life, so that you can hand it the work on another app: give it a `project` in the [agents file](#the-agents-file) instead of `works_in`. Its session is an ordinary Claude Code session in the project's directory, as the a\*life Engineer's is in the a\*life checkout, with its own helper, and it walks the lot like everyone else. The project is either a directory that is already on your Mac:

```yaml
  - id: app-engineer
    name: App Engineer
    project:
      path: ~/Development/my-app
    ...
```

or a git repository, at its ssh address (`git@...`, not `https://...`), which the server clones for it:

```yaml
    project:
      repo: git@github.com:you/my-app.git   # its ssh address, not https://
      branch: main                          # optional: the repository's default unless set
```

or several git repositories, such as an app and its server, which the server clones side by side so that the character can work on them all at once:

```yaml
    project:
      repos:
        - repo: git@github.com:you/my-app.git
        - repo: git@github.com:you/my-server.git
          branch: main                      # optional, for each repo
```

A `path` is a full path, or one from `~`, and has to be there when the server starts; the server won't start if it isn't. A `repo` is cloned the first time the server starts with it, into `~/a-life-projects/<id>` (or under `ALIFE_PROJECTS_DIR`), at its `branch` if there is one. On later starts the server uses that clone as it is: it doesn't fetch, pull or switch branches, so whatever the character or you did in it is kept. `repos` are cloned the same way, each into `~/a-life-projects/<id>/<name>`, where its name is the last part of its address without `.git`, as `git clone` would name it (`my-app` and `my-server` above), and the character's session works in `~/a-life-projects/<id>`, with all of them; no two of a character's repos can have the same name. To start afresh, delete the clone and restart the server. If something that isn't a git checkout is in its place, the server leaves it alone. The clone runs `git` with your own ssh key, without asking for a password, so give each repository's ssh address, such as `git@github.com:you/my-app.git`, and have a key that works without you (in `ssh-agent` or without a passphrase). An `https://` address would ask for a password nobody is there to type in, so the clone would fail and the character would have nothing to work on; the server won't start with one, and says which ssh address to use instead.

When it starts, the server says which directory each character works in, and whether it cloned a project just now or found it from before. If a clone fails, even one of a character's several, it says why and carries on: the others work as usual, and that character says why when you talk to it, until the clone works on a later start.

The shipped [`agents.yaml`](Sources/ALifeServer/agents.yaml) has no such character switched on, since a project is somebody's own, but it ends with one, the App Engineer, commented out: copy it into [your own agents file](#the-agents-file), take the `#`s off, point it at your project, and restart the server.

### The Team Lead and the added agents

The Team Lead adds new agents to the lot, changes any agent on it, and takes away the ones it added, so that you can have someone new on the lot, or someone there work differently, without writing their entry yourself. Tell it "I'd like a Painter who paints the houses" and it works out with you who they are: their name, what they do, where they work (the lot, a\*life, or a project of yours, a directory or a git repository's ssh address), their colour, how careful they should be, and how strong a model they need (unless you say, the recruiter gives `haiku` to one who builds or plants on the lot, `sonnet` to one who mostly talks, and `opus` to an engineer). Then it sends its recruiter off, the `recruiter` subagent, which reads the files that say who is there, writes the new agent the way the others are written, with a role and a helper of its own, and adds it with the server's own command:

```sh
"$ALIFE_SERVER_COMMAND" add-agent <<'AGENT'
id: painter
name: Painter
color: "#3366CC"
...
AGENT
```

There are three kinds of agent, and the Team Lead's changes to the first two lie over them:

1. **The built-in agents** are part of the server: the Team Lead, the Builder, the Conservationist and the a\*life Engineer (`engineer`, kept as its id when it was renamed). They are always there, and nothing can take them away, nor can the agents file change them. They are defined in [`Sources/ALifeServer/builtin-agents.yaml`](Sources/ALifeServer/builtin-agents.yaml), which ships with the server, in the same format as the agents file, and update whenever the server does, in every field the Team Lead hasn't changed.
2. **Your own agents** are the ones in the [agents file](#the-agents-file), `ALIFE_AGENTS_FILE`. Only you edit it; nothing the server or the Team Lead does writes to it. Every agent in it is always there, and the Team Lead can't take one away: it tells you to take it out of the file yourself.
3. **The added agents** are the ones the Team Lead adds, in the file `ALIFE_ADDED_AGENTS_FILE` names: `added-agents.yaml` in `ALIFE_STATE_DIR` unless set (in Docker, in the `cast` volume, so it outlasts a new image). It is written as the agents file is, and the server logs where it is when it starts.

**The overrides** are the Team Lead's changes to the first two kinds, in the file `ALIFE_AGENT_OVERRIDES_FILE` names: `agent-overrides.yaml` in `ALIFE_STATE_DIR` unless set (in Docker, in the `cast` volume, next to the added agents file). For each agent, by its id, it has only the fields that are changed, written as the agents file writes them:

```yaml
overrides:
  builder:
    model: opus
    helper:
      tools: [Read, Glob, Grep, Write, Edit, Bash]
```

The server lays them over the agent as it loads it: a field there takes the place of the agent's own, a helper's fields go one by one, and where the agent works goes as a whole (a `works_in` there takes the place of a `project`, and the other way round). The agent that makes is checked just as one in the agents file is, so an override can't make an agent the files couldn't have. An override for an added agent is ignored, with a warning, since those are changed in their own file; so is one for an id that isn't on the lot, which is kept for when it comes back. The server logs which agents are changed when it starts.

The server loads them in that order: the built-in agents, then the agents file's, then the added ones, with the overrides laid over the first two. An id or name that two agents share is a mistake: an entry in the agents file or the added file that is a built-in agent (by its id or its name, in any case) is left out, with a warning in the log saying so and which entry, so that a copy of an agents file from before the server had agents built in can't hide the new roles; the same id or name in both the agents file and the added file stops the server, with a message that names both files. An agents file that lists no agents, or isn't there at all, is fine, since the built-in agents are always on the lot.

The server gives every Claude Code session it starts `ALIFE_AGENTS_FILE`, the agents file; `ALIFE_ADDED_AGENTS_FILE`, the added agents file; `ALIFE_AGENT_OVERRIDES_FILE`, the overrides file; and `ALIFE_SERVER_COMMAND`, its own command. The recruiter sees who is there with `show-agent` (below) and the files, and changes them only with the commands. `add-agent` takes a new agent's fields on its standard input (or from the file named after it), as an agent in the file has them, with or without the `- ` in front. It checks the new agent as the server checks the files when it starts, refuses an id or a name that a built-in agent, an agent in the agents file or an added agent already has (saying whose), then adds it after the last added agent, making the file if it isn't there. The other added agents and the file's comments stay as they are, word for word: if the new agent can't be added without changing them, or anything about it is wrong, the file isn't touched, and the command says what's wrong and where, so the recruiter can fix it and try again. You can run it yourself, too, as `swift run ALifeServer add-agent < painter.yaml`; nothing else of the server starts.

The Team Lead works on the lot but leaves it alone, and its recruiter has Read, Glob, Grep and Bash but neither Write nor Edit: it never writes a file itself. Its session runs in the `default` permission mode, so `add-agent` asks you first (`recruiter: "$ALIFE_SERVER_COMMAND" add-agent ...`), and you see the new agent before it's added.

**The agent joins the lot straight away, with no restart.** The commands run as processes of their own, so they only write the added agents file or the overrides file. The server watches both, every second, and when one changes it makes a session for each agent that has joined (cloning its project first, if it works on a git repository), ends the session of each that has left, makes the session of each that has changed again, as it is now, and tells the front ends with a new roster on [`GET /v1/sessions/events`](#who-is-on-the-lot-and-its-stream); a front end that follows the server shows the new character, or drops the one that has gone, without reconnecting. There is no route on the server to call for it, so nothing new can be reached from the network. With no server running, the command still just writes the file, and the agent is there when the server starts. If a file is wrong after someone edits it by hand, or clashes with the agents file, the server logs what and where, and the lot stays as it was until it is put right.

The Team Lead takes agents away, too, but only the ones it added. Say "Let the Painter go" and it asks you first, naming the agent ("Shall I take the Painter away?"), and only once you've clearly said yes does it send its recruiter off to take it away, with another of the server's commands:

```sh
"$ALIFE_SERVER_COMMAND" remove-agent painter              # only says who that is
"$ALIFE_SERVER_COMMAND" remove-agent painter --confirmed  # takes them away
```

`remove-agent` takes the agent's id (or its name). Without `--confirmed` it changes nothing: it only says who the agent is, or why they can't be taken away, so the recruiter can check before it asks again. With `--confirmed` it takes the agent out of the added agents file, with the comments right above it, and leaves the other agents and the rest of the file as they are, word for word, and the agent leaves the lot at once. Asked to take away a built-in agent, it says that it is built into the server and always stays; asked to take away one in the agents file, it says that it is always there and that you take it out of that file yourself (and restart the server). It also refuses an agent that isn't there, and one it can't take out without changing the others; each time it says why, and no file is touched. As with adding, the recruiter's command asks you first (`recruiter: "$ALIFE_SERVER_COMMAND" remove-agent painter --confirmed`), so you say yes twice: to the Team Lead, and to the command. Whatever the agent left behind, such as their project's clone in `ALIFE_PROJECTS_DIR`, stays where it is, and so do the model choice it was given in the app (`models.json`) and its Claude Code sessions. You can run it yourself, as `swift run ALifeServer remove-agent painter --confirmed`.

**Their home goes to `.departed`.** As an agent the Team Lead took away leaves the lot, the server moves its [home](#a-home-of-its-own) to `.departed/<id>-<date>` in `ALIFE_HOMES_DIR`, such as `~/a-life-homes/.departed/painter-2026-12-24`, rather than deleting it, and says so in the log; `remove-agent` says where it goes, too. So an agent added later with the same id, who may be someone else, starts with an empty home, and the memories are still there: to give them back, stop the server and move the folder back, such as `mv ~/a-life-homes/.departed/painter-2026-12-24 ~/a-life-homes/painter`. An agent taken away twice on the same day doesn't go over the first: the second goes to `painter-2026-12-24-2`. The departed homes stay until you delete them. An added agent changed by hand in the added agents file leaves and joins again as it is now, and keeps its home. Only the added agents' homes are ever moved: the built-in agents never leave, and an agent you take out of the agents file isn't seen leaving, only missing at the next start, so its home stays where it is, listed in the log among the homes no character on the lot has, and it finds it again if you put it back with the same id. With no server running when an agent is taken away, its home stays where it is too, and is listed the same way.

**The Team Lead changes any agent**, the built-in ones and itself included, your own and the ones it added: everything in its entry but its id, which its session, its URLs and its home go by. That is its name, colour, permission mode, model, where it works, what it is for (`about`), its role, whether it changes things, its avatar, and its helper's name, tools, model, description and prompt. Say "Put the Builder on opus" and it works the change out with you, says it back, naming the agent and the change ("Shall I put the Builder on opus?"), and only once you've clearly said yes does it send its recruiter, which reads the agent first and then changes it:

```sh
"$ALIFE_SERVER_COMMAND" show-agent builder        # every field of the Builder, and where it comes from
"$ALIFE_SERVER_COMMAND" show-agent --all          # every agent on the lot
"$ALIFE_SERVER_COMMAND" edit-agent builder <<< 'model: opus'              # only shows the change
"$ALIFE_SERVER_COMMAND" edit-agent builder --confirmed <<< 'model: opus'  # makes it
```

`show-agent` takes an agent's id or name, or `--all`, and prints every field of each agent as it is now, overrides and all, written as the agents file writes them, after a line that says whether it is built in, your own (and in which file) or added, and which of its fields are changed. It is how the recruiter reads the built-in agents, which aren't in any file it can read, and it changes nothing.

`edit-agent` takes the agent's id (or its name), and the fields to change on its standard input (or from the file named after the id), as an agent in the file has them, unindented: only the ones given change, a helper's fields one by one, and a role or a prompt as a whole new text. Without `--confirmed` it changes nothing: it prints each field that would change, before and after, so the recruiter can check it is the change you said yes to. With `--confirmed` it writes: for a built-in agent, or one of yours, the overrides file, keeping only the fields that differ from the agent's own, so a field changed back is no longer overridden; for an added agent, its entry in the added agents file, written afresh where it was, with the comments above it, the other agents and the rest of the file as they are, word for word. Neither the built-in agents nor your agents file are ever written. It refuses a new id, a name or a colour another agent has (saying whose), and anything the server would refuse in the files, and then touches no file. The recruiter's command asks you first, as `remove-agent`'s does, so you say yes twice.

`reset-agent` takes the Team Lead's changes to a built-in agent, or one of yours, out of the overrides file again, so it is as the server or the agents file has it: those to the fields named after the id, such as `reset-agent builder model helper.tools` (with `helper` for all of a helper's, and `works_in` or `project` for where it works), or all of them. Like `edit-agent`, it only shows what would change until it is given `--confirmed`. An added agent has no original to go back to, and it says so. You can run all three yourself, such as `swift run ALifeServer show-agent --all`.

**A changed agent comes back straight away**, as the server sees the file change: its session ends and is made again, as it is now, so its conversation starts over, but its [home](#a-home-of-its-own), with its memories and notes, stays as it is. A model or an avatar chosen for it in the app stays too, unless the change gives it another model or avatar, which then wins, just as when you change the agents file. The Team Lead says so before you say yes, and says plainly, before it changes itself, that its own conversation ends with the change, and that a change to its role or its recruiter could take away what lets it add, change and take away agents; `reset-agent team-lead`, run yourself, puts it back. A built-in agent the Team Lead has changed still updates with the server in every other field. Your own agents you can still change by editing the agents file, and restarting the server; a field the Team Lead has overridden wins over the file until it is reset. An added agent edited by hand in the added agents file is picked up as the commands' changes are.

### The agents file

The agents file is your own: a YAML file of characters you want on the lot all the time, which the server reads once when it starts. The server ships with [`Sources/ALifeServer/agents.yaml`](Sources/ALifeServer/agents.yaml), which lists no agents: it is a template, with a comment at the top that describes every field, and an example, the App Engineer, commented out. The characters a\*life always has, the Builder, the a\*life Engineer, the Team Lead and the Conservationist, are built into the server instead, so they aren't in it; to change one, ask the Team Lead, which keeps its changes in the overrides file: see [The Team Lead and the added agents](#the-team-lead-and-the-added-agents). Add an agent to the file and restart the server to have a character of your own, or to change one; to drop one, take it out. The server logs where the file is and who it lists, and an entry in it that is a built-in agent is ignored, with a warning. The Team Lead never writes to it: its changes to your agents go in the overrides file, `ALIFE_AGENT_OVERRIDES_FILE`, and a field it has changed wins over this file's until it is put back.

Keep a file of your own outside the checkout, so it isn't committed and a `git pull` doesn't change it, and point `ALIFE_AGENTS_FILE` at it. Start from a copy of the shipped one:

```sh
mkdir -p ~/.config/a-life
cp Sources/ALifeServer/agents.yaml ~/.config/a-life/agents.yaml
ALIFE_AGENTS_FILE=~/.config/a-life/agents.yaml swift run ALifeServer
```

The server only reads that file when `ALIFE_AGENTS_FILE` says so, wherever you run it: in your shell's profile (`export ALIFE_AGENTS_FILE=~/.config/a-life/agents.yaml`), in the scheme's environment variables in Xcode (where `~` works too), in `/home/alife/a-life.env` [under systemd](#without-docker), or in the `cast` volume [in Docker](#run-it-on-a-server). When it starts, the server says which files it read the cast from, and who is in each.

The front ends pick the cast up when they next connect (or at once, for the agents the Team Lead adds). Each character is one entry under `agents`, in the order the front ends list them, after the built-in agents:

```yaml
agents:
  - id: painter             # the session's id, used in its URLs
    name: Painter           # what the front ends call it
    color: "#3366CC"        # optional: its shirt, which its helper's sheep wear too
    permission_mode: acceptEdits  # optional: what Claude Code asks you before doing; default unless set
    model: haiku            # optional: fable, opus, sonnet or haiku; Claude Code's default unless set
    works_in: lot           # optional: lot, or a-life for your a*life checkout; lot unless set
    # project: {path: ~/Development/my-app}  # optional, instead of works_in: a project of your own
    changes_things: true    # optional: the dummy's script; false unless set
    about: Paints the walls of buildings on the lot  # optional: what it is for, in a line
    role: |                 # who it is, added to Claude Code's system prompt
      You are the Painter, a character in a*life, a little life sim. ...
    helper:                 # the subagent it sends off to do its work
      name: brush
      tools: [Read, Glob, Grep, Write, Edit]
      # model: sonnet       # optional: its own model; its character's unless set
      description: |        # when to send it; Claude Code reads this to decide
        The Painter's brush. Paints the walls of buildings on the lot.
      prompt: |             # the helper's own system prompt
        You are the Painter's brush in a*life, a little life sim. ...
```

| Field | | What it is |
|---|---|---|
| `id` | required | The session's id, which its URLs use, such as `/v1/sessions/painter`: lowercase letters, digits and hyphens, but not `events`. No two agents can share one, whether built in, in the agents file or added. |
| `name` | required | What the front ends call the character. No two agents can share one, whatever their capitals, whether built in, in the agents file or added. |
| `color` | optional | Its shirt on the lot, which its helper's sheep wear too, as `"#RRGGBB"`. Quote it: in YAML, `#` starts a comment. Without one, the front ends choose. |
| `avatar` | optional | The avatar the front ends show the character by, by its id, such as `bolt` or `fang`: one of the sixteen in [Avatars](#avatars). One the server doesn't have is ignored, with a warning in its log. The apps' avatar picker can change it. None unless set, and the front ends show its colour and name. |
| `permission_mode` | optional | [Claude Code's permission mode](https://code.claude.com/docs/en/permission-modes) for the session, which decides what it asks you before doing: `default` (or `manual`) asks before every change, `acceptEdits` lets changes to files go ahead, and `plan`, `auto`, `dontAsk` and `bypassPermissions` are also taken. `default` unless set. |
| `model` | optional | The model the character's session runs on, by Claude Code's simple name for the latest of each family: `fable` (the strongest, and costliest), `opus`, `sonnet` or `haiku` (the quickest). Nothing else is taken, full ids such as `claude-opus-5-5` included. Claude Code's own default unless set. The app's model picker can change it; see [The model](#the-model). |
| `works_in` | optional | Where the character's session works: `lot`, the directory the characters share, or `a-life`, your a\*life checkout, as the [Engineer](#the-alife-engineer-and-the-alife-checkout) does. `lot` unless set, or unless it has a `project`. |
| `project` | optional | Instead of `works_in`: a project of your own for the character to work on. See [A character for another project](#a-character-for-another-project). |
| `project.path` | | A directory on your Mac, as a full path or from `~`. It has to be there. |
| `project.repo` | | Instead of `path`: a git repository's ssh address, such as `git@github.com:you/app.git` (`ssh://`, `git://` and `file://` addresses do too, but not `https://` or `http://`, which can't be cloned without a password), which the server clones into `ALIFE_PROJECTS_DIR`. |
| `project.branch` | optional | Only with `repo`: the branch to clone. The repository's default unless set. |
| `project.repos` | | Instead of `path` or `repo`: a list of git repositories, each a `repo` at its ssh address with a `branch` if need be, which the server clones side by side into `ALIFE_PROJECTS_DIR/<id>`, for the character to work on them all. At least one, and no two with the same name. |
| `changes_things` | optional | Only for the [dummy characters](#the-dummy-characters): `true` plays the script that asks for approval, like the Builder's. `false` unless set. |
| `about` | optional | What the character is for, in a line, such as `Builds, changes and pulls down buildings on the lot`. Siri and the apps say it to help pick who to hand a task to; the front ends get it as `about` on the session and in `GET /v1/agents`. Left out, there is none. A line with a colon followed by a space in it needs quotes. |
| `role` | required | Who the character is, added to Claude Code's own system prompt (`--append-system-prompt`). |
| `helper.name` | required | The subagent's name, which the character uses to send it off: lowercase letters, digits and hyphens. |
| `helper.tools` | required | The Claude Code tools the helper may use, such as `[Read, Write]`. At least one. |
| `helper.model` | optional | The helper's own model, one of the same four. Its character's unless set, whatever that is at the time. |
| `helper.description` | required | When to send the helper. Claude Code reads it to decide. |
| `helper.prompt` | required | The helper's own system prompt. |

Text is passed on as written, without the line break a `|` block ends with. Write each paragraph on one line, as the built-in agents do: a line break inside a `|` block reaches Claude Code as a line break. The lot and the a\*life checkout are the same for every character; set them with `ALIFE_LOT_DIR` and `ALIFE_REPO_DIR`.

The built-in characters' models: `haiku` for the Builder and the Conservationist, whose helpers write a few lines into the lot; `sonnet` for the Team Lead, who mostly talks and writes one entry `add-agent` checks; and `opus` for the a\*life Engineer, who changes a\*life's own code. A built-in agent's model is the server's, unless the Team Lead changes it for you; the app's model picker can still change which model a session runs on, as it can for any character.

The server checks the whole file, and the added agents file, when it starts and won't start if anything is wrong, saying what and where (the file named is the one with the mistake). The same id or name in the agents file and the added file is a mistake too, and the message names both files:

```
agents.yaml: agents[2].color should be a colour like "#8050C8", not "purple".
agents.yaml: agents[0].permision_mode isn't a field of an agent. The fields are id, name, color, avatar, permission_mode, model, works_in, project, changes_things, about, role and helper.
agents.yaml: agents[1].model "opus-5" isn't one of the models a character can run on: fable, opus, sonnet or haiku. Leave it out for Claude Code's own default.
agents.yaml: agents[3].project.path /Users/you/Development/my-app isn't a directory on this machine. A project's path has to be there already; for one that isn't, give its repo instead.
agents.yaml: agents[3].project.repos[0].repo "https://github.com/you/my-app.git" is an https address, which the server can't clone: it clones without asking for a password. Use the repository's ssh address instead, such as git@github.com:you/my-app.git.
agents.yaml: agents[1].id "builder" is agents[0]'s id too. Each agent needs an id of its own.
agents.yaml: agents[5].name "Painter" is agents[4]'s name too. Each agent needs a name of its own.
/home/you/.config/a-life/agents.yaml and /home/you/a-life-state/added-agents.yaml both have the id "painter", the Painter (painter) in the first and the Decorator (painter) in the second. Each agent needs an id and a name of its own: take one of them out.
```

A field it doesn't know is refused rather than ignored, so a typo doesn't quietly leave a character with a default.

## The lot

The lot is 64 by 64 tiles. `x` is the column, from 0 on the left to 63 on the right, and `y` the row, from 0 at the top to 63 at the bottom; in the app, the bottom is the side the office's door faces. The office the characters work in stands in the middle, on x 29 to 34, y 26 to 31, with the lawn they wait on in front of it, on x 29 to 34, y 33 to 35, and nothing can be built or planted on them or the path round them: x 28 to 35, y 25 to 36. The office and the lawn are part of the lot from the start, its landmarks, so the characters can find them and put things next to them. The front ends and the server share this layout, as `LotPlan` in `ALifeAPI`, with the office and the lawn as `LotPlan.landmarks`; they aren't among the lot's `items`, since the front ends draw them from the plan.

A building is a Markdown file in the lot's `buildings/`, and a bed of plants one in `garden/`. It stands on the lot once it starts with a few lines of YAML that say what it is and where:

```markdown
---
kind: restaurant
x: 38
y: 22
width: 5
depth: 4
---
# Luigi's

A little trattoria by the house. …
```

| Field | | What it is |
|---|---|---|
| `kind` | required | What it is, such as `restaurant`, `house`, `rose` or `oak`. The front ends draw the kinds they know, and anything else as a plain building or plant, so any kind will do. |
| `x`, `y` | required | Its top left tile. |
| `width`, `depth` | optional | How many tiles it covers along `x` and along `y`, each 1 to 16. A building is 3 by 3 and a plant one tile unless set. A bed has one plant on each tile. |
| `color` | optional | For plants: a colour by name (`red`, `pink`, `white`, `yellow`, `orange`, `purple`, `blue` and a few more, and coats such as `chestnut`, `bay`, `grey` and `palomino` for foals, `cinnamon` for bears, `silver` for unicorns, and hides such as `olive`, `sand`, `rust` and `slate` for dinosaurs) or as `"#RRGGBB"`. A colour it doesn't know is left to the front end. |
| `name` | optional | What the front ends call it. The file's first `# ` heading unless set, or else its file name. |

The kinds the app draws:

| | Kinds |
|---|---|
| Buildings | house, restaurant, cafe, shop, office, tower, school, library, barn, shed, church, hospital, and words like them (a bistro is a restaurant, a bookshop a shop). A shop sells barista coffee machines, which shine behind its big windows. A barn (or a stable or a farm) comes with a pen of chickens and goats, a lunging ring and horses that gallop round the lot, so it wants room: about 13 by 5, with the row in front of it free. |
| Plants | flowers (rose, tulip, daisy, sunflower, lavender, poppy, or any other flower), trees (oak, maple, birch, apple, cherry, palm, pine), bush, hedge, grass, and vegetables (carrot, lettuce, cabbage, tomato, pumpkin, potato, or any other vegetable) |
| Animals | foal (and pony, colt, filly or baby horse), bear, polar-bear, bird, unicorn, pegasus, and the dinosaurs stegosaurus, diplodocus, pterosaur (and pterosaurus or pterodactyl), triceratops and tyrannosaurus (and T. rex) (`LotItem.Animal`): one on each tile of the bed, at most 6 to a bed (`LotPlan.mostAnimals`), in its colour or a coat of its own. They graze, trot, frisk and lie down all over the lot; birds, pegasuses and pterosaurs fly up and across it too, hover and land, and a tyrannosaurus roars. Anyone can walk across their patch, but it still takes up its tiles. Only in `garden/`. |

The server looks at `buildings/` and `garden/` every second. A file that runs off the lot, is on the office, the lawn or the path round them, is bigger than 16 tiles a side, is a bed of more than 6 animals, or is missing its kind, `x` or `y`, stays off the lot. If two things would share a tile, the one that was there first (whose file changed longest ago) stays, and the other stays off. An empty file stands for nothing, as if it weren't there, so one left behind does no harm; the construction worker and the keeper take things away by deleting their files with `remove-from-lot` (see [The characters](#the-characters)), and tidy away an empty one the same way. Files without the lines at the top, such as ones written before the lot could be built on, stay off it too, until a character adds them.

After each look, the server writes `lot.md` in the lot: the office and the lawn, under Part of the lot, with the free tiles next to them; what stands where, what couldn't be put on the lot and why, which animals the app draws and what colours they come in, and a map of every tile, with `.` for free ones, `@` for the office, `~` for the lawn and `#` for the path round them. The construction worker and the keeper read it to find room before they build or plant, and again afterwards to check that what they made is on the lot. Don't edit it: the server writes it again.

### Blueprints

You can choose exactly where the Builder builds. In the app, **Choose where to build** in the Builder's conversation shows a hologram of the building over an outline of its tiles; as you drag it, whatever is in its way slides aside to the nearest free spot (`MakeRoom` in `ALifeAPI`, which the app and the server share): only the things under it move, the biggest first, each to the free spot of its size nearest to where it was, pushed away from the hologram's middle, never onto the office, the path round it, another blueprint or off the lot. Other blueprints aren't pushed; they are in the way. **Build here** sends `POST /v1/lot/blueprints`, and the server, in one go: works out the arrangement again on the lot as it is, and answers `409` if it can't go there or the moves differ; moves each thing in the way by rewriting only the `x:` and `y:` lines at the top of its file, keeping the file's modification date, so it is still "there first"; names the file the Builder is to write after the building's name or kind (`buildings/luigis.md`, or `buildings/restaurant-2.md` if that is taken); keeps the blueprint in `blueprints.json` in `ALIFE_STATE_DIR`, so it outlasts a restart; and tells the Builder, as if you had said it: "Build a restaurant called Luigi's on its blueprint: buildings/luigis.md, at x 38 to 42, y 22 to 25 (5 by 4). Build it exactly there." If the Builder can't be told just then, such as while it waits for your answer, the server logs it, and the blueprint is still in `lot.md` for it.

A blueprint's tiles are kept for its file: any other file on them stays off the lot ("it is on the blueprint for Luigi's at …, which is kept for buildings/luigis.md."), and so does its own file anywhere else or at another size ("it should stand on its blueprint at …"). Once its file stands on exactly its tiles, the blueprint is done and goes, in the same look, so the apps see the building pop up as its hologram fades. `lot.md` lists the blueprints under Blueprints, with `+` on the map for their tiles. A blueprint doesn't go by itself: it waits until it is built, or torn up with `DELETE /v1/lot/blueprints/{id}` (tap it in the app), which tells the Builder "The blueprint for Luigi's was torn up: don't build it." and leaves what was pushed aside where it went. Characters can walk through a blueprint; it is only light. The Builder can't put down blueprints itself.

## The dummy characters

With `ALIFE_BACKEND=dummy`, each character is a `DummyCharacter` instead, which plays a short script for whatever it is told. No model is called and nothing real happens, so the front ends can be worked on without spending tokens.

- A character that doesn't change things (`changes_things: false`) only looks. It reads, then sends two helpers off at once, one to search the flower beds and one to check the hedges, and reports back once both have reported back to it. It never asks for permission.
- The **Builder** changes things. It reads, sends a helper off to measure the north corner and waits for it, then asks for approval of a shell command. The session goes idle with `requires_action` and waits for as long as it takes. Once answered, it runs the command (or doesn't) and reports back. Told to build on a blueprint, it sends a helper off to build instead, and asks nothing. Every character that changes things, such as the **Engineer**, the **Team Lead** and the **Conservationist**, plays the same script.

Each helper is out for a few steps (the looker's for four and six, the Builder's for four); while they are out, the character's activity is `agent`.

Each takes a model from the app's model picker, so it can be tried, but runs on none, and its choice isn't kept across a restart.

Each also fills a made-up context, so the app's context ring can be tried: model `dummy`, a window of 200,000 tokens that compacts at 167,000, starting at 15,000 with the first message and growing with each step and reply, then dropping back to 20,000 once it would pass the compaction point, as Claude Code's would. Starting over empties it.

Both can be talked to while they work: something said mid-task is answered at the next step ("Still on … Right now I'm …") and the work carries on. Something said after the last step becomes the next instruction. While the Builder waits for an approval, messages to it are refused with `409` until the approval is answered.

Each step takes 1.5 seconds.

```sh
ALIFE_BACKEND=dummy swift run ALifeServer
```

An interrupt stops one character and leaves the others be, and calls back any helpers it has out.

## How it fits together

[Architecture](#architecture) has diagrams of all this. The routes know nothing about what plays a character. For each session they talk to two things:

- `SessionHub` keeps the session's event log and its open streams. Whatever drives the session calls `hub.emit(_:)` for each thing that happens.
- `SessionBackend` is the protocol the routes call: `handleMessage`, `interrupt`, `decide`, `setAutoApprove`, `setModel`, `reset`, and `shutdown` when the server stops.

The lot has a hub of its own, `LotHub`, which keeps what stands on the lot, looks at the lot's directory every second, and sends the lot to its open streams when it changes.

`ClaudeCharacter` and `DummyCharacter` both conform to `SessionBackend` and emit the same events. `configure.swift` is the one place that chooses which plays the characters.

## Layout

| File | What it does |
|---|---|
| `entrypoint.swift` | Starts Vapor, or runs `add-agent`, `show-agent`, `edit-agent`, `reset-agent`, `remove-agent`, `remove-from-lot`, `add-device`, `list-devices`, `remove-device` or `import-memories` without it. |
| `DeviceTokens.swift` | The device tokens: `device-tokens.json` and when each was last used, making a token and hashing it, comparing hashes in constant time, refusing to start while `ALIFE_TOKEN` is set, `DeviceTokenGate`, which lets the devices in, reads the file again as it changes and ends a device's event streams once it is taken away, and `DeviceTokenMiddleware`, which answers `401` to a request without a token it knows. See [Device tokens](#device-tokens). |
| `DeviceCommands.swift` | The `add-device`, `list-devices` and `remove-device` commands. See [Device tokens](#device-tokens). |
| `configure.swift` | Reads the settings, refuses to start while `ALIFE_TOKEN` is set, sets up the device tokens, sets up a hub and a backend per character (and makes them for the agents that join later), with the model and avatar each starts with, the `Team`, the lot's hub, the usage's hub, the devices and push notifications (`PushSetup`), the `UploadStore` and its sweep at start, each character's home, made with its session, with the memories Claude Code kept for it brought over, and moved to `.departed` when the Team Lead takes it away, and the homes and the memories nobody on the lot has, in the log, and the routes. |
| `builtin-agents.yaml` | The agents that are built into the server: the Builder, the a\*life Engineer, the Team Lead and the Conservationist, each with its colour, its permission mode, its model, its role and its helper. See [The Team Lead and the added agents](#the-team-lead-and-the-added-agents). |
| `agents.yaml` | The agents file the server ships with: a template for your own agents, with no agents in it, a comment that describes every field, and an example. See [The agents file](#the-agents-file). |
| `Cast.swift` | Reads and checks the built-in agents, the agents file and the added agents file into `Character`s, each with its `Helper` and where it works, its `Workspace`, puts them in layers (`Cast.Layers`), leaving out an entry that is a built-in agent, and adds a new agent to the added agents file after the last one, takes one away from it, or writes one afresh where it is, without changing the others. |
| `AgentOverrides.swift` | `AgentFields`, an agent's fields any of which may be left out, written as the agents file writes them; `AgentOverrides`, the Team Lead's changes to the built-in agents and the agents file's, laid over them as the cast is loaded and checked as a whole entry is; and what `show-agent`, `edit-agent` and `reset-agent` do: every field of an agent, a change worked out without writing anything and written once confirmed, and changes taken out again. |
| `AgentConfigurationReading.swift` | Reads an `AgentConfiguration`, what `GET /v1/agents/{id}/configuration` answers, from a character and the CLI arguments it is started with. |
| `Team.swift` | `Team`: who is on the lot while the server runs. Watches the added agents file and the overrides file, makes a session for each agent that joins, ends the session of each that leaves, makes that of each that changes again, saying which of those were added agents taken away for good, and sends the roster to the clients following `/v1/sessions/events`. |
| `AddAgent.swift` | The `add-agent` command, which the Team Lead's recruiter runs to add an agent to the added agents file. See [The Team Lead and the added agents](#the-team-lead-and-the-added-agents). |
| `ShowAgent.swift` | The `show-agent` command, which says every field of an agent, or of every agent, with where it comes from and what of it is changed, so the Team Lead's recruiter can read the built-in agents too. See [The Team Lead and the added agents](#the-team-lead-and-the-added-agents). |
| `EditAgent.swift` | The `edit-agent` command, which the Team Lead's recruiter runs, once you've said yes, to change any agent: a built-in one or one of yours by its overrides, an added one in the added agents file. Without `--confirmed` it only shows the change. See [The Team Lead and the added agents](#the-team-lead-and-the-added-agents). |
| `ResetAgent.swift` | The `reset-agent` command, which takes the Team Lead's changes to a built-in agent or one of yours out of the overrides file again, some fields or all of them. See [The Team Lead and the added agents](#the-team-lead-and-the-added-agents). |
| `RemoveAgent.swift` | The `remove-agent` command, which the Team Lead's recruiter runs, once you've said yes, to take an agent away from the added agents file, which never takes away a built-in agent or one in the agents file, and which says where the agent's home goes. See [The Team Lead and the added agents](#the-team-lead-and-the-added-agents). |
| `RemoveFromLot.swift` | The `remove-from-lot` command, which the construction worker and the keeper run to take a building or a bed off the lot by deleting its file, only a Markdown file directly in their own character's folder, `buildings/` or `garden/`. See [The characters](#the-characters). |
| `Deploys.swift` | `Deploys`: deploying the server from the app through the folder it shares with its machine (`ALIFE_DEPLOY_DIR`). Leaves the request there, refusing while one is waiting or running, and reads back the `status` file and the end of `deploy.log` that `pull-and-build.sh` writes, with the commit the server was built from (`ALIFE_COMMIT`). See [Deploying from the app](#deploying-from-the-app). |
| `routes.swift` | The HTTP API, with every route but `/health` behind the device tokens, including the init call a front end takes everything on from, the event streams, the roster's, the lot's and the usage's, the models, the avatars and choosing one, the voice model's files, registering devices for notifications, and the files handed over: an upload streamed to disk and refused over 15 MB, and fetching one. |
| `SessionHub.swift` | One session's event log, snapshot, and fan-out to its open streams, and `follow()`, its live events only, for the push notifier. |
| `DeviceRegistry.swift` | The devices registered for push notifications, and the server's own id, kept in `devices.json`; devices not seen for 90 days are forgotten. See [Push notifications](#push-notifications). |
| `PushNotifier.swift` | `PushNotifier`, which follows every session and sends each registered device a notification when a character finishes a job, forgetting the devices Apple says are gone, and `JobWatch`, which decides from a session's events when a job has ended and keeps its `JobRecord`: the task, the files changed, the commands, the helpers and when it started. |
| `JobSummary.swift` | The line a notification says, made from a job's record: what you asked, the files changed, the commands and helpers counted, how long it took, at most 178 characters, never the reply. |
| `PushSender.swift` | `PushSender`, which the tests fake, `APNSPushSender`, which sends through Apple with APNSwift and your `.p8` key, `PushNotice`, the payload, and `PushSettings`, the four `ALIFE_APNS_*` settings. |
| `LotSurvey.swift` | Reads the buildings and beds in the lot's `buildings/` and `garden/`, checks them against the lot's edges, the office, each other, the blueprints and how many animals fit in a bed, says which blueprints have been built, and writes `lot.md`, with the office and the lawn, the animals the app draws, and the blueprints. |
| `LotHub.swift` | What stands on the lot: looks at it every second and sends it to the clients following it when it changes. Keeps the blueprints, in `blueprints.json`: puts one down, moving what is in its way, drops it once it is built, and tears it up. See [Blueprints](#blueprints). |
| `LotFiles.swift` | What the server changes in the lot itself: moving a building or a bed pushed aside for a blueprint (only its `x:` and `y:` lines, keeping its date), choosing a blueprint's file name, and what the Builder is told when a blueprint is put down or torn up. |
| `SessionBackend.swift` | The protocol a session's backend implements, and `HostedSession`, which pairs it with its hub. |
| `ClaudeCharacter.swift` | A character played by a Claude Code session: turns its stream-json into the session's events, gives it its home (`--add-dir`, the `--settings` that let it read and write there and turn Claude Code's own memory off, and what it and its helper are told about it) and lets what it reads and writes there through without asking, hands it the files you send (picture blocks and a line for each) and you the files it saves in `for-you`, and approvals, interrupts and starting over into what the CLI expects, waits out the 5-hour usage limit before it carries on, switches its model (`set_model`), and follows how full the session is, asking Claude Code where it compacts (`get_context_usage`). |
| `UsageLimit.swift` | Reads what Claude Code says about its usage limits, and the 5-hour window from its `unifiedWindows`, tells the 5-hour limit from the weekly ones and when it resets, and `WakeClock`, the clock a character waits on. |
| `Usage.swift` | `UsageHub`: the last reading of the 5-hour usage window, from the characters' runs (or made up by the dummies), kept in `usage.json` and sent to the clients following it when it changes. |
| `ModelChoices.swift` | `ModelChoices`, the models chosen in the app, kept in `models.json` until the agents file changes, and `ModelCatalog`, the versions the models' simple names stand for, from Claude Code's answer to `initialize`. See [The model](#the-model). |
| `AvatarCatalogue.swift` | The sixteen avatars, eight robots and eight monsters, each a 12 by 12 grid, which `GET /v1/avatars` hands the front ends, and the check that they are right. See [Avatars](#avatars). |
| `AvatarChoices.swift` | `AvatarChoices`, the avatars chosen in the app, kept in `avatars.json` until the agents file changes. See [Avatars](#avatars). |
| `PendingContinues.swift` | The characters waiting for the usage limit to reset, kept in `continues.json` so they outlast a restart, with the conversation whose files each carries on with. |
| `AgentHomes.swift` | `AgentHomes`, the folder of the characters' homes (`ALIFE_HOMES_DIR`), which makes a character's home with its `HOME.md`, an empty `memory/MEMORY.md` and `notes/`, brings the name in `HOME.md` up to date, finds the homes nobody on the lot has, and moves the home of an agent the Team Lead takes away to `.departed` (`depart(_:)`), and `AgentHome`, one character's home, which says what the character and its helper are told about it (`instructions(includingIndex:canWrite:)`, with its index cut off after 200 lines, and `helperInstructions(canWrite:)`), whether a path is in it, with `..` and links followed, whether it has any memories yet, and what was brought over into it (`brought_over`). Plain Foundation, with nothing in it about Claude Code. |
| `UploadStore.swift` | The files handed over in the conversations, both ways, kept for as long as each conversation lasts: a folder per character and conversation, each upload's name made safe, the files a character saved in `for-you` handed over (and those over 15 MB refused, once), a conversation's files thrown away when it is started over and a character's when it leaves, and the sweep when the server starts, which keeps those of the characters waiting for the usage limit. |
| `ClaudeCode.swift` | Finds the `claude` CLI and the a\*life checkout, clones the projects that are git repositories (one, or several side by side), starts the CLI where its character works, with the agents file, the added agents file, the server's command and its character's home (`ALIFE_HOME`) in its environment, and Claude Code's own memory off, and reads and writes its stream-json, one message per line. Also says where a character works and the name Claude Code gives that directory's folder, its slug, for bringing the old memories over. |
| `ClaudeMemoryImport.swift` | Brings the memories Claude Code kept for each character in `CLAUDE_CONFIG_DIR` into its home, once, when the home is made, with their front matter made plain and a shared folder brought into the home of each character that shared it, and the `import-memories` command, which says what it would bring over, or brings it over with `--confirmed`. The one part of the server that reads `CLAUDE_CONFIG_DIR`, and it changes nothing there. See [Updating](#updating). |
| `JSONValue.swift` | Plain JSON, for reading Claude Code's messages. |
| `DummyCharacter.swift` | The scripted stand-in, with a made-up context that fills and compacts, a model it takes from the picker but doesn't run on, and a home its configuration shows but its script doesn't use. |
| `fetch-voice.sh` | Not in `Sources`: fetches the voice model into `ALIFE_VOICE_DIR`, on a Mac or on Linux. See [Voices](#voices). |
| `Dockerfile` | Not in `Sources`: the server's image, built from the root of the checkout, with Swift, Node, Claude Code and git to run in. See [Run it on a server](#run-it-on-a-server). |
| `docker-compose.yml` | Not in `Sources`: runs the image with its volumes, on `127.0.0.1:8080` only, with the settings in `.env`, and the `deploy-shared` folder shared with the machine for deploying from the app. |
| `.env.example` | Not in `Sources`: the settings `.env` has for `docker-compose.yml`, above all your Claude token. |
| `deploy/docker-entrypoint.sh` | Not in `Sources`: starts the server in its container, or runs a command such as `add-device`, after setting git up with your GitHub token, cloning the a\*life Engineer's checkout and copying the agents file, the first time. |
| `deploy/a-life-server.service` | Not in `Sources`: a systemd unit that runs the server as a user of its own, without Docker. See [Without Docker](#without-docker). |
| `deploy/a-life-deploy.path` | Not in `Sources`: a systemd path unit for the machine the server runs on in Docker, which watches the shared `deploy-shared` folder for a deploy asked for in the app and starts `a-life-deploy.service`. See [Deploying from the app](#deploying-from-the-app). |
| `deploy/a-life-deploy.service` | Not in `Sources`: the systemd unit that runs `../pull-and-build.sh --deploy-dir` as the user that owns the checkout, when `a-life-deploy.path` starts it. |

## Tests

```sh
swift test
```

They run on macOS and on Linux; the pull request checks run them on both, and build the server's Docker image.

The tests start the server on a free local port with the dummy characters and drive it with the real client package: each character in a session of its own, the Builder's approval, the helpers each character sends off, a second front end joining late, and taking on everything at once from `GET /v1/init`, with what it missed only in its log, auto approve in one session and not the others, starting one session over, interrupting one character while the other carries on (and calling its helpers back), a question answered mid-task, reconnecting mid-session, following the events on from where `GET /v1/init` left off, and bad requests.

`ClaudeCharacterTests` play Claude Code's side of the stream-json with lines like the ones it really writes: "build me an office" sending the Builder's construction worker off and its approval going back to Claude Code, the Conservationist's keeper, the a\*life Engineer sending its a\*life expert off in the a\*life checkout, the Team Lead sending its recruiter off to add an agent, denying, auto approve, interrupting with a helper out, Claude Code stopping and being resumed, starting over, helpers in the background, and errors; and a character's home: `--add-dir`, the two rules in `--settings` for its home and no other, Claude Code's own memory off (with or without a home), its role and its helper's prompt each followed by what they are told about it, the index read when the CLI starts, a helper that can't write told to pass memories on, reading and writing in the home let through without an approval, by the character and its helper, and the lot, a way out through `..` or a link and another character's home still asked about, `plan` mode only reading, and `ALIFE_HOME` and `CLAUDE_CODE_DISABLE_AUTO_MEMORY` in the CLI's environment. `UsageTests` read the windows from what Claude Code 2.1.323 wrote on an ordinary turn, and from less, check that the latest reading wins, that it outlasts a restart in `usage.json`, that every turn of a character's run and a turn that ends on the limit reach the hub, and that a front end follows the usage the dummies make up. `ContextTests` follow how full a session is: Claude Code asked where it compacts when it starts, after each turn and after compacting, one question at a time, answers to other requests ignored, auto-compact off, the whole window from the turn's `modelUsage` when Claude Code won't say, the tokens on the character's own replies and not its helpers', the same reading not said twice, starting over and resuming, the dummies' made-up context filling and compacting, and a front end following it. `UsageLimitTests` run into the usage limit with a clock that only moves when the test moves it: the 5-hour limit waited out and "please continue" said once, a minute after it resets, in the same session or a resumed one, waiting again on the next limit, the wait called off by a message, an interrupt or starting over, the weekly limit only reported, the reset read from the text, and `continues.json` carrying the wait across a restart. `ModelTests` follow each character's model: the agents file's with `--model`, kept when resumed, Claude Code's default for one without, switching while it runs (`set_model`, and the full id in its answer going to the ring), a switch Claude Code refuses going back, switching while it isn't running and while it waits for you, starting over keeping it, `models.json` keeping it until the agents file changes, the versions asked of a Claude Code with nothing to do, plain names without an answer, and a front end switching a dummy's model and refused a name it doesn't know. `ClaudeCodeProcessTests` check the pipes to a real child process, that the launcher adds no arguments of its own, which directory each character works in, the agents file and the server's command each session is given, finding the a\*life checkout, and a project's repository being cloned once from a bare repository on disk and then reused as it is, at a branch, and when it can't be cloned, and a project's several repositories cloned side by side the same way.

`ViaTests` check where a message came from and the id its sender gave it: `via` kept on the message in the conversation and the snapshot, a message through Siri handing the character the "may be misheard" note once and one without `via` or through the share sheet not, the speaker still `You`, a message with an id getting it, the same id again saying nothing more and answering the same, files with no text making no message to carry an id, the `202` answer's `message_id` and `conversation_id`, and an origin the server doesn't know kept as `unknown`.

`AgentsTests` check `GET /v1/agents`: every character in the sessions' order without its conversation, what each is for from the agents file (also on the session and in `GET /v1/init`), and a request waiting for you showing up. `PushCategoryTests` check the category of a notification: `alife.finished`, `alife.error`, and none for a kind the server doesn't know or the test notification.

`DeviceTokenTests` start the server with the device tokens in a temporary state directory: with no devices every route (the event streams, the writes, the blueprints and the voice model's files included) answers `401` with `WWW-Authenticate: Bearer`, as it does to a request without a token or with a wrong one, its hash included, and as ever with one; `/health` stays open and says a token is needed; a device added while the server runs is let in at once, and one taken away is refused at once and its four kinds of event stream end, while another device's carries on. They check the file: only the token's hash kept, mode 600 even for a file that was readable by others, names that won't do and names that are taken, taking a device away, and a file that can't be read letting nobody in and keeping the server from starting; last use noted at most once a minute; SHA-256 and the constant-time comparison; what `add-device`, `list-devices` and `remove-device` say; and the server refusing to start while `ALIFE_TOKEN` is set.

`LotTests` put buildings and beds on a temporary lot: what a file says and what it can leave out, kinds nobody knows, the Conservationist's foals, bears, polar bears, birds, unicorns, pegasuses and dinosaurs and how many fit in a bed, what keeps a file off the lot and what the server says about it, the older of two overlapping things staying, emptied files, the list and map in `lot.md`, the hub sending each change, the office and the lawn in the list and on the map, with the free tiles next to them, the construction worker and the keeper being told where the office is, the keeper being told about every animal the app draws, and a front end seeing a restaurant and an oak appear. `RemoveFromLotTests` take buildings and beds off a temporary lot with `remove-from-lot`, an emptied file too, only from the Builder's or the Conservationist's own folder and for no other character, refuse other folders, paths that climb out or into a folder below, links, a folder that is a link, files that aren't Markdown and files that aren't there, leaving everything as it was, and check that the construction worker and the keeper are told to use Bash for it and nothing else. `UploadTests` hand files both ways: a picture as a picture block and a path line, a PDF and a file alone as a path line only, plain text as ever without files, the folder given with `--add-dir` and the hand-back folder in the system prompt, what the character saves in `for-you` handed over as its own and moved, folders and files over 15 MB left where they are and the character told once, starting over and an agent leaving throwing the files away, names made safe, the sweep keeping only the conversations that carry on, and a character waiting for the usage limit carrying on with its files across a restart, through `continues.json` and through `configure`. `UploadRouteTests` run the routes with the dummies: an upload in the conversation only once it is sent, straight before the message, fetched as it was and not from another character, files sent alone, `413` over 15 MB with nothing kept and exactly 15 MB taken, `400` for an upload the conversation doesn't have, and starting over making the file `404`.

`AgentHomesTests` make the characters' homes in a temporary folder: a home with `HOME.md` (its id, its name, in quotes if YAML needs them, and its format), an empty `memory/MEMORY.md` and `notes/`, nothing in it changed when it is made again but a new name, what is missing made again, a `HOME.md` without front matter left alone, ids that aren't a folder of their own refused, the homes nobody in the cast has, which paths are in a home (and not the folder of homes, another character's, a way out through `..` or a link, or `builder-2`), relative paths, links that go round in circles, what the character and its helper are told (the home's paths, the index, which says so when it is empty and is cut off after 200 lines, saying so, and only reading for one that can't write), `ALIFE_HOMES_DIR`, `configure` making a home for each character and leaving the others alone, and a departed home moved to `.departed/<id>-<date>` with all that was in it, a second departure on the same day not going over the first, and nothing moved without a home. `ClaudeMemoryImportTests` bring memories over from a made-up `CLAUDE_CONFIG_DIR`: the slug of a working directory, where each character works, a memory's front matter made plain, a character's own folder copied into its home, a shared folder into the home of each character sharing it, under a heading naming the others, `brought_over` in `HOME.md`, a home with memories, or that had them brought over before, getting nothing, and an empty one getting them, folders nobody works in left and reported, nothing in `CLAUDE_CONFIG_DIR` changed or deleted, the `import-memories` command changing nothing without `--confirmed` and bringing over into the homes with none yet with it, and `configure` bringing over into the homes it makes, and only those.

`PushTests` follow jobs to their notifications, without the network: `JobWatch` sending one for a finished job and one for an error, none for an interrupt, the usage limit, a question, a status said again, one with no run before it or starting over, one for each of two jobs, one for carrying on after the usage limit with the task from before it, and the job's record and its seeding from the session; `JobSummary`'s line, the task cut at a word and its Markdown taken out, "and 4 more", the durations, a job that stopped, the 178 characters with the files giving way first, and "Engineer finished their work."; the payload, with a reply's text nowhere in it, under Apple's 4 KB, and its keys; `DeviceRegistry` registering, updating and forgetting devices, keeping them and its id across a restart and forgetting old ones; the four settings; and the routes, with a fake sender, registering, refusing what isn't a device of this app, the test notification, no settings, and the dummies finishing a job with a notification to each device, a device Apple says is gone forgotten, and no notification for stopping one.

`AvatarTests` check the avatars: eight robots and eight monsters, each a 12 by 12 grid of `#` and `.` with some ink and not all, ids that are unique and their names in lowercase, no two alike, the check finding what is wrong, the agents file's comment naming every one, `avatar` in the agents file, a choice kept in `avatars.json` until the agents file changes or the avatar is gone, and the front ends fetching them from `GET /v1/avatars`, seeing the agents file's (and none for one the server doesn't have), choosing one for every front end, keeping it across starting over, an unknown id refused with `400`, and going back to the agents file's.

`DeployTests` check deploying from the app with a temporary shared folder: a server without the folder, or with one that isn't there, saying it can't be deployed and why, the settings from the environment, asking leaving a request with nothing in it but the time, a second request refused while the first waits or one runs, and let through once it has waited or run so long it has surely stopped, or the last has finished, the status file read as `pull-and-build.sh` writes it (what it leaves out, and states nobody knows, too), only the last lines of the log, from the end of a long one, with lines written over by carriage returns as they ended, and, over HTTP with the client package, asking, being refused with the reason, and following a deploy to its failure, and a `503` from a server that can't be deployed. `DeviceTokenTests` include both deploy routes.

`VoiceModelTests` fetch a voice model's files from the address the client package gives, names with spaces in them included, and check that nothing outside it, and no hidden file, is served, and that a server without a model has nothing to fetch.

`CastTests` read the built-in agents and the agents file: the built-in agents, and what is in them, each one's model, the a\*life Engineer's new name with its old id, the shipped agents file, which lists none, a stale copy of a built-in agent in an agents file being left out with a warning, an agents file with no agents or none at all, the same id or name in the agents file and the added file, the Team Lead's session getting the files and the command, every session getting the lot and whose session it is, for `remove-from-lot`, the construction worker and the keeper having Bash for it, every field, the four models a character or its helper can have, what an agent can leave out, the mistakes the server refuses and what it says about each, projects on a path, in a repository or in several, and the mistakes in them, such as an https address, the Team Lead and its recruiter, the App Engineer in the shipped file once its comments are taken off, adding an agent (after the last one, leaving the others and the comments as they are, and refusing one whose id or name is taken or whose fields are wrong, without touching the file), the `add-agent` command, which writes only the added agents file and refuses an id or name a built-in agent or one in the agents file has, taking an agent away (with the comments right above it, leaving the others and the rest of the file as they are), the `remove-agent` command, which only names the agent until it is `--confirmed`, and only takes away added agents, saying so for a built-in one and for one in the agents file, `ALIFE_AGENTS_FILE`, `ALIFE_ADDED_AGENTS_FILE` and the checkout's agents file, and a server with a cast of its own. `AgentOverridesTests` change agents: every agent read back just as it was from the fields `show-agent` writes, changes laid over an agent field by field, overrides laid over the built-in agents and the agents file's, and the ones that don't make a good agent refused, saying where, those for an added agent or nobody ignored with a warning, `ALIFE_AGENT_OVERRIDES_FILE`, `edit-agent` only showing the change until it is `--confirmed`, then writing only the overrides file for a built-in agent, the Team Lead included, or one of the person's own, keeping only what differs, and an added agent written afresh where it is with the others and the comments as they were, refusing a new id, a name or a colour another agent has and fields that won't do without touching any file, `reset-agent` putting some fields or all of them back, and refusing an added agent, `show-agent` with every field and where each agent comes from, and the Team Lead's and its recruiter's instructions for it. `TeamTests` run the commands against a running server: an agent joining the lot with no restart, in the roster's stream, in `GET /v1/sessions` and `GET /v1/init`, with a session that takes messages, and leaving it again, a file that is wrong leaving the lot as it was, a front end following the server seeing the new character appear and disappear, an agent taken away having its home moved to `.departed` (and `remove-agent` saying where), a second time not going over the first, an added agent changed by hand keeping its home, a built-in agent changed with `edit-agent` coming back as it is now, with a new conversation and its home as it was, while nobody else's session is made again, and put back with `reset-agent`, and only an added agent, never a built-in one or one in the agents file, being seen leaving for good.

Three tests run on the Claude Code installed on your Mac. One tells the Builder to build an office, allows whatever it asks, and checks that its construction worker was sent off and a building is on a temporary lot. One tells the Builder to remember something, denies whatever it asks, and checks that it wrote a memory in its home, with a line in `MEMORY.md`, without an approval, and that Claude Code kept nothing in `projects/<slug>/memory` for the lot (it prints whether Claude Code itself asked about the home, which the settings should spare it). The last tells a character in `plan` mode to write a note in its home and prints what happened: what Claude Code asked, and whether the note is there, which it shouldn't be. They run on the Builder's model, `haiku`, and cost a little, so they only run when asked:

```sh
ALIFE_LIVE_CLAUDE=1 swift test --filter LiveClaudeCodeTests
```
