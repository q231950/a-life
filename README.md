# a*life

**A tiny life sim where your Claude Code agents live, work and hang out, in a glass office on a lot you can walk around.**

a*life is *agentic life* and the *A\** path-finding algorithm the characters walk with. It is a SwiftUI and RealityKit app for iOS and macOS. Each of your agents is a character, and each character is a Claude Code session of its own. You talk to them, they ask before they do anything risky, and what they build and plant shows up on the lot. When you'd rather just get on with them, **Minimal** shows the same characters in a plain list, with nothing of the lot, and lets you talk to them out loud.

<table>
  <tr>
    <td align="center"><img src="docs/images/office-at-night.png" width="300" alt="The glass office at night, with an engineer and a sheep at their desks"><br><sub>The office at night: an engineer at its desk, and a sheep for its helper.</sub></td>
    <td align="center"><img src="docs/images/lot-at-night.png" width="300" alt="The lot at night, with the office, a restaurant, shops and horses on the lawn"><br><sub>The lot at night, with horses on the lawn and an agent waiting out the usage limit.</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/images/lot-by-day.png" width="300" alt="The whole lot by day, with a barn, a restaurant, the city across the bay and mountains"><br><sub>The whole lot by day, with a barn, the sea, the city and the mountains.</sub></td>
    <td align="center"><img src="docs/images/restaurant-by-day.png" width="300" alt="A restaurant by day, with characters and a horse"><br><sub>The restaurant, where characters sit once they're done.</sub></td>
  </tr>
</table>

## What it is

- **One character per agent.** The **Team Lead**, the **Builder**, the **Conservationist** and the **a\*life Engineer** are built in; you can add your own, and have the Team Lead add, change or take away agents for you.
- **A glass office.** A character walks in while it works, takes the lift, and sits at its desk in a room in its shirt's colour, with a "!" over its head while it waits for you. When it's done it goes to a restaurant or a cafe.
- **Helpers are sheep.** Each helper (subagent) a character sends off is a little sheep in its room, which pops like a balloon when the helper reports back.
- **A lot that grows.** Ask the Builder for a restaurant or a barn, or the Conservationist for roses, bears or dinosaurs, and they appear.
- **A sky that follows your usage.** A day on the lot is Claude's 5-hour usage window, and a ring shows how much of it is used.
- **Voices, calls and notifications.** Characters speak when you're near, call you when you missed something, and can notify your phone.
- **Minimal, or the lot.** The app opens in Minimal: who is working and who is idle, their conversations, who is waiting for you and their helpers, in plain lists and toolbars. The lot is a switch away, and each device remembers which you chose.
- **Talk out loud.** In Minimal, talk to a character hands-free: what you say is sent once you pause, its replies are said in its voice, and it asks you its requests for a yes or no.

## How it works

```
 the app (iOS, macOS)  <--- Tailscale --->  a-life-server  --->  one Claude Code session per character
```

The app doesn't run agents itself. A small server, [`a-life-server`](a-life-server), runs on your Mac or a Linux server of your own, keeps one Claude Code session per character and tells the apps what happens. It has no login, so keep it on your tailnet. On the lot, tap a tile and your character finds its way there with A\* (8 directions, no corner cutting), around the office and whatever has been built; tap the floor of a room in the office and it walks in and takes the lift up.

## Quick start

