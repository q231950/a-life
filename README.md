# a*life

**A tiny life sim where your Claude Code agents live, work and hang out, in a glass office on a lot you can walk around.**

a*life is *agentic life* and the *A\** path-finding algorithm the characters walk with. It is a SwiftUI and RealityKit app for iOS and macOS. Each of your agents is a character, and each character is a Claude Code session of its own. You talk to them, they ask before they do anything risky, and what they build and plant shows up on the lot.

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

- **One character per agent.** The **Team Lead**, the **Builder**, the **Conservationist** and the **a\*life Engineer** are built in; you can add your own.
- **A glass office.** A character walks in while it works, takes the lift, and sits at its desk in a room in its shirt's colour, with a "!" over its head while it waits for you. When it's done it goes to a restaurant or a cafe.
- **Helpers are sheep.** Each helper (subagent) a character sends off is a little sheep in its room, which pops like a balloon when the helper reports back.
- **A lot that grows.** Ask the Builder for a restaurant or a barn, or the Conservationist for roses, bears or dinosaurs, and they appear.
- **A sky that follows your usage.** A day on the lot is Claude's 5-hour usage window, and a ring shows how much of it is used.
- **Voices, calls and notifications.** Characters speak when you're near, call you when you missed something, and can notify your phone.

## How it works

```
 the app (iOS, macOS)  <--- Tailscale --->  a-life-server  --->  one Claude Code session per character
```

The app doesn't run agents itself. A small server, [`a-life-server`](a-life-server), runs on your Mac or a Linux server of your own, keeps one Claude Code session per character and tells the apps what happens. It has no login, so keep it on your tailnet. Tap a tile and your character finds its way there with A\* (8 directions, no corner cutting), around the office and whatever has been built; tap the floor of a room in the office and it walks in and takes the lift up.

## Quick start

1. **Start the server.** You need [Claude Code](https://code.claude.com) installed and logged in; the characters use your login and count towards your usage.

   ```sh
   cd a-life-server && swift run ALifeServer
   ```

   `ALIFE_BACKEND=dummy` runs scripted stand-ins that cost nothing. To keep the characters going while your Mac sleeps, [run it on a server](a-life-server/README.md#run-it-on-a-server).

2. **Run the app.** Open `ALife.xcodeproj` in Xcode 26 or later (iOS 26 / macOS 26), pick the **ALife** scheme and run it on a simulator or **My Mac**.

3. **Connect.** Open the settings (the gear at the top) and press **Use this machine**. From another device, enter the HTTPS address `tailscale serve` gives you ([how](a-life-server/README.md)). If the server has an access token (`ALIFE_TOKEN`), paste it under Access token there too ([more](docs/using-the-app.md#access-token)).

4. **Talk to a character.** Tap one, or its name in the panel at the bottom. Try telling the Builder "build a restaurant".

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

## Learn more

- [Using the app](docs/using-the-app.md): the agents and who does what, the built-in and your own agents, usage limits, the access token, notifications, voices, the log, and Siri, Shortcuts and Spotlight.
- [Siri: how to](docs/siri.md): setting up Siri, sending a character on a task, following it up, and Shortcuts, Spotlight and the Action button, step by step.
- [The world and the characters](docs/the-world.md): the office, the lot, the helpers' sheep, the sky and the box it all sits in.
- [How it's put together](docs/architecture.md): the app's files, the `ALifeKit` and `ALifeAppleKit` packages, the server and the tests.
- [The server's README](a-life-server/README.md): running it, Tailscale, the API, the agents file, the lot, push notifications and voices.

## Tests

```sh
swift test --package-path ALifeKit        # the client against a stubbed server
swift test --package-path a-life-server   # the client against the real server
swift build --package-path ALifeAppleKit --explicit-target-dependency-import-check error
scripts/check-module-boundaries.sh        # what the package graph can't see
```

## Ideas for next steps

- Swap `TileGrid` for RealityKit's navigation mesh (`NavigationMeshResource`) once you can raise the deployment target.
- Replace the box character with a rigged USDZ that has walk and idle animations.
- Build mode: snap furniture to the grid and call `grid.block(_:)` for each piece.
- Keyboard camera controls on macOS with `.onKeyPress`.
