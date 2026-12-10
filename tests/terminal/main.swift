// Checks TerminalSession against real pseudo-terminals and the stand-in server.
// Run with: sh tests/run.sh terminal
//
// Needs to run somewhere pseudo-terminals are allowed (a normal Terminal is fine).
// The sudo check is separate (see the end of this file), because it makes sudo ask you to sign in.
import Foundation

let root = CommandLine.arguments[1]
var checks = 0
var failures = 0

func check(_ ok: Bool, _ name: String) {
    checks += 1
    if !ok {
        failures += 1
        print("FAIL  \(name)")
    }
}

/// Runs one command in a terminal and collects what happened. `onLine` may act
/// on the session (interrupt it, say). Gives up after `timeout` seconds.
struct Outcome {
    var lines: [String] = []
    var status: Int32?
    var timedOut = false
    var openError: String?
}

func run(_ command: [String], cwd: String = "/", signInFirst: Bool = false, timeout: TimeInterval = 15,
         onLine: @escaping (TerminalSession, String) -> Void = { _, _ in }) -> Outcome {
    var outcome = Outcome()
    var session: TerminalSession?
    var finished = false
    let result = TerminalSession.open(
        command: command, cwd: cwd, signInFirst: signInFirst,
        onLine: { line in
            outcome.lines.append(line)
            if let session { onLine(session, line) }
        },
        onClose: { status in
            outcome.status = status
            finished = true
        })
    switch result {
    case .success(let opened): session = opened
    case .failure(let error):
        outcome.openError = error.message
        return outcome
    }
    let deadline = Date().addingTimeInterval(timeout)
    while !finished && Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    if !finished {
        outcome.timedOut = true
        session?.interrupt()
    }
    return outcome
}

func exitCode(_ status: Int32?) -> Int32? {
    guard let status, status & 0x7F == 0 else { return nil }    // nil if killed by a signal
    return (status >> 8) & 0xFF
}

// ---- The command runs in the working folder it was given ---------------------

do {
    let outcome = run(["/bin/pwd"], cwd: "/usr")
    check(outcome.openError == nil, "terminal opens: \(outcome.openError ?? "")")
    check(outcome.lines == ["/usr"], "command starts in its cwd (got \(outcome.lines))")
    check(exitCode(outcome.status) == 0 && !outcome.timedOut, "close reports the exit status")
}

// ---- A fixed, minimal environment --------------------------------------------

do {
    setenv("DS4_MENU_TEST_LEAK", "1", 1)
    let outcome = run(["/usr/bin/env"])
    let names = Set(outcome.lines.compactMap { $0.split(separator: "=").first.map(String.init) })
    check(!names.contains("DS4_MENU_TEST_LEAK"), "the app's own environment doesn't leak in")
    check(names.isSuperset(of: ["PATH", "HOME", "USER", "LOGNAME", "SUDO_PROMPT"]), "the five fixed variables are set")
    check(outcome.lines.contains("PATH=/usr/bin:/bin:/usr/sbin:/sbin"), "PATH is the fixed one")
    check(outcome.lines.contains("SUDO_PROMPT=\(passwordPrompt)"), "sudo's prompt is replaced")
}

// ---- The command has the terminal as its controlling terminal -----------------

do {
    // /dev/tty only opens for a process with a controlling terminal.
    let outcome = run(["/bin/sh", "-c", "if : < /dev/tty; then echo has-tty; else echo no-tty; fi"])
    check(outcome.lines.contains("has-tty"), "the command gets a controlling terminal (got \(outcome.lines))")
}

// ---- Start, ready, Ctrl-C, exit ------------------------------------------------

do {
    var sawReady = false
    let outcome = run(["/bin/sh", root + "/tests/fake-server.sh"]) { session, line in
        if line.contains("ds4-server: listening on http://") {
            sawReady = true
            session.interrupt()
        }
    }
    check(sawReady, "the stand-in's ready line arrives")
    check(outcome.lines.first?.hasPrefix("fake-server: loading") == true, "lines arrive in order")
    check(outcome.lines.last == "2026 00:00:00 ds4-server: shutdown requested",
          "Ctrl-C reaches the command, and its echo is left out (got \(outcome.lines.suffix(2)))")
    check(exitCode(outcome.status) == 0 && !outcome.timedOut, "the terminal closes after Ctrl-C")
}

// ---- Ctrl-C reaches every process in the terminal, not just the first ---------

do {
    // The loop runs in a child of the command, the way a server under sudo or
    // behind a relay would. Only the kernel's delivery to the whole terminal
    // can reach it: nothing here signals a process by id.
    let script = "/bin/sh -c 'trap \"echo child-got-it; exit 0\" INT; echo up; while :; do sleep 1; done'; echo parent-done"
    let outcome = run(["/bin/sh", "-c", script]) { session, line in
        if line == "up" { session.interrupt() }
    }
    check(outcome.lines == ["up", "child-got-it", "parent-done"], "Ctrl-C reaches a child process (got \(outcome.lines))")
    check(outcome.lines.last == "parent-done" && !outcome.timedOut, "the terminal closes once everything has exited")
}

