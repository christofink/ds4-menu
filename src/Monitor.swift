// What the menu shows beyond start and stop: GPU use, generation speed, who is
// using the port, and the server's recent output. All of it is read-only and
// held in memory only.
import AppKit
import IOKit

/// Whole-Mac GPU figures from the graphics driver, like "Mac GPU 88% · 100 GB in use".
/// These are readable without admin rights. Per-process figures aren't, but
/// with a model loaded ds4 accounts for nearly all of it.
func gpuStatus() -> String? {
    var iterator: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"),
                                       &iterator) == KERN_SUCCESS else { return nil }
    defer { IOObjectRelease(iterator) }
    while case let entry = IOIteratorNext(iterator), entry != 0 {
        defer { IOObjectRelease(entry) }
        guard let statistics = IORegistryEntryCreateCFProperty(
                entry, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any],
              let busy = statistics["Device Utilization %"] as? Int else { continue }
        guard let bytes = statistics["In use system memory"] as? Int64 else { return "Mac GPU \(busy)%" }
        return "Mac GPU \(busy)% · \(bytes / 1_000_000_000) GB in use"
    }
    return nil
}

/// Runs lsof (fixed path, no shell) and returns its output. Gives up after a
/// few seconds so a slow lsof can't pile up. Call it off the main thread.
private func lsofOutput(_ arguments: [String]) -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
    process.arguments = arguments
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return "" }
    DispatchQueue.global().asyncAfter(deadline: .now() + 5) { if process.isRunning { process.terminate() } }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
}

/// One open file of one process, from lsof's -F output.
struct OpenFile: Equatable {
    var pid: Int32
    var command: String
    var name = ""
    var state = ""
    var address = ""    // a socket's kernel address (0x...), from the DEVICE column
}

/// lsof -F prints a "p" line per process, then "c", then an "f" line starting each
/// file, followed by its other fields: "n" (name), "d"/"D" (device, which holds a
/// unix socket's 0x address) and "TST=" (TCP state).
func parseLsof(_ output: String) -> [OpenFile] {
    var files: [OpenFile] = []
    var pid: Int32 = 0
    var command = ""
    for line in output.split(separator: "\n") {
        guard let tag = line.first else { continue }
        let value = String(line.dropFirst())
        switch tag {
        case "p": pid = Int32(value) ?? 0
        case "c": command = value
        case "f": files.append(OpenFile(pid: pid, command: command))
        case "n": if !files.isEmpty { files[files.count - 1].name = value }
        case "d", "D": if value.hasPrefix("0x"), !files.isEmpty { files[files.count - 1].address = value }
        case "T": if value.hasPrefix("ST="), !files.isEmpty { files[files.count - 1].state = String(value.dropFirst(3)) }
        default: break
        }
    }
    return files
}

