<p align="center"><img width="128" alt="Codex Buddy icon" src="docs/icon.png" /></p>

# Codex Buddy

[Português (Brasil)](README.md)

Codex Buddy is a small Mac app that shows what Codex is doing. It lives on the Touch Bar or at the top of the screen. Codex's logo, the cloud with the `>_` in it, moves with each state: it floats with its cursor blinking while Codex waits for you, swells one lobe at a time while it works, pops and wobbles when it needs your permission, and swaps the `>_` for a `✓` when it's done. The app also puts Codex's slash commands one tap away and keeps your plan usage in view.

It's free and open source (MIT), and Mac only. It started as a fork of [Claude Buddy](https://github.com/SyedAliAsghar-512/claude-buddy) (see [credits](#credits)) and is a sibling of [Kimi Buddy](https://github.com/diegowcamorim/kimi-buddy).

<img width="600" alt="Codex Buddy's bar in five states: Ready, working, Needs you, Done and Sleeping" src="docs/codex-buddy-bar.png" />

## Where it shows up

- On a MacBook Pro with a Touch Bar (13", 15" and 16", 2016 to 2022, including the 13" M1 and M2), it lives on the Touch Bar, with the logo in the Control Strip. If you'd rather see it on screen, open the menu bar icon and pick *Show at top of screen instead*.
- On a MacBook with a notch, it wraps around the notch.
- On any other Mac, it's a black pill at the top centre of the screen.

