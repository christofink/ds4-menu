// The config file: everything about one Mac's setup lives here, so nothing
// machine-specific is compiled into the app. See the README for each key.
import Foundation

/// One entry in the Model menu.
struct Model: Equatable {
    let name: String
    /// What to run, as a program and its arguments. No shell is involved.
    let command: [String]
    /// What to write to `selectionFile` when this model is chosen.
    let select: String?
    /// The folder the command starts in.
    let cwd: String
}

struct Config: Equatable {
    let models: [Model]
    /// Only used for the port line in the menu. The command decides the real port.
    let port: Int
    /// A line containing this while starting means the server is ready.
    let readyPattern: String
    /// A Unix socket that a wrapper serves in front of the port, if there is one.
    let relaySocket: String?
    /// Where the chosen model is written for a launcher that takes no arguments.
    let selectionFile: String?
    /// Sign in to sudo first, alone in the terminal, and show the password dialog for it.
    let sudoSignIn: Bool
    /// pgrep -f pattern for a server this app didn't start.
    let externalMatch: String
    /// The command that stops such a server.
    let externalStop: [String]
    /// Once ready, show only ds4-server's own log lines, minus those that can carry generated text.
    let logFilter: Bool
}

struct ConfigError: Error, Equatable {
    let message: String
}

struct LoadedConfig {
    let config: Config
    /// The file didn't exist, so the starter config was written in its place.
    let wroteStarter: Bool
}

/// Written on first run. The same text as examples/1-direct.json.
let starterConfig = """
    {
      "port": 8000,
      "models": [
        {
          "name": "GLM 5.3 Flash",
          "cwd": "~/ds4",
          "command": ["~/ds4/ds4-server", "-m", "~/models/GLM-5.3-Flash-Q2.gguf",
                      "--host", "127.0.0.1", "--port", "8000"]
        },
        {
          "name": "Qwen 3.8 Flash Next",
          "cwd": "~/ds4",
          "command": ["~/ds4/ds4-server", "-m", "~/models/Qwen3.8-Flash-Next-Q4.gguf",
                      "--host", "127.0.0.1", "--port", "8000"]
        }
      ]
    }

    """

/// "~" and a leading "~/" become the home folder. Nothing else is expanded.
private func expandTilde(_ text: String, home: String) -> String {
    if text == "~" { return home }
    if text.hasPrefix("~/") { return home + text.dropFirst(1) }
    return text
}

/// The same for one argument of a command, where the path may also come
/// straight after the first "=", as in "DIR=~/ds4" or "--dir=~/ds4".
private func expandArgument(_ text: String, home: String) -> String {
    let expanded = expandTilde(text, home: home)
    guard expanded == text, let equals = text.firstIndex(of: "=") else { return expanded }
    return text[...equals] + expandTilde(String(text[text.index(after: equals)...]), home: home)
}

private let topLevelKeys: Set = [
    "models", "port", "readyPattern", "relaySocket", "selectionFile",
    "sudoSignIn", "externalMatch", "externalStop", "logFilter",
]
private let modelKeys: Set = ["name", "command", "select", "cwd"]

// JSONSerialization gives numbers and true/false the same class, so a Bool is
// told apart by identity.
private func isBool(_ value: Any) -> Bool {
    guard let number = value as? NSNumber else { return false }
    return CFGetTypeID(number) == CFBooleanGetTypeID()
}

/// Control characters have no place in a name, a path or an argument: a line
/// break would split a selection file, and a NUL would cut an argument short.
private func hasControlCharacter(_ string: String) -> Bool {
    string.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F }
}

private func text(_ dictionary: [String: Any], _ key: String, in place: String) throws -> String? {
    guard let value = dictionary[key] else { return nil }
    guard let string = value as? String, !string.isEmpty, !hasControlCharacter(string) else {
        throw ConfigError(message: "\(place)\"\(key)\" must be a non-empty string with no control characters")
    }
    return string
}

private func flag(_ dictionary: [String: Any], _ key: String) throws -> Bool? {
    guard let value = dictionary[key] else { return nil }
    guard isBool(value), let bool = value as? Bool else {
        throw ConfigError(message: "\"\(key)\" must be true or false")
    }
    return bool
}