/// Process names come from other processes, so they are shown as plain text only:
/// printable ASCII, and short.
private func displayName(_ command: String) -> String {
    let name = String(String.UnicodeScalarView(command.unicodeScalars.filter { $0.value >= 0x20 && $0.value < 0x7F }).prefix(24))
    // Claude Code's native install runs its binary straight from a versions folder,
    // so its process name is the version ("2.1.332"). Label only; nothing acts on it.
    return name.range(of: #"^[0-9]+(\.[0-9]+)+$"#, options: .regularExpression) != nil ? "claude" : name
}

private func joinedNames(_ files: [OpenFile]) -> String {
    Set(files.map { displayName($0.command) }).filter { !$0.isEmpty }.sorted().joined(separator: ", ")
}

/// One line about the port and who is using it, like
/// "Port 8000: listening; clients: codex (via socket: claude)".
///
/// `tcp` is what lsof shows for the port and `unix` what it shows for Unix
/// sockets, both limited to what this user may see. A server running as another
/// user can be hidden, so if nothing is listening but the app knows its server
/// is ready (`serving`), the line says so.
///
/// ds4-server has no password, so a listener on anything but this Mac's own
/// loopback address is called out.
func portLine(port: Int, relaySocket: String?, tcp: [OpenFile], unix: [OpenFile], serving: Bool) -> String {
    let listeners = tcp.filter { $0.state == "LISTEN" }
    let exposed = listeners.contains { !$0.name.hasPrefix("127.") && !$0.name.hasPrefix("[::1]") }

    // The relay's own processes hold the socket by its path. A client's end is
    // named "->0xADDR", the kernel address of the relay's end.
    let relayFiles = relaySocket.map { path in unix.filter { $0.name == path } } ?? []
    let relayPIDs = Set(relayFiles.map(\.pid))
    let relayAddresses = Set(relayFiles.map(\.address).filter { !$0.isEmpty })
    let viaRelay = unix.filter {
        !relayPIDs.contains($0.pid) && $0.name.hasPrefix("->") && relayAddresses.contains(String($0.name.dropFirst(2)))
    }
    // A client's end reads "local->127.0.0.1:8000"; the server's end is the other way round.
    let direct = tcp.filter {
        $0.state == "ESTABLISHED" && !relayPIDs.contains($0.pid)
            && ($0.name.hasSuffix("->127.0.0.1:\(port)") || $0.name.hasSuffix("->[::1]:\(port)"))
    }

    guard !listeners.isEmpty || serving else { return "Port \(port): no listener" }
    var line = "Port \(port): listening"
    if exposed {
        line += " on ALL network interfaces"
    } else if listeners.isEmpty {
        line += " (not visible to this user)"
    }
    let directNames = joinedNames(direct)
    let relayNames = joinedNames(viaRelay)
    if !directNames.isEmpty || !relayNames.isEmpty {
        line += "; clients: " + directNames
        if !relayNames.isEmpty { line += (directNames.isEmpty ? "" : " ") + "(via socket: \(relayNames))" }
    }
    return line
}

/// Runs lsof and builds the port line. Blocking, so call it off the main thread.
func portStatus(port: Int, relaySocket: String?, serving: Bool) -> String {
    let tcp = parseLsof(lsofOutput(["-nP", "-w", "+c", "0", "-iTCP:\(port)", "-Ts", "-FpcfnT"]))
    let unix = relaySocket == nil
        ? [] : parseLsof(lsofOutput(["-nP", "-w", "+c", "0", "-U", "-FpcfdDn"]))
    return portLine(port: port, relaySocket: relaySocket, tcp: tcp, unix: unix, serving: serving)
}

/// Picks generation speed out of ds4-server's log lines. These lines carry
/// counts and timings, never prompt or reply text.
struct SpeedReader {
    private var speed: Double?      // of the request in progress

    /// Returns new text for the menu if `line` says something about speed.
    mutating func read(_ line: String) -> String? {
        // Real speed lines are about 100 characters. The patterns below can be
        // made very slow by a long line written for the purpose, so skip those.
        guard line.utf8.count <= 400 else { return nil }
        // "... chat ctx=13..425 gen=412 decoding chunk=25.10 t/s avg=25.31 t/s 16.280s"
        if let match = line.firstMatch(of: #/ decoding chunk=[\d.]+ t/s avg=([\d.]+) t/s/#),
           let average = Double(match.1) {
            speed = average
            return String(format: "Generating: %.1f tokens/s", average)
        }
        // "... chat ctx=13..425 gen=412 finish=stop 17.031s"
        if let match = line.firstMatch(of: #/ gen=(\d+).* finish=\w+.* ([\d.]+)s$/#) {
            defer { speed = nil }
            if let speed {
                return "Last request: \(match.1) tokens at " + String(format: "%.1f tokens/s", speed)
            }
            return "Last request: \(match.1) tokens in \(match.2) s"
        }
        return nil
    }
}

/// A window on the server's recent output. The lines never leave memory.
final class LogWindow {
    /// Shown instead of the log when there are no lines.
    var emptyText = "" { didSet { refresh() } }

    private let limit = 500
    private var lines: [String] = []
    private var window: NSWindow?
    private var textView: NSTextView?

    func clear() {
        lines.removeAll()
        refresh()
    }

    func add(_ line: String) {
        lines.append(String(line.prefix(500)))      // the server's output isn't trusted to be short
        if lines.count > limit { lines.removeFirst(lines.count - limit) }
        refresh()
    }

    func show() {
        if window == nil {
            let scroll = NSTextView.scrollableTextView()
            let text = scroll.documentView as! NSTextView
            text.isEditable = false
            text.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
            text.textContainerInset = NSSize(width: 6, height: 6)
            let created = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 380),
                                   styleMask: [.titled, .closable, .resizable, .miniaturizable],
                                   backing: .buffered, defer: false)
            created.title = "ds4 log"
            created.isReleasedWhenClosed = false
            created.contentView = scroll
            created.center()
            window = created
            textView = text
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        refresh()
    }

    private func refresh() {
        guard let window, window.isVisible, let textView else { return }
        textView.string = lines.isEmpty ? emptyText : lines.joined(separator: "\n")
        textView.scrollToEndOfDocument(nil)
    }
}
