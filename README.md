# ds4 Menu

A small Mac menu bar app that starts and stops [ds4](https://github.com/antirez/ds4)'s server, switches between your models, and shows how it's running: GPU use, generation speed, who is connected to the port, and the server's log.

It's an unofficial companion to ds4. It isn't made by, or affiliated with, the ds4 project or its author.

![How ds4 Menu fits together with ds4](docs/images/overview.png)

## How it fits with ds4

[ds4](https://github.com/antirez/ds4) (DwarfStar) is antirez's native inference engine for running a few large language models on hardware people can own, Macs with Metal first. One of the programs it builds is `ds4-server`, an HTTP server that speaks the OpenAI and Anthropic chat APIs on a local port.

ds4 Menu doesn't include ds4, doesn't change it and doesn't talk to the model. It does three things:

1. **Runs the command you give it.** Normally that's `ds4-server` with your model and options. It runs in a private terminal that only the app and that command can see.
2. **Stops it with Ctrl-C.** The same thing you'd do in Terminal, so ds4 shuts down cleanly.
3. **Watches from the outside.** It reads the server's log lines for "ready" and for speed, asks macOS about the GPU, and asks `lsof` who is connected to the port.

Because the app only runs a command, the same app works whether ds4-server runs directly, inside a sandbox, as a separate user through sudo, or behind a relay. You choose by editing one config file. See [Choosing a setup](#choosing-a-setup).

## What you need

- A Mac with Apple silicon.
- Apple's command line tools (`xcode-select --install`). You already have them if you built ds4.
- ds4 built on this Mac, and at least one of its model files.

## Build and run

```sh
git clone https://github.com/christofink/ds4-menu.git
cd ds4-menu
sh build.sh
open build/Ds4Menu.app
```

There's no download. The app is signed only for the Mac that built it, so build it yourself.

On first run the app writes a starter config to `~/.config/ds4-menu/config.json` and says so in the menu. Choose **Edit Config**, put in your own paths, save, and open the menu again. The config is re-read every time you open the menu while the server is stopped.

To have it start when you log in, add `build/Ds4Menu.app` under System Settings > General > Login Items.

## The menu

```
ds4: running (GLM 5.3 Flash)
Generating: 25.3 tokens/s
Mac GPU 88% · 100 GB in use
Port 8000: listening; clients: codex
Stop
Model  >
---------
Show Log
Edit Config
Open Activity Monitor
---------
Quit
```

- The icon's emblem is grey when stopped, pulses orange while loading or stopping, and is green when running.
- **Model** picks what the next Start loads. If the app's own server is running a different model, it's stopped and started again with the new one.
- **Port** names the programs connected to the server. If the server is reachable from other machines, it says `listening on ALL network interfaces`. Treat that as a warning: ds4-server has no password.
- **Show Log** is the server's recent output, kept in memory only.
- A server you started yourself in Terminal shows up as running, and Stop works on it, but its log and speed stay in that Terminal.
- Quit stops the app's own server first and waits for it.

## Config

The file is `~/.config/ds4-menu/config.json`. The smallest useful one:

```json
{
  "models": [
    {
      "name": "GLM 5.3 Flash",
      "cwd": "~/ds4",
      "command": ["~/ds4/ds4-server", "-m", "~/models/GLM-5.3-Flash-Q2.gguf",
                  "--host", "127.0.0.1", "--port", "8000"]
    }
  ]
}
```

Each model has:

| Key | Needed | Meaning |
|---|---|---|
| `name` | yes | The title in the Model menu. Must be unique. |
| `command` | yes | The program and its arguments, as a list. The program must be a full path. No shell is involved, so there's no quoting to get wrong. |
| `cwd` | no | The folder the command starts in. Defaults to your home folder. **Set it to your ds4 folder**: ds4-server loads its GPU code from `./metal`, relative to where it starts. |
| `select` | with `selectionFile` | What to write to the selection file when this model is chosen. |

Top-level keys, all optional:

| Key | Default | Meaning |
|---|---|---|
| `port` | `8000` | Used only for the Port line in the menu. The real port is whatever your command binds, so keep the two the same. |
| `readyPattern` | `ds4-server: listening on http://` | A line containing this text while loading means "running". |
| `logFilter` | `true` | Once the server is ready, show only lines that look like ds4-server's own timestamped log lines, minus the two that can quote generated text. It goes by the shape of the line, so it keeps ordinary generated text out of the log window; it isn't a guarantee against a server that sets out to imitate its own log. Set to `false` if a wrapper already filters the output. |
| `sudoSignIn` | `false` | Sign in to sudo first, alone in the terminal, then run the command. For commands that start the server as another user. See [the guide](docs/sandboxing.md#setup-3-a-separate-user). |
| `selectionFile` | none | A file the app writes the chosen model's `select` value to, for a launcher that takes no arguments. Without it, the choice is kept in the app's preferences. |
| `relaySocket` | none | A Unix socket that a wrapper serves in front of the port. If set, it must exist before the server counts as ready, and the Port line also lists clients connected through it. |
| `externalMatch` | `(^\|/)ds4-server( \|$)` | A `pgrep -f` pattern, limited to your own processes, that spots a server the app didn't start. |
| `externalStop` | `["/usr/bin/pkill", "-INT", "-x", "ds4-server"]` | The command that stops such a server. Keep it to a fixed system command like this one. With `sudoSignIn` on, the password dialog may appear for it, so it must not be something that passes on output from the server. |

Rules that apply everywhere:

- `~/` at the start of a path or argument means your home folder. In a command it also works straight after `=`, as in `"DS4_DIR=~/ds4"`. Nothing else is expanded: no `$VARIABLES`, no wildcards.
- The command gets a small fixed environment (`PATH`, `HOME`, `USER`, `LOGNAME`), not the one you see in Terminal. To pass a variable, put `"/usr/bin/env", "NAME=value"` at the front of the command.
- An unknown key is an error, so a typo can't pass silently. The menu shows what's wrong and disables Start until it's fixed.

To try a config without touching your real one, start the app from Terminal with `--config`:

```sh
build/Ds4Menu.app/Contents/MacOS/Ds4Menu --config examples/1-direct.json
```

## Choosing a setup

The app works the same in all four. What changes is how much a misbehaving server could do. Each has a ready-made config in `examples/`, and the [sandboxing guide](docs/sandboxing.md) walks through them.

| Setup | What it adds | What it costs | Config |
|---|---|---|---|
| 1. Direct | Nothing. ds4-server runs as you, with everything you can reach. | Nothing. Works out of the box. | [`1-direct.json`](examples/1-direct.json) |
| 2. Sandbox | A macOS sandbox profile: no reading your files, no writing, no outbound connections, no running other programs. | A longer command line. No extra accounts, no passwords. | [`2-seatbelt.json`](examples/2-seatbelt.json) |
| 3. Separate user | The server runs as a second, non-admin account, inside the sandbox. A flaw in the sandbox still leaves it without your files. | Creating an account, a small launcher script, and a sudo sign-in on each Start. | [`3-separate-user.json`](examples/3-separate-user.json) |
| 4. Separate user and relay | Clients connect through a private socket, so nothing else on the Mac can pose as the server or use it. | Everything in 3, plus a relay script you write or bring. | [`4-separate-user-relay.json`](examples/4-separate-user-relay.json) |

If you're not sure, start with 1 to check everything works, then move to 2.

## Security notes

- **ds4-server has no password.** Any program running on your Mac can connect to its port. Always pass `--host 127.0.0.1` so other machines can't. The app can't enforce this for you, because the command is yours; it only warns in the Port line.
- **The Port line shows what your account is allowed to see.** If the server runs as another user (setups 3 and 4), macOS hides its listener from you, the line says `listening (not visible to this user)`, and the app can't tell which addresses it is listening on. The warning about other machines only works when the server runs as you.
- **The config file is run as a command.** Anything that can edit it can make the app run something else the next time you press Start, and with `sudoSignIn` on, that command starts in a terminal where sudo has just signed in. So the app refuses a config that isn't your own file, or that your group or everyone can write to. `chmod 600` fixes that.
- **The server's output is treated as untrusted text.** It's shown in the log window, and its last line is shown in the menu if the server exits by itself. It's never run, never saved to disk, and limited in length.
- **Passwords go to sudo only.** With `sudoSignIn`, the password dialog can appear only while `sudo -v` is the one thing running in the server's terminal, or for the `externalStop` command, which runs in a terminal of its own that the server isn't in. If a password prompt shows up later, it can't be sudo's, so the app stops the server and doesn't ask. Without `sudoSignIn`, the dialog never appears.
- **What the app writes to disk:** the starter config on first run, and your model choice. Nothing else.

## Known limits

- **Stop waits.** The app sends one Ctrl-C and waits for the server to exit, however long ds4 takes to finish its current requests. It never force-kills, because with a wrapper in front that could leave the server running with nothing in front of it. A command that ignores Ctrl-C leaves the menu on "stopping"; end it from Activity Monitor.
- **The speed line depends on ds4's log format.** It was written against ds4 commit `b3f5018`. If a ds4 update changes those lines, the speed line just stops appearing.
- **GPU figures are for the whole Mac**, not only ds4. macOS doesn't give per-process figures without admin rights.
- **It needs `/usr/bin/python3`**, which comes with Apple's command line tools. The app uses a few lines of Python to give the command its terminal.
- **Mac only**, and build-from-source only.

## Tests

```sh
sh tests/run.sh             # config, log and port-line checks; no terminal or server needed
sh tests/run.sh terminal    # the terminal code, against real pseudo-terminals
sh tests/run.sh configs     # writes configs for a stand-in server into build/
```

The stand-in server (`tests/fake-server.sh`) prints the same kind of lines as ds4-server, so you can try the whole app without loading a model:

```sh
sh build.sh && sh tests/run.sh configs
build/Ds4Menu.app/Contents/MacOS/Ds4Menu --config build/fake.json
```

## What was tested

Last updated 10 December 2026, on macOS 27.2.1, with ds4 at commit `b3f5018`.

- `sh tests/run.sh`: all checks pass.
- `sh tests/run.sh terminal`: all checks pass (working folder, fixed environment, controlling terminal, ready line, Ctrl-C reaching child processes, a program that can't run, a 3 MB line of output, a command that closes its terminal).
- `examples/ds4-server.sb`, with ordinary commands in place of ds4-server: the engine and model folders can be read; the home folder can't be read or listed, also not through `/System/Volumes/Data`; nothing can be written; other ports can't be bound; hostname lookups fail; outbound connections fail, to the internet and to a local socket; programs outside the engine folder can't be run; another process can't be signalled; the clipboard can't be read.
- A real ds4-server (GLM 5.3 Flash), started and stopped by a test program that uses the app's own config, terminal and monitoring code, without the menu:
  - **Setup 1:** the model loads, the ready line is recognised, a chat request is answered, the speed, GPU and Port lines are right, and Ctrl-C stops the server cleanly.
  - **Setup 2:** the same under `examples/ds4-server.sb`. The GPU works and generation speed is the same as in setup 1. A server found by the default `externalMatch` is stopped by the default `externalStop`.
  - **Setup 3:** the same with `examples/run-server.sh` and `examples/ds4-server.sb` running as a second, non-admin account. The sudo sign-in step was done with Touch ID. The Port line reads `listening (not visible to this user)`. Ctrl-C from the app's terminal stops the other account's server. The example `externalMatch` finds a sudo-started server and the example `externalStop` stops it.
  - **Setup 4:** the same with the author's own relay script and launcher (not part of this repository), stopped with Ctrl-C.
- The menu, clicked by hand: start, the log window, a model switch, stop and quit against the stand-in server; a password prompt appearing where none is expected; and setup 4 with the author's relay, including the password dialog after cancelling Touch ID. The setup 4 checks were repeated with the app as it is now.

Setups 2 and 3 were run with the profile as it is now. Setup 1 was run before the last round of changes to the app's terminal code; the terminal checks above were run after them.

Not yet tested, and listed here so nobody assumes otherwise:

- The menu in setups 1 to 3 with a real server. The code that ties the menu, the terminal and the config together has no automated tests.
- That the profile blocks reopening the terminal, starting background jobs and sending Apple Events. The rules are there; they haven't been checked.

## Licence

MIT. See [LICENSE](LICENSE).

ds4 is a separate project with its own licence: see [its repository](https://github.com/antirez/ds4).