// ---- A program that can't be run ------------------------------------------------

do {
    let outcome = run(["/nonexistent/ds4-server"])
    check(outcome.status != nil && exitCode(outcome.status) != 0 && !outcome.timedOut,
          "a missing program closes the terminal with a failure")
}

// ---- A flood of output doesn't stall the session --------------------------------

do {
    let outcome = run(["/bin/sh", "-c", "head -c 3000000 /dev/zero | tr '\\0' x; echo; echo after-flood"])
    check(outcome.lines.last == "after-flood" && !outcome.timedOut, "lines after a 3 MB line still arrive")
    check(outcome.lines.count == 1, "the over-long line itself is dropped")
}

// ---- A command that lets go of the terminal doesn't freeze the app --------------

do {
    // The command closes its ends of the terminal and carries on. The app must
    // keep running its main loop while it waits for the command to exit.
    var tick: Date?
    var closed = false
    let started = Date()
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { tick = Date() }
    let result = TerminalSession.open(
        command: ["/bin/sh", "-c", "exec < /dev/null > /dev/null 2>&1; sleep 6"], cwd: "/", signInFirst: false,
        onLine: { _ in }, onClose: { _ in closed = true })
    if case .failure(let error) = result { check(false, "terminal opens: \(error.message)") }
    while !closed && Date().timeIntervalSince(started) < 15 {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    check(closed, "the close is still reported")
    check(tick.map { $0.timeIntervalSince(started) < 2 } ?? false,
          "the main loop keeps running while a command that closed the terminal is still alive")
}

// ---- Echo, and what the command can do with its output handles ------------------

do {
    var offAtOff: Bool?
    var offAtOn: Bool?
    let outcome = run(["/bin/sh", "-c", "stty -echo; echo is-off; sleep 1; stty echo; echo is-on; sleep 1"]) { session, line in
        if line == "is-off" { offAtOff = session.echoIsOff }
        if line == "is-on" { offAtOn = session.echoIsOff }
    }
    check(offAtOff == true, "echoIsOff is true while the terminal hides typing (\(outcome.lines))")
    check(offAtOn == false, "echoIsOff is false once echo is back")
}

do {
    // A server started with "< /dev/null" still has stdout and stderr. They
    // must not be a way to read what is typed into the terminal.
    let outcome = run(["/bin/sh", "-c", "if read x <&1; then echo out-readable; else echo out-writeonly; fi; if read x <&2; then echo err-readable; else echo err-writeonly; fi"],
                      timeout: 4) { session, line in
        if line.hasSuffix("writeonly") || line.hasSuffix("readable") { return }
    }
    check(outcome.lines.contains("out-writeonly") && outcome.lines.contains("err-writeonly") && !outcome.timedOut,
          "stdout and stderr can't be read from (\(outcome.lines.suffix(3)), timed out: \(outcome.timedOut))")
}

// ---- Sign-in first: sudo is asked before the command runs -----------------------
//
// Only with "sh tests/run.sh terminal sudo", because it makes sudo ask you to
// sign in. Nothing is typed for you: cancel the Touch ID prompt if one appears,
// and the check then cancels sudo's password prompt itself.

if CommandLine.arguments.dropFirst(2).first == "sudo" {
    var sawPrompt = false
    var sawMarker = false
    var echoOffAtPrompt = false
    let outcome = run(["/bin/echo", "command-ran"], signInFirst: true, timeout: 60) { session, line in
        if line == passwordPrompt {
            sawPrompt = true
            echoOffAtPrompt = session.echoIsOff
            session.interrupt()
        }
        if line == signedInMarker { sawMarker = true }
    }
    if sawPrompt {
        check(echoOffAtPrompt, "the terminal hides typing while sudo waits for the password")
        check(!outcome.lines.contains("command-ran"), "the command doesn't run when sudo's sign-in is cancelled")
        check(exitCode(outcome.status) != 0 && !outcome.timedOut, "a cancelled sign-in closes the terminal with a failure")
        print("note  sudo asked for a password on the terminal")
    } else if sawMarker {
        // Signed in another way (Touch ID, or sudo needs no password here).
        check(outcome.lines.last == "command-ran", "the command runs once sudo has signed in")
        print("note  sudo signed in without a password prompt")
    } else {
        check(false, "sudo neither prompted nor signed in (got \(outcome.lines), timed out: \(outcome.timedOut))")
    }
}

print("\(checks) checks, \(failures) failed")
exit(failures == 0 ? 0 : 1)
