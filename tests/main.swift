// Checks for the parts of the app that need no window, terminal or server.
// Run with: sh tests/run.sh
import Foundation

var checks = 0
var failures = 0

func check(_ ok: Bool, _ name: String, line: Int = #line) {
    checks += 1
    if !ok {
        failures += 1
        print("FAIL  \(name) (tests/main.swift:\(line))")
    }
}

func parse(_ json: String) throws -> Config {
    try parseConfig(Data(json.utf8), home: "/h")
}

/// The config must be refused, with a message that names what's wrong.
func refused(_ json: String, mentions word: String, _ name: String, line: Int = #line) {
    do {
        _ = try parse(json)
        check(false, name + " (was accepted)", line: line)
    } catch let error as ConfigError {
        check(error.message.contains(word), name + " (message was: \(error.message))", line: line)
    } catch {
        check(false, name + " (threw something else)", line: line)
    }
}

func freshFolder() -> String {
    let base = ProcessInfo.processInfo.environment["TMPDIR"] ?? NSTemporaryDirectory()
    let path = base + "/ds4-menu-tests-" + UUID().uuidString
    try! FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    return path
}

let oneModel = #"{"name":"A","command":["~/ds4/ds4-server","-m","~/m.gguf"]}"#

// ---- Config: defaults -------------------------------------------------------