1. **Start the server.** You need [Claude Code](https://code.claude.com) installed and logged in; the characters use your login and count towards your usage.

   ```sh
   cd a-life-server && swift run ALifeServer
   ```

   `ALIFE_BACKEND=dummy` runs scripted stand-ins that cost nothing. To keep the characters going while your Mac sleeps, [run it on a server](a-life-server/README.md#run-it-on-a-server).

2. **Run the app.** Open `ALife.xcodeproj` in Xcode 26 or later (iOS 26 / macOS 26), pick the **ALife** scheme and run it on a simulator or **My Mac**.

3. **Connect.** Open Settings (the gear above the list of characters, or on the lot the gear at the top; ⌘, on a Mac) and press **Use this machine**. From another device, enter the HTTPS address `tailscale serve` gives you ([how](a-life-server/README.md)). Then paste this device's token under Device token: run `add-device <name>` on the server for it, such as `swift run ALifeServer add-device iphone` in `a-life-server` ([more](docs/using-the-app.md#device-token)).

4. **Talk to a character.** Pick one in the list (on the lot, tap one, or its name in the panel at the bottom). Try telling the Builder "build a restaurant", or press Talk (⌘T on a Mac) and say it.

On the lot:

| | iOS / iPadOS | macOS |
|---|---|---|
| Walk | Tap a tile, the floor of a room in the office, or the aisle of a cafe | Click a tile, the floor of a room in the office, or the aisle of a cafe |
| Orbit camera | Drag | Drag |
| Zoom | Pinch | Scroll wheel or trackpad pinch |
| Text size | As the system's | ⌘+ (or ⌘=) bigger, ⌘− smaller, ⌘0 back to normal, also in the View menu |

### On your own device

To run it on your iPhone, iPad or Mac, sign it with your own Apple development team. The project takes it from two files of your own in `Config/`, which git ignores, so your team never ends up in the checkout:

```sh
cp Config/iOS.sample.xcconfig Config/iOS.xcconfig
cp Config/macOS.sample.xcconfig Config/macOS.xcconfig
```

Put your team's identifier, the ten characters under *Membership details* at [developer.apple.com/account](https://developer.apple.com/account), in place of `ABCDE12345` in each (you only need the one for your platform), and open the project again if it was open. Without them it still builds for the simulator. The app uses Phonon's `ptts` package for its voices, which is Apple silicon only, so it isn't built for Intel.

## The repository

- `ALife/` is the app, built by `ALife.xcodeproj`: one target, ALife, for iOS 26 and macOS 26. It puts the modules together, chooses Minimal or the lot, and holds the lot itself (RealityKit), the intents and Settings.
- `ALifeKit/` is a Swift package with no dependencies, built and tested on Linux too: `ALifeAPI`, the wire format, which the server and the app share; `ALifeClient`, what a front end uses to talk to a server, and what both of the app's interfaces read; `ALifeVoice`, talking to the characters out loud, as logic only; and `ALifeFakes`, sample characters and stand-ins for tests and previews.
- `ALifeAppleKit/` is a Swift package for what needs Apple's frameworks: `ALifeSharedUI`, the views both interfaces draw (the conversation, the call bars, the log, the usage ring); `ALifeMinimal`, the Minimal interface; and `ALifeAudio`, the voices, the microphone and the audio session.
- `a-life-server/` is the server: a Swift package with Vapor, Yams and `ALifeAPI`.
- `scripts/check-module-boundaries.sh` checks the rules between the modules that the package graph can't see.

[How it's put together](docs/architecture.md) has the modules, the rules between them and what every file does.

## Learn more

- [Using the app](docs/using-the-app.md): Minimal and the lot, Waiting for you, the helpers, talking to a character out loud, the agents and who does what, the built-in and your own agents, usage limits, the device token, notifications, voices, the log, and Siri, Shortcuts and Spotlight.
- [Siri: how to](docs/siri.md): setting up Siri, sending a character on a task, following it up, talking to a character out loud, and Shortcuts, Spotlight and the Action button, step by step.
- [The world and the characters](docs/the-world.md): the office, the lot, the helpers' sheep, the sky and the box it all sits in.
- [How it's put together](docs/architecture.md): the modules and the rules between them, the app's files, the `ALifeKit` and `ALifeAppleKit` packages, the server and the tests.
- [The server's README](a-life-server/README.md): running it, Tailscale, the API, the agents file, the lot, push notifications and voices.

## Deploying the server

To update the server on the machine it runs on, run `./pull-and-build.sh` from the checkout. It pulls the latest code, builds the server again with Docker, starts it, and clears out old images and build cache. It works from any directory, and keeps the server's volumes. See [Updating](a-life-server/README.md#updating) in the server's README for what it does and how to set the server up.

The build takes a long time, so run it in the background and you can disconnect (tmux is an alternative):

```sh
nohup sh -c './pull-and-build.sh; echo "FINISHED exit code $?"' > build.log 2>&1 &
```

Afterwards, to check on it:

- `pgrep -f pull-and-build` shows nothing once it has finished.
- `tail -n 5 build.log` ends with `FINISHED exit code 0` if it worked, and any other number if it failed.
- `less build.log` has the cause if it failed.
- `docker compose ps`, run inside `a-life-server`, shows that the containers are up.
- `tail -f build.log` watches it as it goes.

## Tests

```sh
swift test --package-path ALifeKit        # the client against a stubbed server
swift test --package-path a-life-server   # the client against the real server
swift build --package-path ALifeAppleKit --explicit-target-dependency-import-check error
scripts/check-module-boundaries.sh        # what the package graph can't see
```

The Build workflow builds the app and runs the first two on every pull request; run the last two yourself until it does them too.

## Ideas for next steps

- Swap `TileGrid` for RealityKit's navigation mesh (`NavigationMeshResource`) once you can raise the deployment target.
- Replace the box character with a rigged USDZ that has walk and idle animations.
- Build mode: snap furniture to the grid and call `grid.block(_:)` for each piece.
- Keyboard camera controls on macOS with `.onKeyPress`.