/// A program and its arguments. The program must be a full path, because
/// nothing here goes through a shell or searches PATH.
private func commandList(_ dictionary: [String: Any], _ key: String, in place: String, home: String) throws -> [String]? {
    guard let value = dictionary[key] else { return nil }
    guard let list = value as? [String], list.count == (value as? [Any])?.count, !list.isEmpty,
          !list.contains(where: hasControlCharacter) else {
        throw ConfigError(message: "\(place)\"\(key)\" must be a non-empty list of strings with no control characters")
    }
    let expanded = list.map { expandArgument($0, home: home) }
    guard expanded[0].hasPrefix("/") else {
        throw ConfigError(message: "\(place)\"\(key)\" must start with an absolute path, not \"\(list[0])\"")
    }
    return expanded
}

func parseConfig(_ data: Data, home: String) throws -> Config {
    guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        throw ConfigError(message: "The config isn't a JSON object")
    }
    if let unknown = root.keys.filter({ !topLevelKeys.contains($0) }).sorted().first {
        throw ConfigError(message: "Unknown key \"\(unknown)\"")
    }

    var port = 8000
    if let value = root["port"] {
        guard !isBool(value), let number = value as? NSNumber, let whole = Int(exactly: number.doubleValue),
              (1...65535).contains(whole) else {
            throw ConfigError(message: "\"port\" must be a number from 1 to 65535")
        }
        port = whole
    }

    let selectionFile = try text(root, "selectionFile", in: "").map { expandTilde($0, home: home) }

    guard let entries = root["models"] as? [[String: Any]], !entries.isEmpty else {
        throw ConfigError(message: "\"models\" must be a list with at least one model")
    }
    var models: [Model] = []
    for (index, entry) in entries.enumerated() {
        let place = "Model \(index + 1): "
        if let unknown = entry.keys.filter({ !modelKeys.contains($0) }).sorted().first {
            throw ConfigError(message: "\(place)unknown key \"\(unknown)\"")
        }
        guard let name = try text(entry, "name", in: place) else {
            throw ConfigError(message: "\(place)\"name\" is missing")
        }
        guard let command = try commandList(entry, "command", in: place, home: home) else {
            throw ConfigError(message: "\(place)\"command\" is missing")
        }
        let select = try text(entry, "select", in: place)
        if models.contains(where: { $0.name == name }) {
            throw ConfigError(message: "Two models are named \"\(name)\"")
        }
        if selectionFile != nil {
            guard let select else {
                throw ConfigError(message: "\(place)\"select\" is needed because \"selectionFile\" is set")
            }
            if models.contains(where: { $0.select == select }) {
                throw ConfigError(message: "Two models have the same \"select\" value \"\(select)\"")
            }
        }
        let cwd = try text(entry, "cwd", in: place).map { expandTilde($0, home: home) } ?? home
        models.append(Model(name: name, command: command, select: select, cwd: cwd))
    }

    return Config(
        models: models,
        port: port,
        readyPattern: try text(root, "readyPattern", in: "") ?? "ds4-server: listening on http://",
        relaySocket: try text(root, "relaySocket", in: "").map { expandTilde($0, home: home) },
        selectionFile: selectionFile,
        sudoSignIn: try flag(root, "sudoSignIn") ?? false,
        externalMatch: try text(root, "externalMatch", in: "") ?? "(^|/)ds4-server( |$)",
        externalStop: try commandList(root, "externalStop", in: "", home: home)
            ?? ["/usr/bin/pkill", "-INT", "-x", "ds4-server"],
        logFilter: try flag(root, "logFilter") ?? true)
}