do {
    let config = try parse(#"{"models":[\#(oneModel)]}"#)
    check(config.port == 8000, "default port")
    check(config.readyPattern == "ds4-server: listening on http://", "default readyPattern")
    check(config.relaySocket == nil, "default relaySocket")
    check(config.selectionFile == nil, "default selectionFile")
    check(config.sudoSignIn == false, "default sudoSignIn")
    check(config.externalMatch == "(^|/)ds4-server( |$)", "default externalMatch")
    check(config.externalStop == ["/usr/bin/pkill", "-INT", "-x", "ds4-server"], "default externalStop")
    check(config.logFilter == true, "default logFilter")
    check(config.models.count == 1 && config.models[0].name == "A", "model name")
    check(config.models[0].command == ["/h/ds4/ds4-server", "-m", "/h/m.gguf"], "tilde expanded in command")
    check(config.models[0].cwd == "/h", "default cwd is home")
    check(config.models[0].select == nil, "default select")
} catch {
    check(false, "minimal config parses: \(error)")
}

// ---- Config: tilde only at the start ----------------------------------------

do {
    let config = try parse(#"""
        {"relaySocket":"~/.s/x.sock",
         "models":[{"name":"A","command":["/bin/x","a~/b","~"],"cwd":"~/ds4"}]}
        """#)
    check(config.models[0].command == ["/bin/x", "a~/b", "/h"], "tilde only expands at the start")
    check(config.relaySocket == "/h/.s/x.sock", "tilde expanded in relaySocket")
    check(config.models[0].cwd == "/h/ds4", "tilde expanded in cwd")
    let assigned = try parse(#"{"models":[{"name":"A","command":["/bin/x","DIR=~/ds4","A=B=~/c","=~","X=~user/d"]}]}"#)
    check(assigned.models[0].command == ["/bin/x", "DIR=/h/ds4", "A=B=~/c", "=/h", "X=~user/d"],
          "tilde also expands straight after the first = (as in a shell assignment)")
} catch {
    check(false, "tilde config parses: \(error)")
}

// ---- Config: all keys -------------------------------------------------------

do {
    let config = try parse(#"""
        {"port":9001,"readyPattern":"relay: up","relaySocket":"/s/x.sock",
         "selectionFile":"~/SELECTED","sudoSignIn":true,"externalMatch":"relay\\.py$",
         "externalStop":["/usr/bin/sudo","-u","ds4runner","/usr/bin/pkill","-INT","-x","ds4-server"],
         "logFilter":false,
         "models":[{"name":"A","select":"a.gguf","command":["/opt/relay.py"]},
                   {"name":"B","select":"b.gguf","command":["/opt/relay.py"]}]}
        """#)
    check(config.port == 9001, "port read")
    check(config.readyPattern == "relay: up", "readyPattern read")
    check(config.selectionFile == "/h/SELECTED", "selectionFile read and expanded")
    check(config.sudoSignIn, "sudoSignIn read")
    check(config.externalMatch == "relay\\.py$", "externalMatch read")
    check(config.externalStop.count == 7, "externalStop read")
    check(config.logFilter == false, "logFilter read")
    check(config.models.map(\.select) == ["a.gguf", "b.gguf"], "select read")
} catch {
    check(false, "full config parses: \(error)")
}

// ---- Config: refusals -------------------------------------------------------

refused("{not json", mentions: "JSON", "not JSON")
refused("[1,2]", mentions: "JSON", "JSON but not an object")
refused("{}", mentions: "models", "no models")
refused(#"{"models":[]}"#, mentions: "models", "empty models")
refused(#"{"models":[{"name":"A","command":[]}]}"#, mentions: "command", "empty command")
refused(#"{"models":[{"name":"A"}]}"#, mentions: "command", "missing command")
refused(#"{"models":[{"command":["/bin/x"]}]}"#, mentions: "name", "missing name")
refused(#"{"models":[{"name":"A","command":["ds4-server"]}]}"#, mentions: "absolute", "relative program")
refused(#"{"models":[{"name":"A","command":["/bin/x", 5]}]}"#, mentions: "command", "non-string in command")
refused(#"{"models":[\#(oneModel),\#(oneModel)]}"#, mentions: "A", "duplicate names")
refused(#"{"prot":8000,"models":[\#(oneModel)]}"#, mentions: "prot", "unknown top-level key")
refused(#"{"models":[{"name":"A","cmd":["/bin/x"],"command":["/bin/x"]}]}"#, mentions: "cmd", "unknown model key")
refused(#"{"port":0,"models":[\#(oneModel)]}"#, mentions: "port", "port 0")
refused(#"{"port":70000,"models":[\#(oneModel)]}"#, mentions: "port", "port 70000")
refused(#"{"port":"8000","models":[\#(oneModel)]}"#, mentions: "port", "port as text")
refused(#"{"sudoSignIn":"yes","models":[\#(oneModel)]}"#, mentions: "sudoSignIn", "sudoSignIn as text")
refused(#"{"selectionFile":"/s/SEL","models":[\#(oneModel)]}"#, mentions: "select", "selectionFile without select")
refused(#"""
    {"selectionFile":"/s/SEL","models":[{"name":"A","select":"x","command":["/bin/x"]},
                                        {"name":"B","select":"x","command":["/bin/x"]}]}
    """#, mentions: "select", "duplicate select")
refused(#"{"externalStop":[],"models":[\#(oneModel)]}"#, mentions: "externalStop", "empty externalStop")
refused(#"{"externalMatch":"","models":[\#(oneModel)]}"#, mentions: "externalMatch", "empty externalMatch")
refused(#"{"readyPattern":"","models":[\#(oneModel)]}"#, mentions: "readyPattern", "empty readyPattern")
refused(#"{"selectionFile":"/s/SEL","models":[{"name":"A","select":"a\nb","command":["/bin/x"]}]}"#,
        mentions: "select", "a select value with a line break")
refused(#"{"models":[{"name":"A","command":["/bin/x","a\u0000b"]}]}"#, mentions: "command", "a NUL in a command argument")
refused(#"{"models":[{"name":"A\tB","command":["/bin/x"]}]}"#, mentions: "name", "a control character in a name")

// ---- Selection --------------------------------------------------------------

do {
    let byFile = try parse(#"""
        {"selectionFile":"/s/SEL","models":[{"name":"A","select":"a.gguf","command":["/bin/x"]},
                                            {"name":"B","select":"b.gguf","command":["/bin/x"]}]}
        """#)
    check(selectedModel(in: byFile, stored: "b.gguf").name == "B", "selection file picks by select")
    check(selectedModel(in: byFile, stored: "zzz").name == "A", "unknown select falls back to the first")
    check(selectedModel(in: byFile, stored: "").name == "A", "empty select falls back to the first")
    check(selectedModel(in: byFile, stored: nil).name == "A", "missing select falls back to the first")
    check(selectedModel(in: byFile, stored: "B").name == "A", "a name is not a select value")

    let byName = try parse(#"""
        {"models":[{"name":"A","command":["/bin/x"]},{"name":"B","command":["/bin/x"]}]}
        """#)
    check(selectedModel(in: byName, stored: "B").name == "B", "saved name picks the model")
    check(selectedModel(in: byName, stored: "gone").name == "A", "removed model falls back to the first")
    check(selectedModel(in: byName, stored: nil).name == "A", "nothing saved means the first")

    let folder = freshFolder()
    let path = folder + "/SELECTED"
    check(writeSelection(byFile.models[1], to: path) == nil, "writeSelection succeeds")
    check((try? String(contentsOfFile: path, encoding: .utf8)) == "b.gguf\n", "writeSelection content")
    let mode = (try? FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int) ?? 0
    check(mode == 0o644, "writeSelection mode 644")
    check((try? FileManager.default.contentsOfDirectory(atPath: folder)) == ["SELECTED"], "no temp file left")
    check(storedSelection(at: path) == "b.gguf", "storedSelection reads the first line")
    try! "x.gguf\nsecond line\n".write(toFile: path, atomically: false, encoding: .utf8)
    check(storedSelection(at: path) == "x.gguf", "storedSelection ignores later lines")
    check(storedSelection(at: folder + "/missing") == nil, "storedSelection of a missing file")
    try? FileManager.default.createSymbolicLink(atPath: folder + "/link", withDestinationPath: path)
    check(storedSelection(at: folder + "/link") == nil, "storedSelection doesn't follow a link")
    check(storedSelection(at: folder) == nil, "storedSelection of a folder")
    mkfifo(folder + "/pipe", 0o600)
    check(storedSelection(at: folder + "/pipe") == nil, "storedSelection of a pipe returns at once")

    // Something else that can write to the folder must not be able to aim the write at another file.
    let victim = folder + "/victim"
    try! "keep".write(toFile: victim, atomically: false, encoding: .utf8)
    try! FileManager.default.createSymbolicLink(atPath: path + ".tmp", withDestinationPath: victim)
    check(writeSelection(byFile.models[0], to: path) == nil, "writeSelection succeeds beside a planted link")
    check((try? String(contentsOfFile: victim, encoding: .utf8)) == "keep", "a planted temp-file link isn't written through")
    check((try? String(contentsOfFile: path, encoding: .utf8)) == "a.gguf\n", "the selection is still written")

    check(writeSelection(byFile.models[1], to: "/nonexistent-dir/SELECTED") != nil, "writeSelection reports failure")
    check(!FileManager.default.fileExists(atPath: "/nonexistent-dir"), "failed write creates nothing")
} catch {
    check(false, "selection configs parse: \(error)")
}

// ---- Relay socket check -------------------------------------------------------

do {
    let folder = freshFolder()
    let plain = folder + "/plain"
    try! "x".write(toFile: plain, atomically: false, encoding: .utf8)
    check(!isSocket(plain), "a regular file isn't a socket")
    check(!isSocket(folder + "/missing"), "a missing file isn't a socket")
    check(!isSocket(folder), "a folder isn't a socket")

    // A real listening Unix socket, on a short path (socket paths are limited to about 100 characters).
    let base = ProcessInfo.processInfo.environment["TMPDIR"] ?? NSTemporaryDirectory()
    let socketPath = base + "/ds4m-" + UUID().uuidString.prefix(8) + ".sock"
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &address.sun_path) { buffer in
        buffer.copyBytes(from: Array(socketPath.utf8).prefix(buffer.count - 1))
    }
    let bound = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    check(bound == 0, "test socket created at \(socketPath)")
    check(isSocket(socketPath), "a Unix socket is a socket")
    close(fd)
    unlink(socketPath)
}

// ---- Start problems ---------------------------------------------------------

func model(_ program: String, cwd: String = "/") -> Model {
    Model(name: "M", command: [program], select: nil, cwd: cwd)
}
check(startProblem(for: model("/bin/sh")) == nil, "an executable is fine")
check(startProblem(for: model("/nonexistent/ds4-server"))?.contains("/nonexistent/ds4-server") == true,
      "missing program is named")
check(startProblem(for: model("/etc/hosts")) != nil, "non-executable file is a problem")
check(startProblem(for: model("/bin")) != nil, "a folder is a problem")
check(startProblem(for: model("/bin/sh", cwd: "/nonexistent-dir"))?.contains("/nonexistent-dir") == true,
      "missing cwd is named")

// ---- Config path and loading ------------------------------------------------

check(defaultConfigPath(home: "/h", arguments: ["Ds4Menu"]) == "/h/.config/ds4-menu/config.json", "default config path")
check(defaultConfigPath(home: "/h", arguments: ["Ds4Menu", "--config", "/x/y.json"]) == "/x/y.json", "--config wins")
check(defaultConfigPath(home: "/h", arguments: ["Ds4Menu", "--config", "~/y.json"]) == "/h/y.json", "--config expands tilde")
check(defaultConfigPath(home: "/h", arguments: ["Ds4Menu", "--config"]) == "/h/.config/ds4-menu/config.json",
      "--config without a value is ignored")

do {
    let folder = freshFolder()
    let path = folder + "/sub/config.json"
    switch loadConfig(path: path, home: "/h") {
    case .success(let loaded):
        check(loaded.wroteStarter, "missing config reports the starter was written")
        check(loaded.config.models.count >= 1, "starter config has a model")
    case .failure(let error):
        check(false, "missing config loads the starter: \(error.message)")
    }
    check((try? String(contentsOfFile: path, encoding: .utf8)) == starterConfig, "starter config written to disk")
    if case .success(let again) = loadConfig(path: path, home: "/h") {
        check(!again.wroteStarter, "existing config isn't rewritten")
    } else {
        check(false, "existing starter loads")
    }
    try! "{broken".write(toFile: path, atomically: false, encoding: .utf8)
    chmod(path, 0o664)
    if case .failure(let error) = loadConfig(path: path, home: "/h") {
        check(error.message.contains("writable"), "a config others can write to is refused")
    } else {
        check(false, "a config others can write to is refused")
    }
    chmod(path, 0o600)
    if case .failure(let error) = loadConfig(path: path, home: "/h") {
        check(error.message.contains("JSON"), "broken config reports JSON")
    } else {
        check(false, "broken config is refused")
    }
    check((try? String(contentsOfFile: path, encoding: .utf8)) == "{broken", "broken config is left alone")
}

// ---- Config reload rule -----------------------------------------------------

check(configReloadAllowed(stopped: true, hasTerminal: false), "reload when stopped")
check(!configReloadAllowed(stopped: false, hasTerminal: false), "no reload while running")
check(!configReloadAllowed(stopped: true, hasTerminal: true), "no reload while a terminal is open")
check(!configReloadAllowed(stopped: false, hasTerminal: true), "no reload while running in a terminal")

// ---- Lines ------------------------------------------------------------------

do {
    var buffer = LineBuffer()
    check(buffer.append(Data("a\nb".utf8)) == ["a"], "a complete line comes out, the rest waits")
    check(buffer.append(Data("c\n".utf8)) == ["bc"], "a split line is joined")
    check(buffer.append(Data("\u{1B}[31mred\u{1B}[0m\n".utf8)) == ["red"], "colour codes are stripped")
    check(buffer.append(Data("  \n\n\r\n".utf8)) == [], "blank lines are dropped")
    check(buffer.append(Data("  padded \r\n".utf8)) == ["padded"], "lines are trimmed")
    check(buffer.append(Data([0xFF, 0x41, 0x0A])).count == 1, "invalid UTF-8 still gives a line")
    check(buffer.append(Data("^Cshutdown requested\n".utf8)) == ["shutdown requested"], "the terminal's echo of Ctrl-C is removed")
    check(buffer.append(Data("^C\n".utf8)) == [], "a line that is only the echo is dropped")
    check(buffer.append(Data("a ^C b\n".utf8)) == ["a ^C b"], "^C elsewhere in a line is kept")

    var flooded = LineBuffer()
    check(flooded.append(Data(repeating: UInt8(ascii: "x"), count: 2_000_000)) == [], "a flood with no newline gives nothing")
    check(flooded.append(Data("y\nok\n".utf8)).last == "ok", "lines after a flood still come out")
    check(flooded.append(Data("next\n".utf8)) == ["next"], "the buffer is usable after a flood")

    var long = LineBuffer()
    let cut = long.append(Data((String(repeating: "x", count: 50_000) + "\nshort\n").utf8))
    check(cut.count == 2 && cut[0].utf8.count == 4096 && cut[1] == "short", "a very long line is cut to 4096 bytes")
}

let stamp = "2026 10:11:12 "
check(logLineAllowed(stamp + "ds4-server: listening on http://127.0.0.1:8000"), "server line shown")
check(logLineAllowed(stamp + "[x] ds4-server: chat ctx=1..2 gen=3 finish=stop 1.0s"), "server line with a prefix shown")
check(!logLineAllowed(stamp + "ds4-server: bad tool call snippet=\"secret text\""), "snippet line hidden")
check(!logLineAllowed("Sure, here is the secret"), "generated text hidden")
check(!logLineAllowed("ds4-server: no timestamp"), "line without a timestamp hidden")
check(!logLineAllowed("text " + stamp + "ds4-server: x"), "timestamp must start the line")

// ---- Speed ------------------------------------------------------------------

do {
    let decoding = "2026 10:11:12 ds4-server: chat ctx=13..425 gen=412 decoding chunk=25.10 t/s avg=25.31 t/s 16.280s"
    let finished = "2026 10:11:12 ds4-server: chat ctx=13..425 gen=412 finish=stop 17.031s"
    var speed = SpeedReader()
    check(speed.read(decoding) == "Generating: 25.3 tokens/s", "speed while generating")
    check(speed.read(finished) == "Last request: 412 tokens at 25.3 tokens/s", "speed of the finished request")
    var fresh = SpeedReader()
    check(fresh.read(finished) == "Last request: 412 tokens in 17.031 s", "finish line alone")
    check(fresh.read("2026 10:11:12 ds4-server: listening") == nil, "other lines say nothing about speed")
    // Real speed lines are about 100 characters. Longer ones are skipped, so a
    // hostile line can't keep the pattern matcher busy.
    let padded = "2026 10:11:12 ds4-server: chat gen=412" + String(repeating: " ", count: 500) + " finish=stop 17.031s"
    check(fresh.read(padded) == nil, "an over-long line is not parsed for speed")
}

// ---- lsof and the port line -------------------------------------------------

do {
    let files = parseLsof("p12\ncnode\nf5\nn127.0.0.1:50000->127.0.0.1:8000\nTST=ESTABLISHED\nf6\nn*:9\nTST=LISTEN\n")
    check(files.count == 2, "one entry per file")
    check(files.first == OpenFile(pid: 12, command: "node", name: "127.0.0.1:50000->127.0.0.1:8000",
                                  state: "ESTABLISHED", address: ""), "lsof fields parsed")
    let unix = parseLsof("p9\ncpython3\nf4\nd0xabc\nn/h/.s/x.sock\n")
    check(unix.first?.address == "0xabc" && unix.first?.name == "/h/.s/x.sock", "unix socket address parsed")
}

func listener(_ name: String) -> OpenFile {
    OpenFile(pid: 1, command: "ds4-server", name: name, state: "LISTEN")
}
func client(_ pid: Int32, _ command: String, port: Int = 8000, v6: Bool = false) -> OpenFile {
    OpenFile(pid: pid, command: command,
             name: v6 ? "[::1]:5->[::1]:\(port)" : "127.0.0.1:5->127.0.0.1:\(port)", state: "ESTABLISHED")
}
func line(_ tcp: [OpenFile], unix: [OpenFile] = [], relay: String? = nil, serving: Bool = false, port: Int = 8000) -> String {
    portLine(port: port, relaySocket: relay, tcp: tcp, unix: unix, serving: serving)
}

check(line([]) == "Port 8000: no listener", "no listener")
check(line([], serving: true) == "Port 8000: listening (not visible to this user)", "listener owned by another user")
check(line([listener("127.0.0.1:8000")]) == "Port 8000: listening", "loopback listener")
check(line([listener("[::1]:8000")]) == "Port 8000: listening", "IPv6 loopback listener")
check(line([listener("*:8000")]) == "Port 8000: listening on ALL network interfaces", "wildcard listener is called out")
check(line([listener("192.168.1.5:8000")]) == "Port 8000: listening on ALL network interfaces", "LAN listener is called out")
check(line([listener("127.0.0.1:8000"), listener("*:8000")]) == "Port 8000: listening on ALL network interfaces",
      "any exposed listener is called out")
check(line([listener("127.0.0.1:8000"), client(7, "codex")]) == "Port 8000: listening; clients: codex", "direct client")
check(line([listener("[::1]:8000"), client(7, "codex", v6: true)]) == "Port 8000: listening; clients: codex", "IPv6 client")
check(line([listener("127.0.0.1:8000"), client(7, "codex"), client(8, "codex"), client(9, "aider")])
        == "Port 8000: listening; clients: aider, codex", "clients are named once, in order")
check(line([listener("127.0.0.1:8000"), client(7, "2.1.332")]) == "Port 8000: listening; clients: claude",
      "a version number as a process name is Claude Code")
check(line([listener("127.0.0.1:8000"), client(7, "evil\u{1B}[31mname-that-is-much-too-long-to-show")])
        == "Port 8000: listening; clients: evil[31mname-that-is-muc", "process names are cut down to plain short text")
check(line([listener("127.0.0.1:9001")], port: 9001) == "Port 9001: listening", "another port")
check(line([listener("127.0.0.1:8000"), client(7, "codex", port: 18000)]) == "Port 8000: listening",
      "a connection to a port that only ends the same isn't a client")

do {
    let relay = "/h/.s/x.sock"
    let unix = [
        OpenFile(pid: 9, command: "python3", name: relay, state: "", address: "0xabc"),
        OpenFile(pid: 20, command: "claude", name: "->0xabc"),
        OpenFile(pid: 21, command: "other", name: "->0xdef"),
    ]
    let tcp = [listener("127.0.0.1:8000"), client(9, "python3")]
    check(line(tcp, unix: unix, relay: relay) == "Port 8000: listening; clients: (via socket: claude)",
          "relay clients are listed and the relay itself is left out")
    check(line(tcp + [client(7, "codex")], unix: unix, relay: relay)
            == "Port 8000: listening; clients: codex (via socket: claude)", "direct and relay clients together")
    check(line(tcp, unix: unix, relay: nil) == "Port 8000: listening; clients: python3",
          "without a relay socket configured, every client is direct")
    check(line([], unix: unix, relay: relay, serving: true)
            == "Port 8000: listening (not visible to this user); clients: (via socket: claude)",
          "relay clients show even when the listener is hidden")
}

// ---- The example configs --------------------------------------------------------

do {
    let examples = CommandLine.arguments[1] + "/examples"
    let names = ((try? FileManager.default.contentsOfDirectory(atPath: examples)) ?? [])
        .filter { $0.hasSuffix(".json") }.sorted()
    check(names == ["1-direct.json", "2-seatbelt.json", "3-separate-user.json", "4-separate-user-relay.json"],
          "the four example configs exist (found \(names))")
    for name in names {
        do {
            _ = try parseConfig(FileManager.default.contents(atPath: examples + "/" + name) ?? Data(), home: "/h")
        } catch {
            check(false, "examples/\(name) parses: \(error)")
        }
    }
    check((try? String(contentsOfFile: examples + "/1-direct.json", encoding: .utf8)) == starterConfig,
          "examples/1-direct.json is the starter config")
}

print("\(checks) checks, \(failures) failed")
exit(failures == 0 ? 0 : 1)