Closed, the pill shows the logo and how long Codex has been working (`!` when Codex needs you, `✓` when it's done). Hover over it or click it to open the pages. It opens on its own while Codex asks for permission. It never takes the keyboard, so commands still go to the window running Codex.

<img width="600" alt="The island closed at the top of the screen: Codex's logo, the state and the time at work" src="docs/island-closed.png" />

<img width="600" alt="The island open, with an orange background: Needs you, Codex is asking for permission" src="docs/island-needs-you.png" />

## The pages

There are three, switched with the buttons on the right.

**Status.** What Codex is doing right now and for how long, such as running a command, editing files or searching the code. A git push, a commit or a passing test run is announced when the turn ends. Click it to jump back to the terminal or editor running the session. Hold it (on the Touch Bar) to see the model and reasoning effort, the context, the plan usage and the project and branch.

<img width="600" alt="The status page in the island: Forging..., Running a command" src="docs/island-working.png" />

<img width="600" alt="The status page in the island after a push: Done!, Pushed, with the ✓ in the logo" src="docs/island-done.png" />

**/ (commands).** Codex's slash commands (`/compact`, `/new`, `/status`, `/usage`, `/model`, `/review`, `/diff`, `/resume`...) and your prompts in `~/.codex/prompts`, typed as `/prompts:name`. Tap one and it's typed into the window running Codex. You press Return yourself, unless you turn on *Run slash commands right away*. White is for built-ins and blue for your prompts. Skills aren't listed, because Codex calls them with `$name`.

<img width="600" alt="The commands page in the island: /compact, /new, /status, /usage, /model, /review" src="docs/island-commands.png" />

**Stats.** Your plan, the 5-hour and weekly usage with their reset times, how full the context is, and today's tokens, prompts and sessions across every Codex session.

## Install

You need macOS 12 or later, the Xcode Command Line Tools (`xcode-select --install`) and Codex, installed and run at least once.

```bash
git clone https://github.com/diegowcamorim/codex-buddy.git
cd codex-buddy
./install.sh --login
```

This builds the app on your Mac, copies it to `/Applications`, puts the hook script in `~/.codex-buddy` and adds the hooks to `~/.codex/hooks.json` (or to the `hooks.json` in `CODEX_HOME`, if you set it). A backup is saved next to it as `hooks.json.codex-buddy-backup`. `--login` also starts Codex Buddy when you log in; leave it off to start it yourself.

One step is left, and only you can take it: open Codex, type `/hooks` and approve the new hooks. Codex doesn't run a hook you haven't approved, and until then Codex Buddy stays on *Ready*.

The first time you tap a command, macOS asks you to let Codex Buddy control your computer, because that's how it types the command. Turn it on in System Settings → Privacy & Security → Accessibility, then tap again. If you have an Apple Development certificate, the build is signed with it and macOS remembers the permission across updates. Without one, run `./make-signing-cert.sh` once before `./install.sh`.

## Menu bar

The icon in the menu bar has the settings: show or hide, Touch Bar or top of the screen, *Keep showing*, *Pop up when status changes*, *Run slash commands right away*, *Only while Codex is running*, sounds for when Codex needs you or finishes, a preview of every animation, and updates.

With *Only while Codex is running* on (the default), Codex Buddy appears when you start `codex` and goes away a few seconds after it quits. In the meantime it uses almost no CPU. The `codex app-server` that the ChatGPT app keeps running all the time doesn't count.

## Updating

Codex Buddy checks GitHub once a day. When there's a new version, a dot appears on the menu bar icon and the menu offers *Update Codex Buddy…*. It asks first, then runs `git pull` and `./install.sh`, and restarts. By hand: `cd codex-buddy && git pull && ./install.sh --login`.

## Privacy and network

- The hooks write what each session is doing to `~/.codex-buddy`. Nothing there leaves your Mac.
- The model, the context, the plan usage and today's numbers come from the session files Codex itself writes in `~/.codex/sessions`. The app only reads those files. It doesn't call OpenAI's API and doesn't touch your login.
- Once a day it runs `git fetch` to check for updates. That's the only time it uses the network, and you can switch it off in the menu.

## Uninstall

```bash
./install.sh --uninstall
```

This removes the app, the hooks from `hooks.json` (your other hooks stay), the login item and `~/.codex-buddy`.

## Known limits

- The Touch Bar and the top of the screen hold one app at a time. If you also use Claude Buddy or Kimi Buddy, run only one of them.
- There are no Yes / No buttons for permission prompts, as Claude Buddy has. They would press Return or Esc for you, and that hasn't been tested on Codex's prompts.
- Plan usage shows up after Codex's first reply in a recent session. Codex writes those numbers with each reply and compresses old session files, which the app doesn't read.
- The usage windows are labelled *5 HOURS* and *WEEK*. If your plan has windows of other lengths, the one shorter than a day goes in the first and the other in the second.
- It was built and tested with the Codex CLI in a terminal. Codex sessions inside the ChatGPT app haven't been tested.

## How it works

| Where | What's in it |
|---|---|
| `hooks/codex-buddy-hook.sh` | Run by Codex on each event; writes the session's state to `~/.codex-buddy` |
| `Sources/main.swift` | The Touch Bar, the pages and the menu |
| `Sources/Island.swift` | The top of the screen |
| `Sources/Logo.swift` | Codex's logo and its animations, drawn in code |
| `Sources/Stats.swift`, `Details.swift` | Plan usage, today's numbers and the session's details, read from Codex's files |
| `Sources/Commands.swift`, `Presence.swift`, `Updater.swift` | Slash commands, detecting Codex, updates |
| `install.sh`, `build.sh`, `tests/check.sh` | Install, build, and a check of the hook, the installer and the parsers (`sh tests/check.sh` after building) |

## Credits

Codex Buddy is a fork of [Claude Buddy](https://github.com/SyedAliAsghar-512/claude-buddy) by [@SyedAliAsghar-512](https://github.com/SyedAliAsghar-512), itself built on [Touchbar Claude](https://github.com/nokzon/touchbar-claude) by [Janelle Tan](https://github.com/nokzon). The Touch Bar and island code, the pages and the session tracking come from them. This version keeps only Codex and replaces Claude's mascot with Codex's logo.

Codex Buddy is an independent project. It isn't affiliated with OpenAI or Anthropic. Codex and the Codex logo belong to OpenAI. The logo is redrawn in code only to show what Codex is doing.

## License

[MIT](LICENSE). If you share or build on this, keep the copyright notices and link back to the projects above.