/// Reads the config. If there's no file yet, writes the starter config there first.
func loadConfig(path: String, home: String) -> Result<LoadedConfig, ConfigError> {
    var wroteStarter = false
    if !FileManager.default.fileExists(atPath: path) {
        do {
            try FileManager.default.createDirectory(
                atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try Data(starterConfig.utf8).write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
            wroteStarter = true
        } catch {
            return .failure(ConfigError(message: "Couldn't write a starter config: \(error.localizedDescription)"))
        }
    }
    // The config is run as a command, with sudoSignIn straight after a sudo
    // sign-in. So it has to be a file only this user can change.
    var info = stat()
    guard stat(path, &info) == 0, let data = FileManager.default.contents(atPath: path) else {
        return .failure(ConfigError(message: "Couldn't read \(path)"))
    }
    guard info.st_uid == getuid(), info.st_mode & 0o022 == 0 else {
        return .failure(ConfigError(message: "The config must be your own file and not writable by others (chmod 600 \(path))"))
    }
    do {
        return .success(LoadedConfig(config: try parseConfig(data, home: home), wroteStarter: wroteStarter))
    } catch let error as ConfigError {
        return .failure(error)
    } catch {
        return .failure(ConfigError(message: error.localizedDescription))
    }
}

/// "--config <path>" on the command line wins, so a setup can be tried without
/// touching the real config.
func defaultConfigPath(home: String, arguments: [String]) -> String {
    if let flag = arguments.firstIndex(of: "--config"), flag + 1 < arguments.count {
        return expandTilde(arguments[flag + 1], home: home)
    }
    return home + "/.config/ds4-menu/config.json"
}

/// The first line of the selection file as written, or nil if it can't be read.
///
/// The file can sit in a folder other accounts use, so it's only read if it's
/// an ordinary file (not a link, pipe or device), and only its first 4096 bytes.
func storedSelection(at path: String) -> String? {
    let fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
    guard fd >= 0 else { return nil }
    defer { close(fd) }
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
    var bytes = [UInt8](repeating: 0, count: 4096)
    let count = read(fd, &bytes, bytes.count)
    guard count >= 0 else { return nil }
    return String(decoding: bytes[..<count], as: UTF8.self)
        .split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init)
}

/// The model `stored` refers to: a `select` value when a selection file is in
/// use, otherwise a model name. Anything missing or unknown means the first model.
func selectedModel(in config: Config, stored: String?) -> Model {
    let match = config.selectionFile != nil
        ? config.models.first { $0.select == stored }
        : config.models.first { $0.name == stored }
    return match ?? config.models[0]
}

/// Writes the model's `select` value atomically (a new temp file, then rename),
/// readable by other users so a launcher under another account can see it.
/// Returns what went wrong, or nil.
///
/// The temp file gets a fresh name and is created with "must not exist, don't
/// follow links", so if another account can write to the folder it still can't
/// aim this write at a different file.
func writeSelection(_ model: Model, to path: String) -> String? {
    let temp = path + ".tmp." + UUID().uuidString
    func failure(_ code: Int32) -> String {
        "Couldn't save the model choice: \(String(cString: strerror(code)))"
    }
    let fd = open(temp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o644)
    guard fd >= 0 else { return failure(errno) }
    let bytes = Array(((model.select ?? model.name) + "\n").utf8)
    // fchmod, because the mode given to open() is cut down by the umask.
    guard fchmod(fd, 0o644) == 0, write(fd, bytes, bytes.count) == bytes.count else {
        let code = errno
        close(fd)
        unlink(temp)
        return failure(code)
    }
    close(fd)
    guard rename(temp, path) == 0 else {
        let code = errno
        unlink(temp)
        return failure(code)
    }
    return nil
}

/// True if `path` is a Unix socket. A relay's socket has to be the real thing:
/// an ordinary file left at that path doesn't mean a server is behind it.
func isSocket(_ path: String) -> Bool {
    var info = stat()
    return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFSOCK
}

/// Why this model's command can't be started, or nil. Checked before opening a
/// terminal so the menu can say something plainer than a failed exec.
func startProblem(for model: Model) -> String? {
    var isFolder: ObjCBool = false
    let program = model.command[0]
    guard FileManager.default.fileExists(atPath: program, isDirectory: &isFolder), !isFolder.boolValue,
          FileManager.default.isExecutableFile(atPath: program) else {
        return "Can't run \(program)"
    }
    guard FileManager.default.fileExists(atPath: model.cwd, isDirectory: &isFolder), isFolder.boolValue else {
        return "The folder \(model.cwd) doesn't exist"
    }
    return nil
}

/// The config is only re-read while nothing is running, so a server keeps the
/// settings it was started with (its Stop included) however the file changes.
func configReloadAllowed(stopped: Bool, hasTerminal: Bool) -> Bool {
    stopped && !hasTerminal
}
