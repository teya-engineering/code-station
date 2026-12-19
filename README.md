# Teya Code Station

[![Latest release](https://img.shields.io/github/v/release/teya-engineering/code-station?logo=github&label=Download)](https://github.com/teya-engineering/code-station/releases/latest) [![Website](https://img.shields.io/badge/Website-Visit-222222?logo=githubpages)](https://teya-engineering.github.io/code-station/) [![Contributing](https://img.shields.io/badge/Contributing-Guide-F05032?logo=git&logoColor=white)](CONTRIBUTING.md) [![Licence](https://img.shields.io/github/license/teya-engineering/code-station?logo=opensourceinitiative&label=Licence)](LICENSE)

Teya Code Station is a macOS app for running Claude Code, Codex, GitHub Copilot CLI, AWS Kiro CLI (beta) and OpenCode (beta) across local projects. It keeps conversations, files, Git changes, and terminals in one window while each coding agent continues to use its own CLI and account.

[![Loose editor and terminal windows gather into one Teya Code Station window, where the session that needs you rises to the top. Three projects are then grouped into a workspace and one prompt runs in every repo.](docs/images/code-station-hero.gif)](https://teya-engineering.github.io/code-station/)

## Why Code Station

- **Run agents side by side.** Choose Claude Code, Codex, Copilot, Kiro (beta) or OpenCode (beta) for each session, then run independent sessions in their own Git worktrees without having them edit the same checkout. Name a session's branch yourself, or keep the one the app picks.
- **Work across repositories.** Group related projects into a reusable workspace with one lead working directory and attach the others to the same conversation. A running session can attach another project without starting over. The project also joins the workspace, and a single-project session becomes a workspace session. A workspace can also hold a single project, plain folders that are not projects, or nothing at all, for work that only needs your MCP servers and skills. It can also keep its projects for context only, with no lead, so sessions work in a folder of the workspace's own.
- **Come back caught up.** Ask for a short session recap at any time, or create one automatically when a turn finishes while you are elsewhere. Recaps stay outside the conversation, so they do not add noise to the agent's context.
- **Review like a pull request.** Click a line number in a session's changes to ask a question or request a change. A side copy of the session answers questions right there, without touching the chat. Ask another agent for a second opinion that lands as more comments, then send the changes back to the session as one prompt.
- **Stay close to the work.** Review and commit changes, browse files, use a terminal, manage MCP servers and skills, send HTTP requests, inspect Docker, run shortcuts, and start guided troubleshooting without leaving the app. You can amend a commit you already pushed, and the push review replaces it on origin with `--force-with-lease`, so nobody else's work is overwritten.

The [project website](https://teya-engineering.github.io/code-station/#features) has the complete feature overview and more product screenshots.

## Download and install

Install with [Homebrew](https://brew.sh):

```sh
brew install teya-engineering/tap/teya-code-station
```

Or download the signed and notarized app from the [latest GitHub release](https://github.com/teya-engineering/code-station/releases/latest). Open the `.dmg`, drag **Teya Code Station** to **Applications**, then launch it from there.

You need macOS 15 or later and at least one supported coding agent installed and signed in: `claude`, `codex`, `copilot`, `kiro-cli` or `opencode`.

## Build from source

You need:

- macOS 15 or later
- Xcode 26 or later. The version in `.xcode-version` is the one CI uses, so it is the safest choice
- Git
- At least one supported coding agent installed and signed in: `claude`, `codex`, `copilot`, `kiro-cli` or `opencode`. Kiro signs in through its own menu: GitHub, Google, AWS Builder ID, or your organisation's sign-in. OpenCode needs version 2 (`brew install anomalyco/tap/opencode-v2`) and uses the providers you connect with `opencode auth login`, or its own free models when none are connected. Kiro and OpenCode support is in beta.

Clone the repository and create a double-clickable app bundle:

```bash
git clone https://github.com/teya-engineering/code-station.git
cd code-station
./build-app.sh
open "build/Teya Code Station.app"
```

The build script creates an ad-hoc signed release bundle at `build/Teya Code Station.app`. You can move it to `/Applications` for normal use. The app bundle is required for the Start at Login setting.

For a quick development run without creating an app bundle:

```bash
./Scripts/swiftpm.sh run --disable-sandbox
```

## Run sessions on another machine

Your agents can run on another machine, such as a Linux server or a Mac that is always on, while you drive them from Code Station on your Mac. That machine runs `station-engine`, the session engine with no window. Code Station reaches it through an SSH tunnel.

There is no download for `station-engine` yet. You build it from source, on the machine itself or in Docker. This is an experimental feature, so turn on "Use sessions on another machine" under Settings > Experimental features first.

See [Running the engine without the app](docs/headless-engine.md) to build, install and connect.

## Team configuration

Code Station can optionally load a site configuration with the environments, API access, MCP presets, skills marketplace, starter requests, and shortcuts that belong to your organisation. Every section is optional, and the rest of the app works without a configuration file.

Teya users can import [`github.com/saltpay/code-station-settings`](https://github.com/saltpay/code-station-settings) during first-launch setup. To create a configuration for another organisation, start with [`site-defaults.example.json`](site-defaults.example.json).

See the [site configuration guide](docs/site-configuration.md) for import options, lookup rules, build integration, and the field reference.

## Development

See [CONTRIBUTING.md](CONTRIBUTING.md) for development setup, tests, architecture, and project conventions.
