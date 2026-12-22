# Running the engine without the app

`station-engine` runs Code Station's session engine with no window. It keeps projects, sessions and transcripts the way the app does, and runs the agents on the machine it is on. A Mac with Code Station uses it through an SSH tunnel, in the same way it uses Code Station on another Mac.

It is meant for a Linux server or any machine with no screen. It also runs on a Mac.

## What the machine needs

- An SSH server you can sign in to with a key or an SSH agent. Code Station does not ask for passwords.
- `git`.
- The agent CLIs you want to use, such as `claude` or `codex`, installed and signed in for the same account that runs the engine. The engine looks for them in the usual places, including `~/.local/bin` and `/usr/local/bin`.
- On Linux, Swift 6.4 to build it, or Docker to build it in the `swift:6.4-noble` image.

## Install on a Mac

On an Apple silicon Mac, install it with Homebrew:

```sh
brew install --cask teya-engineering/tap/station-engine
```

This puts `station-engine` on your `PATH`, so run it as `station-engine` instead of the full path used below. `brew upgrade` keeps it current.

Or download it yourself. Each [release](https://github.com/teya-engineering/code-station/releases) has a `station-engine-<version>-macos-arm64.zip`, signed and notarized like the app:

```sh
unzip station-engine-<version>-macos-arm64.zip
mkdir -p ~/.local/lib/code-station
cp -R station-engine-<version>-macos-arm64/* ~/.local/lib/code-station/
```

## Build and install on Linux

```sh
swift build -c release --product station-engine
mkdir -p ~/.local/lib/code-station
cp -R .build/release/station-engine .build/release/MenuBarApp_StationCore.bundle ~/.local/lib/code-station/
```

Either way, keep `MenuBarApp_StationCore.bundle` in the same folder as the binary. It holds files the engine reads at run time.

## Run it

```sh
~/.local/lib/code-station/station-engine --project ~/code/app --project ~/code/api
```

`--project` adds a folder as a project. The engine remembers its projects, so later starts need no `--project` unless you add more. `--port` picks the port. Without it, the engine keeps the port it used last time, so a tunnel set up for it keeps working.

The engine listens on `127.0.0.1` only. It prints the address and saves the address and token to `engine.json`, which only your account can read:

- in `$XDG_RUNTIME_DIR/code-station/` when the system sets that folder (most Linux logins do),
- otherwise in the data folder below.

The token and the socket in the address are new on every start. After a restart, copy them again.

Ctrl-C or `SIGTERM` stops the engine. Running agent turns are stopped and the file is removed.

## Keep it running with systemd

Save this as `~/.config/systemd/user/station-engine.service`:

```ini
[Unit]
Description=Code Station engine

[Service]
ExecStart=%h/.local/lib/code-station/station-engine
Restart=on-failure

[Install]
WantedBy=default.target
```

Then run:

```sh
systemctl --user daemon-reload
systemctl --user enable --now station-engine
loginctl enable-linger "$USER"
```

`enable-linger` keeps it running after you log out. If the agent CLIs need folders added to `PATH`, add an `Environment=PATH=...` line under `[Service]`.

## Connect from a Mac

1. In Code Station on the Mac, turn on Settings > Experimental features > "Use sessions on another machine".
2. Open Other Machine under Home.
3. Enter the machine as the SSH host, the way `ssh` knows it (for example a `Host` from `~/.ssh/config`).
4. Paste the address and token from `engine.json`. To read it: `ssh <host> 'cat "$XDG_RUNTIME_DIR/code-station/engine.json"'`.

From there you can open sessions, start new ones, send prompts, answer permission requests, read changes and files, and open a shell in a session's folder.

## Where it keeps things

On Linux:

- Projects, sessions and transcripts: `~/.local/share/code-station` (or `$XDG_DATA_HOME/code-station`).
- Logs: `~/.local/state/code-station/logs` (or `$XDG_STATE_HOME/code-station/logs`).
- Settings, such as the port: `~/.config/station-engine.plist`.

On a Mac it uses the same folders as the app, so do not run both at once on one Mac.

## Limits

- Projects can only be added with `--project`. The Mac cannot add them through the tunnel.
- Kiro's sign-in is read from its `whoami` answer only, since Linux has no SQLite module for Swift.
