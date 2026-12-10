# Sandboxing ds4-server

ds4 Menu runs whatever command you give it, so how isolated ds4-server is depends on that command. This guide goes through four setups, from none to a lot. Each one builds on the one before, and you can stop at any of them.

| | Setup | The server runs as | It can read your files | It can connect out | Other local programs can pose as the server |
|---|---|---|---|---|---|
| 1 | [Direct](#setup-1-direct) | you | yes | yes | yes, whenever it isn't running |
| 2 | [Sandbox](#setup-2-a-sandbox-profile) | you, sandboxed | no | no | yes, whenever it isn't running |
| 3 | [Separate user](#setup-3-a-separate-user) | another account, sandboxed | no, twice over | no | yes, whenever it isn't running |
| 4 | [Separate user and relay](#setup-4-a-relay-socket-in-front) | another account, sandboxed | no, twice over | no | not to clients that use the socket |

## Why bother

A model server reads two kinds of input you don't control:

- **Model files.** Tens of gigabytes downloaded from the internet and parsed by native code.
- **Prompts.** Text and images from whatever your tools feed it, including web pages and documents an agent picked up along the way.

If either one triggers a bug in the engine, the engine can do whatever its process is allowed to do. Run directly, that means everything you can do: read your documents and keys, and send them anywhere. Each setup below takes some of that away.

None of this is about ds4 being untrustworthy. It's the same reasoning as running a browser's page renderer in a sandbox.

One thing no setup here changes: **ds4-server has no password**, so always start it with `--host 127.0.0.1`. In every setup, any program on your Mac can connect to the port and use the model. Setup 4 deals with the reverse problem, a program posing as the server.

The "no" entries in the table are what the example profile is written to do. Check them on your own Mac; the README lists what has and hasn't been tested. "Connect out" means the server starting a connection, to the internet or to another program on the Mac. Connections coming in are a separate matter: see what each setup doesn't cover.

---

## Setup 1: Direct

![Setup 1: the app runs ds4-server directly](images/setup-1-direct.png)

### What you get

The simplest thing that works. The app starts `ds4-server` as you, exactly as if you'd typed the command in Terminal.

### What it doesn't cover

Anything. The server has your files, your network and your account.

### Set it up

1. Build the app and open it once. It writes a starter config.
2. Choose **Edit Config** and set the paths to your ds4 folder and model files.

### Config

[`examples/1-direct.json`](../examples/1-direct.json):

```json
{
  "port": 8000,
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

`cwd` matters: ds4-server loads its GPU code from `./metal`, relative to the folder it starts in.

---

## Setup 2: A sandbox profile

![Setup 2: ds4-server inside a sandbox profile](images/setup-2-sandbox.png)

### What you get

macOS can run a program under a profile that says what it may touch (the system is called Seatbelt, and the tool is `sandbox-exec`). The example profile, [`examples/ds4-server.sb`](../examples/ds4-server.sb), lets ds4-server:

- read the ds4 folder and the model folder, and nothing else under `/Users` or `/Volumes`
- listen on port 8000
- write its lock file, `/tmp/ds4.lock`, and nothing else

and blocks:

- outbound connections, both to the internet and to local sockets (the kind Docker, ssh-agent and password managers listen on)
- hostname lookups
- running any program outside the ds4 folder, starting background jobs, and sending Apple Events
- signalling your other processes and reading the clipboard

No extra accounts and no passwords. The only change is a longer command.

### What it doesn't cover

- The server still runs as you. The profile is the only thing between it and your files, so a mistake in the profile, or a flaw in the sandbox, gives it everything.
- The profile starts from "allow everything, then take things away", because the GPU needs a long list of system services that are impractical to allow one by one. So it limits files and network, not every system service.
- It names only a few system services to block (DNS, downloads, the clipboard, app launching). The rest stay reachable, the keychain service among them. A sandboxed process running as you is still you to those services.
- It can't pin the listening address. The server's own `--host 127.0.0.1` does that. A server that has been taken over could listen on port 8000 on every network interface, and someone on your network could then connect in. The macOS firewall (System Settings > Network > Firewall) is what stops that.
- The command lines of your other processes stay readable, and so do the temporary and cache folders under `/private/var/folders`.
- The server can still read what is typed into the app's private terminal. In this setup nothing is: the app only ever types Ctrl-C there, and the password dialog never appears without `sudoSignIn`.
- Other programs on your Mac can still connect to the port.
- `sandbox-exec` is marked deprecated by Apple. It still works and macOS uses the same system for its own apps, but the rule language isn't a documented, stable interface. Re-check after a macOS update.

### Set it up

1. Get setup 1 working first.
2. Put `sandbox-exec`, the profile and its two folders in front of the command, as below.
3. Start the server and send it a request. If it fails to start, or runs without the GPU, read the log. The comments in the profile say which rules to suspect first. Change one rule at a time.

To check the profile is doing something, run an ordinary command under it. This should fail with "Operation not permitted":

```sh
sandbox-exec -f examples/ds4-server.sb -D DS4_DIR="$HOME/ds4" -D MODEL_DIR="$HOME/models" \
    /bin/ls "$HOME"
```

### Config

[`examples/2-seatbelt.json`](../examples/2-seatbelt.json):

```json
{
  "port": 8000,
  "models": [
    {
      "name": "GLM 5.3 Flash",
      "cwd": "~/ds4",
      "command": ["/usr/bin/sandbox-exec", "-f", "~/ds4-menu/examples/ds4-server.sb",
                  "-D", "DS4_DIR=~/ds4", "-D", "MODEL_DIR=~/models",
                  "~/ds4/ds4-server", "-m", "~/models/GLM-5.3-Flash-Q2.gguf",
                  "--host", "127.0.0.1", "--port", "8000"]
    }
  ]
}
```

The profile allows writes nowhere but the lock file, so ds4 options that write to disk (`--kv-disk-dir`, `--trace`) will fail under it. That's deliberate: those are the options that put prompts on disk.

---

## Setup 3: A separate user

![Setup 3: ds4-server as a separate user, started through sudo](images/setup-3-separate-user.png)

### What you get

A second layer that doesn't depend on the first. The server runs as a different, non-admin macOS account (called `ds4runner` here), still inside the sandbox profile. If the profile has a hole, the server is still an account that owns nothing and can't read your home folder, as long as ordinary file permissions stop it. Check yours with `ls -ld ~`: it should start `drwx------` or `drwxr-x---` with a group the new account isn't in. Every Standard account is in `staff`.

You own the engine, the models, the profile and the launcher script. `ds4runner` can read them but not change them, so the sandboxed side can't rewrite its own rules.

### What it doesn't cover

- Other programs on your Mac can still connect to the port.
- You sign in to sudo on each Start (password or Touch ID).
- A second account can still see whatever is world-readable on your Mac.

### How the app handles sudo

Starting a program as another user needs sudo, and sudo needs a terminal to ask on. That's why the app runs commands in a private terminal. With `"sudoSignIn": true`, Start is two steps in that one terminal:

1. `sudo -v` runs alone. This is the only moment the app's password dialog may appear. (With Touch ID for sudo switched on, you get the system's Touch ID prompt instead, and the app's dialog only if you cancel it.)
2. Once sudo reports success, your command starts. Its own `sudo` finds the sign-in already done and doesn't ask.

After step 1 the server shares the terminal, and it could print something that looks like a password prompt. So from then on, the app treats any password prompt as hostile: it stops the server and never shows the dialog.

Stop works the same way as in every setup: the app types Ctrl-C into the terminal, and macOS delivers it to every process there, including ones running as `ds4runner` that the app couldn't signal directly.

### Set it up

These commands are a sketch. Read each one before running it, and adjust the names and paths.

1. **Create the account.** In System Settings > Users & Groups, add a **Standard** user named `ds4runner`. Don't make it an administrator. You never need to log in as it.

2. **Make a shared home for the engine and models**, owned by you, readable by everyone, writable by nobody else:

   ```sh
   sudo mkdir -p /opt/ds4
   sudo chown "$USER":staff /opt/ds4
   chmod 755 /opt/ds4
   ```

   Build or copy ds4 into `/opt/ds4/engine` and put the models in `/opt/ds4/models`. Folders inside your home folder won't do: `ds4runner` can't read them.

3. **Install the profile and the launcher:**

   ```sh
   cp examples/ds4-server.sb examples/run-server.sh /opt/ds4/
   chmod 644 /opt/ds4/ds4-server.sb
   chmod 755 /opt/ds4/run-server.sh
   ```

   Edit `/opt/ds4/run-server.sh`: set the paths, and list your models in the `case` block. [`examples/run-server.sh`](../examples/run-server.sh) explains each line. The points that matter:

   - It takes **no arguments**. Whoever can run it through sudo can only start what's written in it.
   - It starts the server with `env -i`, an empty environment, so no tokens or `DS4_*` debug switches come along.
   - It gives the server `/dev/null` as input, and the profile stops it reopening the terminal. Its output still goes to the app's terminal, where nothing is typed after the sign-in.
   - The model comes from a file the menu app writes (`SELECTED`), matched against a fixed list. The file's content is never used as a path.

4. **Check it by hand** before involving the app:

   ```sh
   sudo -H -u ds4runner /opt/ds4/run-server.sh
   ```

   The model should load and print `listening on http://127.0.0.1:8000`. Ctrl-C stops it.

5. **Point the app at it** with the config below.

### Config

[`examples/3-separate-user.json`](../examples/3-separate-user.json):

```json
{
  "port": 8000,
  "sudoSignIn": true,
  "selectionFile": "/opt/ds4/SELECTED",
  "externalMatch": "sudo .*-u ds4runner /opt/ds4/run-server\\.sh$",
  "externalStop": ["/usr/bin/sudo", "-u", "ds4runner", "/usr/bin/pkill", "-INT", "-x", "ds4-server"],
  "models": [
    {
      "name": "GLM 5.3 Flash",
      "select": "GLM-5.3-Flash-Q2.gguf",
      "cwd": "/opt/ds4",
      "command": ["/usr/bin/sudo", "-H", "-u", "ds4runner", "/opt/ds4/run-server.sh"]
    }
  ]
}
```

What the extra keys are for:

- **`sudoSignIn`** switches on the two-step start described above.
- **`selectionFile`** and **`select`**: every model has the same command, because the launcher takes no arguments. The app writes the chosen model's `select` value to the file, and the launcher reads it.
- **`externalMatch`** and **`externalStop`** are for a server you started from Terminal instead of from the menu. The app can't see or signal `ds4runner`'s processes, so it looks for your own `sudo` process, and stops the server by running `pkill` as `ds4runner`. Both are optional: if you only ever start the server from the menu, leave them out.
- **`cwd`** is a folder `ds4runner` can read. Without it the command starts in your home folder, which `ds4runner` can't read, and the shell prints a harmless `getcwd: ... Permission denied` complaint before carrying on.

### Coming from setup 1 or 2

ds4 leaves its lock file, `/tmp/ds4.lock`, behind when it exits, owned by whichever account ran it last and readable only by that account. The first start as a different account then fails with `failed to open lock file /tmp/ds4.lock: Permission denied`. Remove the file once (`sudo rm /tmp/ds4.lock`) whenever you change which account runs the server.

ds4 follows a symbolic link at that path, and `/tmp` is writable by every account. On a Mac with accounts you don't trust, look at the file (`ls -l /tmp/ds4.lock`) before starting the server as yourself.

Also wait half a minute between stopping the server as one account and starting it as the other. Until the old connections have fully closed, macOS answers the new account with `Address already in use`.

---

## Setup 4: A relay socket in front

![Setup 4: clients reach ds4-server only through a private socket](images/setup-4-relay.png)

### What you get

Setups 1 to 3 leave one gap: the port. ds4-server has no password, and a TCP port on `127.0.0.1` is open to every program on the Mac. Two things can go wrong:

- **Any local program can use your model.**
- **Any local program can pretend to be it.** Whenever ds4-server isn't running, the port is free. Something else can listen there, and your tools will send it their prompts.

A relay closes the second gap for every client you point at it. It doesn't close the first: the port is still there. The relay is a small program, running as you, that:

1. starts the server itself (through the launcher from setup 3) and reads its output
2. waits until the server says it's listening, which it can only say if it really got the port
3. only then opens a **Unix socket** inside a folder that only you can enter (mode `700`), and copies bytes between that socket and the port
4. closes the socket as soon as the server exits or says it's shutting down

Clients connect to the socket file. A socket in a private folder can't be reached, replaced or imitated by another account. The socket only exists while the server the relay started is holding the port, and macOS won't let a second program take a port that is being listened on. So a client that got an answer through the socket was talking to the real server.

Point TCP-only tools at `127.0.0.1`, not `localhost`. `localhost` can also mean the IPv6 address `::1`, which ds4-server doesn't listen on, so another program could be sitting there even while the real server runs.

### What it doesn't cover

- The TCP port is still there, because ds4-server needs it. Programs that ignore the socket and connect to the port directly still can. The relay protects the clients that use it.
- Some tools can only talk to a TCP port. A script can check that the socket answers before starting such a tool, which rules out an impostor that was already sitting on the port. It's a weaker guarantee than using the socket: nothing ties the tool's later connections to that check.
- This protects you from other programs running as other accounts. A program running as you can open the private folder too.

### Set it up

This repository doesn't include a relay. It's a short script (the author's is about 140 lines of Python using only the standard library), and what it must do is listed above. Three more rules are worth following when you write one:

- **Copy bytes, don't parse.** A relay that doesn't interpret HTTP has very little to get wrong.
- **Give the server no terminal.** Start it with `/dev/null` as input and read its output through a pipe.
- **Filter what you print.** Once requests can arrive, ds4-server's log can quote generated text in two places (the lines containing `snippet`). Pass on only its timestamped log lines, minus those.

Then tell the app about it with the config below.

### Config

[`examples/4-separate-user-relay.json`](../examples/4-separate-user-relay.json):

```json
{
  "port": 8000,
  "sudoSignIn": true,
  "readyPattern": "relay: serving",
  "relaySocket": "~/.ds4-relay/ds4.sock",
  "selectionFile": "/opt/ds4/SELECTED",
  "externalMatch": "/opt/ds4/relay\\.py$",
  "externalStop": ["/usr/bin/sudo", "-u", "ds4runner", "/usr/bin/pkill", "-INT", "-x", "ds4-server"],
  "logFilter": false,
  "models": [
    {
      "name": "GLM 5.3 Flash",
      "select": "GLM-5.3-Flash-Q2.gguf",
      "command": ["/opt/ds4/relay.py"]
    }
  ]
}
```

What changes from setup 3:

- **`command`** is the relay. The relay runs sudo itself, and because it's in the same terminal, it reuses the sign-in from `sudoSignIn`.
- **`readyPattern`** is the line your relay prints when the socket is open, in place of ds4-server's own line.
- **`relaySocket`** must exist before the app shows "running", so a printed line alone can't fake readiness. The Port line also lists clients connected through it, as `(via socket: ...)`.
- **`externalMatch`** looks for the relay, which runs as you.
- **`externalStop`** signals ds4-server, not the relay. Stopping only the relay would leave the server on the port with nothing in front of it; stopping the server makes the relay close the socket and exit by itself.
- **`logFilter`** is off because the relay already filters.

---

## Sandboxing the agent is a separate question

Everything above is about containing the engine. A coding agent that talks to the model is a different program with different risks: it runs commands. It can be run in a container or a virtual machine pointed at the port, and that's independent of which setup you use here. The engine itself can't go in a Linux container on a Mac, because containers there get no access to the GPU.
