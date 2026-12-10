// Turning the server's raw output into lines that are safe to show.
// The output is untrusted: it's only ever treated as text.
import Foundation

/// Collects bytes from the terminal and hands back complete lines, with
/// terminal colour codes and surrounding space removed and blank lines dropped.
struct LineBuffer {
    /// More than this without a newline isn't a log line, so it's thrown away
    /// rather than held in memory.
    private static let limit = 1 << 20

    /// A line is cut to this many bytes. ds4's own lines are far shorter, and
    /// a cap keeps everything that reads a line afterwards cheap.
    private static let lineLimit = 4096

    private var pending = Data()
    private var skipping = false    // inside an over-long line, waiting for its newline

    mutating func append(_ bytes: Data) -> [String] {
        pending.append(bytes)
        var lines: [String] = []
        while let newline = pending.firstIndex(of: UInt8(ascii: "\n")) {
            let raw = pending[pending.startIndex..<newline].prefix(Self.lineLimit)
            pending = Data(pending[pending.index(after: newline)...])
            if skipping {
                skipping = false
                continue
            }
            var line = String(decoding: raw, as: UTF8.self)
                .replacing(#/\u{1B}\[[0-9;]*[A-Za-z]/#, with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            // The terminal echoes a typed Ctrl-C as "^C" in front of whatever
            // is printed next, usually the server's shutdown line.
            if line.hasPrefix("^C") { line = String(line.dropFirst(2)) }
            if !line.isEmpty { lines.append(line) }
        }
        if pending.count > Self.limit {
            pending.removeAll()
            skipping = true
        }
        return lines
    }
}

/// True for ds4-server's own timestamped log lines, minus the two that can
/// quote generated text when a reply fails to parse (they contain "snippet").
/// Used once the server is taking requests, so nothing a model wrote reaches
/// the log window.
func logLineAllowed(_ line: String) -> Bool {
    line.prefixMatch(of: #/\d{4} \d\d:\d\d:\d\d .*ds4-server: /#) != nil && !line.contains("snippet")
}
