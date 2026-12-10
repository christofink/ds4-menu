// A menu bar app that starts and stops ds4-server and shows how it's running.
//
// What it starts is whatever the config file says: a plain ds4-server, one
// wrapped in a sandbox, one started as another user through sudo, or a relay
// script in front of any of those. The app treats them all the same way: run
// the command in a private terminal (Terminal.swift), wait for a line that
// says it's ready, and stop it with Ctrl-C.
//
// The menu also shows GPU use, generation speed, who is using the port and the
// server's recent output (Monitor.swift). The output is kept in memory only.
//
// Nothing the server prints is written to disk or acted on, and a password is
// only ever passed on to sudo.
import AppKit

private let home = NSHomeDirectory()
private let configPath = defaultConfigPath(home: home, arguments: CommandLine.arguments)
/// Where the chosen model is remembered when the config has no selectionFile.
private let selectionDefaultsKey = "selectedModel"
private let sudoSignInHint = "the command asked for a password. Set \"sudoSignIn\": true if it uses sudo"

private enum State {
    case stopped, starting, running, stopping
}

private final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let icon = makeDwarfStarChipStatusIcon()
    private let badge = NSImageView()
    private let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let noteLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let speedLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let gpuLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let portLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private var portCheckRunning = false    // an lsof pass is still under way
    private let toggle = NSMenuItem(title: "", action: #selector(toggleServer), keyEquivalent: "")
    private let modelMenu = NSMenu()
    private let log = LogWindow()
    private var speed = SpeedReader()
    private var gpuTimer: Timer?

    private var config: Config?         // nil while the config file has a problem
    private var configProblem = ""      // what that problem is
    private var configNote = ""         // said once, after writing the starter config

    private var state = State.stopped { didSet { render() } }
    private var external = false    // the server was started outside this app
    private var session: TerminalSession?   // our server, or the stop command for an outside one
    private var startedModel: Model?        // what our own server was started with
    private var sawReadyLine = false    // our server has printed the ready line
    private var ready = false       // ...and, with a relay, its socket is there: it's taking requests
    private var lastLine = ""       // most recent line of output, shown or not
    private var lastShown = ""      // most recent line that went to the log
    private var note = ""           // why the server stopped, if nobody asked it to
    private var noteIsWarning = false   // show `note` in every state, not only when stopped
    private var modelNote = ""      // result of the last model switch, if it needs saying
    private var restartAfterStop = false    // a model switch is waiting for our server to exit
    private var promptAllowed = false   // a password prompt here is really sudo's
    private var asking = false          // the password dialog is up
    private var quitting = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        modelMenu.autoenablesItems = false
        for line in [statusLine, noteLine, speedLine, gpuLine, portLine] { line.isEnabled = false }
        toggle.target = self
        let modelParent = NSMenuItem(title: "Model", action: nil, keyEquivalent: "")
        modelParent.submenu = modelMenu
        menu.delegate = self
        menu.addItem(statusLine)
        menu.addItem(noteLine)
        menu.addItem(speedLine)
        menu.addItem(gpuLine)
        menu.addItem(portLine)
        menu.addItem(toggle)
        menu.addItem(modelParent)
        menu.addItem(.separator())
        menu.addItem(item("Show Log", #selector(showLog)))
        menu.addItem(item("Edit Config", #selector(editConfig)))
        menu.addItem(item("Open Activity Monitor", #selector(openActivityMonitor)))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu

        // macOS tints the chip outline. The emblem shows the server's state.
        statusItem.button?.image = icon.chip
        badge.image = icon.emblem
        badge.setFrameSize(icon.emblemRect.size)
        badge.wantsLayer = true
        statusItem.button?.addSubview(badge)

        reloadConfig()
        checkForOutsideServer()
        // .common, so the menu keeps updating while it's open.
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.checkForOutsideServer() }
        RunLoop.main.add(timer, forMode: .common)
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if state == .stopped || external { return .terminateNow }
        quitting = true
        if state != .stopping { stop() }
        return .terminateLater      // terminalClosed() replies once the server is gone
    }

    // MARK: Config

    /// Re-reads the config file, but only while nothing is running: a server
    /// keeps the settings it was started with, its Stop included.
    private func reloadConfig() {
        guard configReloadAllowed(stopped: state == .stopped, hasTerminal: session != nil) else { return }
        switch loadConfig(path: configPath, home: home) {
        case .success(let loaded):
            config = loaded.config
            configProblem = ""
            if loaded.wroteStarter { configNote = "Wrote a starter config. Use Edit Config to set your paths" }
        case .failure(let error):
            config = nil
            configProblem = error.message
        }
        modelMenu.removeAllItems()
        for model in config?.models ?? [] {
            let item = NSMenuItem(title: model.name, action: #selector(selectModel(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = model.name
            modelMenu.addItem(item)
        }
        render()
    }

    /// The saved model choice as written: a `select` value from the selection
    /// file, or a model name from this app's preferences.
    private func storedChoice(_ config: Config) -> String? {
        if let file = config.selectionFile { return storedSelection(at: file) }
        return UserDefaults.standard.string(forKey: selectionDefaultsKey)
    }

    // MARK: Menu

    private func render() {
        let badgeColor: NSColor
        let port = config.map { "Port \($0.port)" } ?? "Port"
        switch state {
        case .stopped:
            statusLine.title = config == nil ? "ds4: config problem" : "ds4: stopped"
            toggle.title = "Start"
            badgeColor = NSColor.labelColor.withAlphaComponent(0.35)
        case .starting:
            statusLine.title = "ds4: loading \(ownModel?.name ?? "model")..."
            toggle.title = "Stop"
            badgeColor = .systemOrange
        case .running:
            statusLine.title = "ds4: running" + (ownModel.map { " (\($0.name))" } ?? "")
            toggle.title = "Stop"
            badgeColor = .systemGreen
        case .stopping:
            statusLine.title = "ds4: stopping..."
            toggle.title = "Stop"
            badgeColor = .systemOrange
        }
        toggle.isEnabled = state != .stopping && config != nil
        if portLine.title.isEmpty { portLine.title = "\(port): checking..." }
        portLine.isHidden = config == nil
        // Speed comes from the server's output, which only our own server gives us.
        speedLine.isHidden = speedLine.title.isEmpty || state != .running || external
        log.emptyText = external
            ? "This server was started outside the app, so its log is wherever it was started."
            : "Nothing yet. The log fills in when the server is started from this menu."
        if config == nil {
            noteLine.title = configProblem
            noteLine.isHidden = false
        } else if external {
            noteLine.title = modelNote.isEmpty ? "Started elsewhere - its log is where it was started" : modelNote
            noteLine.isHidden = false
        } else if !modelNote.isEmpty {
            noteLine.title = modelNote
            noteLine.isHidden = false
        } else {
            noteLine.title = note.isEmpty ? configNote : note
            noteLine.isHidden = noteLine.title.isEmpty || (state != .stopped && !noteIsWarning)
        }

        guard let button = statusItem.button else { return }
        button.toolTip = statusLine.title
        button.appearsDisabled = state == .stopped
        badge.contentTintColor = badgeColor
        // Centre the emblem over the chip.
        // The button's y axis points down; emblemRect's points up.
        badge.setFrameOrigin(NSPoint(
            x: button.bounds.midX - icon.chip.size.width / 2 + icon.emblemRect.minX,
            y: button.bounds.midY + icon.chip.size.height / 2 - icon.emblemRect.maxY))
        let changing = state == .starting || state == .stopping
        if changing && badge.layer?.animation(forKey: "pulse") == nil {
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 1
            pulse.toValue = 0.25
            pulse.duration = 0.8
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            badge.layer?.add(pulse, forKey: "pulse")
        } else if !changing {
            badge.layer?.removeAnimation(forKey: "pulse")
        }
    }

    // GPU and port figures are only read while the menu is open, every 2 seconds.
    func menuWillOpen(_ menu: NSMenu) {
        reloadConfig()
        if let config {
            let selected = ownModel ?? selectedModel(in: config, stored: storedChoice(config))
            for item in modelMenu.items { item.state = item.title == selected.name ? .on : .off }
        }
        refreshMonitors()
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.refreshMonitors() }
        RunLoop.main.add(timer, forMode: .common)
        gpuTimer = timer
    }

    func menuDidClose(_ menu: NSMenu) {
        gpuTimer?.invalidate()
        gpuTimer = nil
        portLine.title = ""     // render() puts "checking..." back
        render()
    }

    private func refreshMonitors() {
        let status = gpuStatus()
        gpuLine.title = status ?? ""
        gpuLine.isHidden = status == nil
        refreshPort()
    }

    /// lsof runs off the main thread so a slow one can't freeze the menu; one pass at a time.
    private func refreshPort() {
        guard !portCheckRunning, let config else { return }
        portCheckRunning = true
        let serving = state == .running
        DispatchQueue.global().async { [weak self] in
            let line = portStatus(port: config.port, relaySocket: config.relaySocket, serving: serving)
            DispatchQueue.main.async {
                self?.portCheckRunning = false
                if self?.gpuTimer != nil { self?.portLine.title = line }    // the menu is still open
            }
        }
    }

    @objc private func showLog() {
        log.show()
    }

    /// Opens the config in the default text editor.
    @objc private func editConfig() {
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = ["-t", configPath]
        try? open.run()
    }

    @objc private func openActivityMonitor() {
        NSWorkspace.shared.openApplication(
            at: URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"),
            configuration: NSWorkspace.OpenConfiguration())
    }

    @objc private func toggleServer() {
        if state == .stopped {
            start()
        } else if external {
            stopOutsideServer()
        } else {
            stop()
        }
    }

    // MARK: Models

    /// The model our own server was started with, while it's loading or running.
    /// Nil when stopped, stopping, or when the server was started elsewhere (its
    /// model isn't known, so the tick falls back to the saved choice).
    private var ownModel: Model? {
        !external && (state == .starting || state == .running) ? startedModel : nil
    }

    @objc private func selectModel(_ sender: NSMenuItem) {
        guard let config, let model = config.models.first(where: { $0.name == sender.title }) else { return }
        let stored = storedChoice(config)
        // Compare with the choice as written, not the first-model fallback, so
        // picking the first model replaces a missing or unknown value.
        let needsWrite = (config.selectionFile != nil ? model.select : model.name) != stored
        // Restart only when our own server is on a different model, not just
        // because the saved choice changed (it may have been edited while running).
        let needsRestart = ownModel != nil && ownModel != model
        guard needsWrite || needsRestart else { return }
        let changesNextStart = model != selectedModel(in: config, stored: stored)
        modelNote = ""
        if needsWrite {
            if let file = config.selectionFile {
                if let problem = writeSelection(model, to: file) {
                    modelNote = problem
                    render()
                    return
                }
            } else {
                UserDefaults.standard.set(model.name, forKey: selectionDefaultsKey)
            }
        }
        if needsRestart {
            // Stop our server and start again once it has exited (terminalClosed),
            // since only one can hold the port.
            restartAfterStop = true
            stop()
        } else if external && changesNextStart {
            // Not ours to stop. The choice applies when that server is next started.
            modelNote = "Saved. Restart that server yourself to switch models"
        }
        render()    // anything else takes effect at the next Start
    }

    // MARK: Our own server

    private func start() {
        guard let config else { return }
        note = ""
        noteIsWarning = false
        modelNote = ""
        configNote = ""
        log.clear()     // the last run's log stays readable until the next start
        speed = SpeedReader()
        speedLine.title = ""
        sawReadyLine = false
        ready = false
        lastLine = ""
        lastShown = ""
        let model = selectedModel(in: config, stored: storedChoice(config))
        if let problem = startProblem(for: model) {
            note = problem
            render()
            return
        }
        startedModel = model
        promptAllowed = config.sudoSignIn   // only until sudo says it's signed in
        if let problem = openSession(command: model.command, cwd: model.cwd, signInFirst: config.sudoSignIn) {
            note = problem
            render()
        } else {
            state = .starting
        }
    }

    private func stop() {
        state = .stopping
        session?.interrupt()
    }

    /// Runs a command in a new private terminal. Returns what went wrong, or nil.
    private func openSession(command: [String], cwd: String, signInFirst: Bool) -> String? {
        let result = TerminalSession.open(
            command: command, cwd: cwd, signInFirst: signInFirst,
            onLine: { [weak self] line in self?.handle(line) },
            onClose: { [weak self] status in self?.terminalClosed(status: status) })
        switch result {
        case .success(let opened):
            session = opened
            return nil
        case .failure(let error):
            promptAllowed = false
            return error.message
        }
    }

    private func handle(_ line: String) {
        guard let config else { return }
        if line == passwordPrompt {
            if promptAllowed {
                askPassword()
            } else if external {
                // The stop command wants a password and the config doesn't expect one.
                modelNote = "Not stopped: " + sudoSignInHint
                session?.interrupt()
            } else if state != .stopping {
                // With sudoSignIn, sudo is already signed in, so this is either
                // sudo not keeping sign-ins (timestamp_timeout=0) or something
                // else in the terminal imitating it. Without it, no prompt is
                // expected at all. Either way, don't ask: shut down.
                // The warning shows while stopping too: whatever printed the
                // prompt may also ignore Ctrl-C.
                note = config.sudoSignIn
                    ? "Stopped: a password prompt appeared after sudo had signed in. If this stays on \"stopping\", end ds4-server in Activity Monitor"
                    : "Stopped: " + sudoSignInHint
                noteIsWarning = true
                stop()
            }
            return
        }
        if line == signedInMarker && !external {
            promptAllowed = false
            return
        }
        lastLine = line
        guard !external else { return }     // the stop command's output isn't the server's log
        // Once requests can arrive, the output can contain generated text.
        if !config.logFilter || !sawReadyLine || logLineAllowed(line) {
            log.add(line)
            lastShown = line
            if let text = speed.read(line) {
                speedLine.title = text
                render()
            }
        }
        if state == .starting && line.contains(config.readyPattern) {
            sawReadyLine = true
            checkReady()
        }
    }

    /// Our server is ready once it has printed the ready line and, if there's a
    /// relay, the relay's socket exists. With a relay the line alone isn't proof
    /// (the server's output shares the terminal while it loads). The socket may
    /// appear just after the line, so this is also called from the 2-second timer.
    private func checkReady() {
        guard let config, !external, state == .starting, sawReadyLine,
              config.relaySocket.map(isSocket) ?? true else { return }
        ready = true
        state = .running
    }

    private func askPassword() {
        guard !asking, let asked = session else { return }
        asking = true
        defer { asking = false }
        let panel = PasswordPanel(
            title: external ? "Stop ds4" : "Start ds4",
            message: lastLine == "Sorry, try again."
                ? lastLine
                : "Your Mac password, for sudo to \(external ? "stop" : "start") the server.")
        let password = panel.ask()
        // The dialog can outlive the terminal it was for; never type into another one.
        guard session === asked, promptAllowed else { return }
        if let password {
            // sudo turns echo off before it asks. If echo is on, sudo is no
            // longer the one reading, and the password would come back as output.
            guard asked.echoIsOff else {
                note = "Stopped: sudo was no longer waiting for the password, so it wasn't sent"
                noteIsWarning = true
                if external { asked.interrupt() } else { stop() }
                return
            }
            asked.send(password + "\n")
        } else if external {
            asked.interrupt()       // gives up on the stop command, not the server
        } else {
            stop()
        }
    }

    private func terminalClosed(status: Int32) {
        session = nil
        promptAllowed = false
        if external {
            // That was the stop command. If it worked, stay on "stopping" until
            // checkForOutsideServer sees the server go; if not, nothing has changed.
            if status != 0 {
                external = false
                state = .stopped
                checkForOutsideServer()     // puts back "running" if it's still there
            }
            return
        }
        let restart = restartAfterStop && !quitting && state == .stopping
        restartAfterStop = false
        // The server's last words, as a hint to why it exited. It's untrusted
        // text in the menu, so it's labelled and kept short.
        if state != .stopping && !lastShown.isEmpty { note = "Last output: " + String(lastShown.prefix(120)) }
        state = .stopped
        if quitting { NSApp.reply(toApplicationShouldTerminate: true) }
        if restart { start() }
    }

    // MARK: A server started elsewhere

    /// Notice a server that something else started. Only looks at the process
    /// list and the relay socket's file, so it never connects to the model.
    private func checkForOutsideServer() {
        checkReady()
        guard session == nil, let config else { return }    // our own server or stop command is running
        let pgrep = Process()
        pgrep.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        pgrep.arguments = ["-U", String(getuid()), "-f", config.externalMatch]
        pgrep.standardOutput = FileHandle.nullDevice
        pgrep.standardError = FileHandle.nullDevice
        guard (try? pgrep.run()) != nil else { return }
        pgrep.waitUntilExit()

        guard pgrep.terminationStatus == 0 else {
            if external {
                external = false
                modelNote = ""
                state = .stopped
            }
            return
        }
        // We ran the stop command: wait for the server to go rather than showing
        // "loading" for the moment it's alive with its socket already closed.
        if external && state == .stopping { return }
        let serving = config.relaySocket.map(isSocket) ?? true
        let seen: State = serving ? .running : .starting
        if !external || state != seen {
            external = true
            note = ""
            noteIsWarning = false
            state = seen
        }
    }

    private func stopOutsideServer() {
        guard let config else { return }
        modelNote = ""
        lastLine = ""
        // Only the stop command runs in this terminal, so there's no sign-in
        // step: with sudoSignIn, a prompt here can only be its own sudo's.
        promptAllowed = config.sudoSignIn
        if let problem = openSession(command: config.externalStop, cwd: home, signInFirst: false) {
            modelNote = problem
            render()
        } else {
            state = .stopping
        }
    }
}

private let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.run()
