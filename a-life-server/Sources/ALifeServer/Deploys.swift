import ALifeAPI
import Foundation

/// Deploying the server from the app, through a folder it shares with the
/// machine it runs on (`ALIFE_DEPLOY_DIR`). The server never deploys itself:
/// it can't, in its container, and mustn't, since the characters run
/// commands there. It only leaves a request in the folder, which a systemd
/// path unit on the machine watches for, and reads what the machine writes
/// back: the state of the last deploy in `status`, and its log in
/// `deploy.log`. The machine writes both, so they outlast the server going
/// down as it is built again. See Updating in the README.
actor Deploys {
    /// The file the server leaves for the machine, with when it was asked for.
    static let requestFile = "request"
    /// How the last deploy went, as the machine writes it, a `key=value` a line.
    static let statusFile = "status"
    /// What the last deploy printed, as the machine writes it.
    static let logFile = "deploy.log"
    /// How many of the log's last lines go with the status.
    static let logLines = 40

    /// Why a deploy can't be asked for right now.
    enum Refusal: Error, CustomStringConvertible {
        /// This server can't be deployed from the app.
        case unavailable(String)
        /// One has been asked for, or is running, already.
        case underWay(String)

        var description: String {
            switch self {
            case .unavailable(let reason), .underWay(let reason): reason
            }
        }
    }

    /// The shared folder, as the server sees it, or `nil` if it has none.
    nonisolated let directory: URL?
    /// The commit the running server was built from, if its image says.
    nonisolated let builtFrom: String?
    private let now: @Sendable () -> Date

    init(directory: URL?, builtFrom: String?, now: @escaping @Sendable () -> Date = { Date() }) {
        self.directory = directory
        self.builtFrom = builtFrom.flatMap { $0.isEmpty ? nil : $0 }
        self.now = now
    }

    /// From the environment: the folder in `ALIFE_DEPLOY_DIR`, and the commit
    /// in `ALIFE_COMMIT`, which `pull-and-build.sh` bakes into the image.
    static func fromEnvironment(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> Deploys {
        let directory = environment["ALIFE_DEPLOY_DIR"].flatMap {
            $0.isEmpty ? nil : URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true)
        }
        return Deploys(directory: directory, builtFrom: environment["ALIFE_COMMIT"])
    }

    /// Whether it can be deployed from the app, any request still waiting,
    /// and how the last deploy went.
    func status() -> DeployStatus {
        guard let directory else {
            return DeployStatus(
                isAvailable: false,
                unavailableReason: "This server isn't set up to be deployed from the app. See Updating in a-life-server/README.md.",
                builtFrom: builtFrom
            )
        }
        var status = DeployStatus(isAvailable: true, builtFrom: builtFrom)
        if let problem = Self.problem(with: directory) {
            status.isAvailable = false
            status.unavailableReason = problem
        }
        status.requestedAt = requestedAt(in: directory)
        status.last = Self.lastRun(in: directory)
        return status
    }

    /// Asks the machine for a deploy of the latest `main`, by leaving the
    /// request file with nothing in it but when. Refused while it isn't
    /// available, or one is waiting or running already.
    func request() throws -> DeployStatus {
        let current = status()
        guard let directory, current.isAvailable else {
            throw Refusal.unavailable(current.unavailableReason ?? "This server can't be deployed from the app.")
        }
        // One that has waited or run for so long it has surely stopped
        // doesn't count (see `DeployStatus.isUnderWay`).
        let time = now()
        if current.isWaitingForTheMachine(at: time) {
            throw Refusal.underWay("A deploy has been asked for already, and the server's machine hasn't started it yet.")
        }
        if current.isRunning(at: time) {
            throw Refusal.underWay("A deploy is running already. Wait for it to finish.")
        }
        let file = directory.appendingPathComponent(Self.requestFile)
        do {
            try Data("requested=\(Int(time.timeIntervalSince1970))\n".utf8).write(to: file, options: .atomic)
        } catch {
            throw Refusal.unavailable("Couldn't ask for a deploy in \(directory.path): \(error.localizedDescription)")
        }
        return status()
    }

    /// What keeps the server from asking for deploys in `directory`, if
    /// anything.
    static func problem(with directory: URL) -> String? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return "There's no folder at \(directory.path) for asking the server's machine to deploy. See Updating in a-life-server/README.md."
        }
        guard FileManager.default.isWritableFile(atPath: directory.path) else {
            return "The server can't write in \(directory.path), the folder it shares with its machine. See Updating in a-life-server/README.md for who should own it."
        }
        return nil
    }

    /// When the request waiting in `directory` was made, if one is: as it
    /// says, or else when the file was written.
    private func requestedAt(in directory: URL) -> Date? {
        let file = directory.appendingPathComponent(Self.requestFile)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        if let seconds = Self.fields(text)["requested"].flatMap(Double.init) {
            return Date(timeIntervalSince1970: seconds)
        }
        let modified = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
        return modified ?? now()
    }

    /// The last deploy, as the status file in `directory` says, with the last
    /// lines of its log, or `nil` if the machine has written none.
    static func lastRun(in directory: URL) -> DeployRun? {
        guard let text = try? String(contentsOf: directory.appendingPathComponent(statusFile), encoding: .utf8) else { return nil }
        return run(from: text, log: logTail(of: directory.appendingPathComponent(logFile)))
    }

    /// A deploy from the status file's `text`, as `pull-and-build.sh` writes
    /// it: `state`, `started` and `finished` (seconds since 1970), `commit`,
    /// `exit_code` and `message`, a `key=value` a line. What it doesn't know
    /// is skipped.
    static func run(from text: String, log: [String] = []) -> DeployRun {
        let fields = fields(text)
        return DeployRun(
            state: fields["state"].flatMap(DeployRun.State.init(rawValue:)) ?? .unknown,
            startedAt: fields["started"].flatMap(Double.init).map(Date.init(timeIntervalSince1970:)),
            finishedAt: fields["finished"].flatMap(Double.init).map(Date.init(timeIntervalSince1970:)),
            commit: fields["commit"],
            exitCode: fields["exit_code"].flatMap { Int($0) },
            message: fields["message"],
            log: log
        )
    }

    /// The `key=value` lines of `text`, without the empty values.
    private static func fields(_ text: String) -> [String: String] {
        var fields: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            guard let equals = line.firstIndex(of: "=") else { continue }
            let key = line[..<equals].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            if !key.isEmpty, !value.isEmpty { fields[key] = value }
        }
        return fields
    }

    /// The last `logLines` lines of the log at `file`, read from its end, so
    /// a long build's log isn't read whole. A line overwritten as it went,
    /// with carriage returns, is what it ended as.
    static func logTail(of file: URL, lines count: Int = logLines) -> [String] {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return [] }
        defer { try? handle.close() }
        let window: UInt64 = 64 * 1024
        guard let size = try? handle.seekToEnd() else { return [] }
        let start = size > window ? size - window : 0
        guard (try? handle.seek(toOffset: start)) != nil, let data = try? handle.readToEnd() else { return [] }
        var lines = String(decoding: data, as: UTF8.self).components(separatedBy: "\n")
        if start > 0, !lines.isEmpty { lines.removeFirst() } // cut off partway
        lines = lines.map { line in
            line.split(separator: "\r", omittingEmptySubsequences: true).last.map(String.init) ?? ""
        }
        while lines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeLast() }
        return Array(lines.suffix(count))
    }
}
