import Foundation

/// `ALifeServer add-device <name>`: lets a device use the server, with a
/// token of its own, which it prints once and never again; only its hash is
/// kept, in `device-tokens.json` in the state directory (`ALIFE_STATE_DIR`,
/// or `~/a-life-state`). A running server lets the device in at once.
/// Nothing else of the server starts. See `DeviceTokens`.
enum AddDevice {
    /// The command's name, as it is given to the server.
    static let command = "add-device"

    /// Adds a device called `name` to the device tokens in the state
    /// directory `environment` says, at `now`, and says what became of it:
    /// whether it went well, and what to say about it, with the token.
    static func run(name: String, environment: [String: String], now: Date = Date()) -> (succeeded: Bool, said: String) {
        let file = DeviceTokens.file(in: Players.stateDirectory(in: environment))
        do {
            let token = try DeviceTokens.add(named: name, to: file, now: now)
            return (true, """
                Added the device \(name). Its token, shown only this once:

                \(token)

                Put it in that device: in the a*life app's Settings, under Device token. \
                A running server lets it in straight away. Take it away again with remove-device \(name).
                """)
        } catch {
            return (false, "\(error)\nNothing was changed.")
        }
    }

    /// Runs the command with what came after its name on the command line,
    /// and returns the status to exit with.
    static func main(_ arguments: [String]) -> Int32 {
        guard arguments.count == 1, let name = arguments.first, !name.hasPrefix("-") else {
            FileHandle.standardError.write(Data("Give the new device a name, such as: add-device iphone\n".utf8))
            return 1
        }
        let (succeeded, said) = run(name: name, environment: ProcessInfo.processInfo.environment)
        (succeeded ? FileHandle.standardOutput : FileHandle.standardError).write(Data((said + "\n").utf8))
        return succeeded ? 0 : 1
    }
}

/// `ALifeServer list-devices`: the devices that may use the server, with
/// when each was added and when it last used the server, which the server
/// notes at most once a minute.
enum ListDevices {
    /// The command's name, as it is given to the server.
    static let command = "list-devices"

    /// What the command says about the devices in the state directory
    /// `environment` says, and whether it could read them.
    static func run(environment: [String: String]) -> (succeeded: Bool, said: String) {
        let state = Players.stateDirectory(in: environment)
        let file = DeviceTokens.file(in: state)
        let devices: [DeviceToken]
        do {
            devices = try DeviceTokens.read(file)
        } catch {
            return (false, "\(error)")
        }
        guard !devices.isEmpty else {
            return (true, "There are no devices in \(file.path), so the server refuses every request but /health. Add one with add-device <name>, such as add-device iphone.")
        }
        let lastUsed = DeviceTokens.readLastUsed(DeviceTokens.lastUsedFile(in: state))
        let formatter = ISO8601DateFormatter()
        let width = devices.map(\.name.count).max() ?? 0
        let lines = devices.map { device in
            let name = device.name.padding(toLength: width, withPad: " ", startingAt: 0)
            let used = lastUsed[device.tokenHash].map { "last used \(formatter.string(from: $0))" } ?? "not used yet"
            return "\(name)  added \(formatter.string(from: device.createdAt)), \(used)"
        }
        return (true, lines.joined(separator: "\n"))
    }

    /// Runs the command with what came after its name on the command line,
    /// and returns the status to exit with.
    static func main(_ arguments: [String]) -> Int32 {
        guard arguments.isEmpty else {
            FileHandle.standardError.write(Data("list-devices takes nothing more.\n".utf8))
            return 1
        }
        let (succeeded, said) = run(environment: ProcessInfo.processInfo.environment)
        (succeeded ? FileHandle.standardOutput : FileHandle.standardError).write(Data((said + "\n").utf8))
        return succeeded ? 0 : 1
    }
}

/// `ALifeServer remove-device <name>`: takes a device's token away, as when
/// the device is lost. A running server refuses it from then on, and closes
/// its open event streams within a second.
enum RemoveDevice {
    /// The command's name, as it is given to the server.
    static let command = "remove-device"

    /// Takes the device called `name` away from the device tokens in the
    /// state directory `environment` says, and says what became of it.
    static func run(name: String, environment: [String: String]) -> (succeeded: Bool, said: String) {
        let file = DeviceTokens.file(in: Players.stateDirectory(in: environment))
        do {
            try DeviceTokens.remove(named: name, from: file)
            return (true, "Took the device \(name)'s token away. A running server refuses it from now on, and closes its open streams within a second.")
        } catch {
            return (false, "\(error)\nNothing was changed.")
        }
    }

    /// Runs the command with what came after its name on the command line,
    /// and returns the status to exit with.
    static func main(_ arguments: [String]) -> Int32 {
        guard arguments.count == 1, let name = arguments.first, !name.hasPrefix("-") else {
            FileHandle.standardError.write(Data("Give the name of the device to take away, such as: remove-device iphone\n".utf8))
            return 1
        }
        let (succeeded, said) = run(name: name, environment: ProcessInfo.processInfo.environment)
        (succeeded ? FileHandle.standardOutput : FileHandle.standardError).write(Data((said + "\n").utf8))
        return succeeded ? 0 : 1
    }
}
