// Runs a command inside a private pseudo-terminal.
//
// Why a terminal rather than a plain child process:
//   1. The server may run as another user (through sudo), and then this app
//      can't signal it. A Ctrl-C byte written to the terminal can: the kernel
//      delivers it to everything running there, whoever it runs as.
//   2. sudo needs a terminal to ask for a password on.
//
// Everything read from the terminal is untrusted and only handed on as text.
import Foundation

/// sudo prints this instead of "Password:", so the prompt can't be confused
/// with anything else in the output.
let passwordPrompt = "ds4-menu: sudo wants the password"
/// Printed once "sudo -v" has succeeded, just before the command takes over.
let signedInMarker = "ds4-menu: sudo is signed in"

// macOS only makes a terminal the controlling one (where sudo prompts, and
// where Ctrl-C lands) when the process asks, and posix_spawn can't ask. So
// commands are started through a short Python script, which asks, moves to the
// working folder and then becomes the command.
private let python = "/usr/bin/python3"
private let claimTerminal = """
    import fcntl, os, sys, termios
    fcntl.ioctl(0, termios.TIOCSCTTY, 0)
    os.chdir(sys.argv[1])
    os.execv(sys.argv[2], sys.argv[2:])
    """

// This version signs in to sudo first, on its own, and only then becomes the
// command. The server shares the terminal once it's running and could print a
// fake password prompt into it, so the password is only ever asked for while
// "sudo -v" is the one thing in the terminal. The command's own sudo then
// finds the sign-in already done (same terminal, same session) and doesn't ask.
// The marker is printed after a line break of its own, so it's recognised even
// if sudo left an unfinished line behind.
private let signInThenRun = """
    import fcntl, os, subprocess, sys, termios
    fcntl.ioctl(0, termios.TIOCSCTTY, 0)
    os.chdir(sys.argv[1])
    if subprocess.call(["/usr/bin/sudo", "-v"]) != 0:
        sys.exit(1)
    print("\\n\(signedInMarker)", flush=True)
    os.execv(sys.argv[2], sys.argv[2:])
    """

final class TerminalSession {
    private let masterFD: Int32
    private let childPID: pid_t
    private var source: DispatchSourceRead?
    private var buffer = LineBuffer()
    private let onLine: (String) -> Void
    private let onClose: (Int32) -> Void

    private init(masterFD: Int32, childPID: pid_t,
                 onLine: @escaping (String) -> Void, onClose: @escaping (Int32) -> Void) {
        self.masterFD = masterFD
        self.childPID = childPID
        self.onLine = onLine
        self.onClose = onClose
    }

    /// Runs `command` in a new private terminal, starting in `cwd`. With
    /// `signInFirst`, "sudo -v" runs alone first and `signedInMarker` is printed
    /// before the command takes over.
    ///
    /// Both callbacks arrive on the main queue. `onLine` gets every line,
    /// including `passwordPrompt` and `signedInMarker`. `onClose` gets the
    /// command's wait status once the terminal has closed, which means the
    /// command and everything it started in the terminal are gone.
    static func open(command: [String], cwd: String, signInFirst: Bool,
                     onLine: @escaping (String) -> Void,
                     onClose: @escaping (Int32) -> Void) -> Result<TerminalSession, ConfigError> {
        let masterFD = posix_openpt(O_RDWR | O_NOCTTY)
        guard masterFD >= 0, grantpt(masterFD) == 0, unlockpt(masterFD) == 0,
              let terminal = ptsname(masterFD) else {
            if masterFD >= 0 { close(masterFD) }
            return .failure(ConfigError(message: "Couldn't open a pseudo-terminal"))
        }

        // SETSID puts the command in its own session with the terminal as its
        // stdin; the script then makes it the controlling terminal.
        // CLOEXEC_DEFAULT keeps our end out of the command: if it held it,
        // the terminal wouldn't close when this app dies.
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        posix_spawn_file_actions_addopen(&actions, 0, terminal, O_RDWR, 0)
        // Output handles are write-only, so a command whose stdin is taken
        // away (a launcher's "< /dev/null") has no handle left to read the
        // terminal through.
        posix_spawn_file_actions_addopen(&actions, 1, terminal, O_WRONLY, 0)
        posix_spawn_file_actions_addopen(&actions, 2, terminal, O_WRONLY, 0)
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))
        defer {
            posix_spawn_file_actions_destroy(&actions)
            posix_spawnattr_destroy(&attributes)
        }

        // A fixed, minimal environment: nothing from this app's own leaks in.
        let arguments = [python, "-I", "-c", signInFirst ? signInThenRun : claimTerminal, cwd] + command
        let environment = [
            "PATH=/usr/bin:/bin:/usr/sbin:/sbin",
            "HOME=\(NSHomeDirectory())",
            "USER=\(NSUserName())",
            "LOGNAME=\(NSUserName())",
            "SUDO_PROMPT=\(passwordPrompt)\n",
        ]
        let argv = arguments.map { strdup($0) } + [nil]
        let envp = environment.map { strdup($0) } + [nil]
        defer { (argv + envp).forEach { free($0) } }

        var childPID: pid_t = 0
        let error = posix_spawn(&childPID, python, &actions, &attributes, argv, envp)
        guard error == 0 else {
            close(masterFD)
            return .failure(ConfigError(message: "Couldn't start \(command[0]): \(String(cString: strerror(error)))"))
        }

        let session = TerminalSession(masterFD: masterFD, childPID: childPID, onLine: onLine, onClose: onClose)
        // The source closes the terminal itself once it has stopped watching
        // it, so the descriptor can't be reused while still being watched.
        let source = DispatchSource.makeReadSource(fileDescriptor: masterFD, queue: .main)
        source.setEventHandler { session.readOutput() }
        source.setCancelHandler { close(masterFD) }
        source.resume()
        session.source = source
        return .success(session)
    }

    /// True while the terminal isn't echoing what is typed, as it is while
    /// sudo waits for a password. Typing a password when this is false would
    /// send it back as output.
    var echoIsOff: Bool {
        var settings = termios()
        guard source != nil, tcgetattr(masterFD, &settings) == 0 else { return false }
        return settings.c_lflag & tcflag_t(ECHO) == 0
    }

    /// Types `text` into the terminal. Does nothing once it has closed.
    func send(_ text: String) {
        guard source != nil else { return }
        let bytes = Array(text.utf8)
        _ = write(masterFD, bytes, bytes.count)
    }

    /// Ctrl-C: the kernel sends SIGINT to everything running in the terminal.
    func interrupt() {
        send("\u{03}")
    }

    private func readOutput() {
        guard let source else { return }
        var bytes = [UInt8](repeating: 0, count: 65536)
        let count = read(masterFD, &bytes, bytes.count)
        if count < 0 && (errno == EINTR || errno == EAGAIN) { return }
        guard count > 0 else {
            // The terminal closed: the command and everything it started are gone.
            source.cancel()
            self.source = nil       // also ends the cycle that kept this session alive
            var status: Int32 = 0
            waitpid(childPID, &status, 0)
            onClose(status)
            return
        }
        for line in buffer.append(Data(bytes[..<count])) { onLine(line) }
    }
}
