import Vapor
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// A device that may use the server: a phone, a tablet, a Mac or a Light
/// Phone, each with a token of its own, so that losing one means taking its
/// token away rather than changing it everywhere. Only the token's SHA-256
/// hash is kept; the token itself is shown once, when it is made.
struct DeviceToken: Codable, Equatable, Sendable {
    /// The name it was added with, such as `iphone` or `light-phone`.
    var name: String
    /// The SHA-256 hash of its token, in lowercase hex.
    var tokenHash: String
    var createdAt: Date

    enum CodingKeys: String, CodingKey {
        case name
        case tokenHash = "token_sha256"
        case createdAt = "created_at"
    }
}

/// The device tokens, kept in `device-tokens.json` in the server's state
/// directory, which only the `add-device` and `remove-device` commands
/// write; the running server reads it, and notices when it changes. When
/// each device last used the server is in `device-tokens-last-used.json`
/// next to it, which only the server writes. Both are readable by their
/// owner only (mode 600).
///
/// ```json
/// {
///   "devices" : [
///     {
///       "created_at" : 1763820000,
///       "name" : "iphone",
///       "token_sha256" : "9f86…"
///     }
///   ]
/// }
/// ```
///
/// Times are in seconds since 1970. (`devices.json`, next to it, is the
/// devices registered for push notifications, which is something else.)
enum DeviceTokens {
    /// The text a front end is told when its token is missing or wrong.
    static let reason = "This server needs a device token. Run add-device on the server and put the token in Settings. See Device tokens in a-life-server/README.md."

    /// The file the device tokens are kept in, in the state directory `state`.
    static func file(in state: URL) -> URL {
        state.appendingPathComponent("device-tokens.json")
    }

    /// The file that says when each device last used the server, in the
    /// state directory `state`.
    static func lastUsedFile(in state: URL) -> URL {
        state.appendingPathComponent("device-tokens-last-used.json")
    }

    /// What `device-tokens.json` holds.
    private struct Saved: Codable {
        var devices: [DeviceToken]
    }

    // MARK: Tokens

    /// A new token: 32 random bytes, in lowercase hex.
    static func makeToken() -> String {
        var generator = SystemRandomNumberGenerator()
        return hex((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
    }

    /// The SHA-256 hash of `token`.
    static func hash(_ token: String) -> [UInt8] {
        Array(SHA256.hash(data: Data(token.utf8)))
    }

    /// `bytes` in lowercase hex.
    static func hex(_ bytes: [UInt8]) -> String {
        let digits = Array("0123456789abcdef")
        var text = ""
        text.reserveCapacity(bytes.count * 2)
        for byte in bytes {
            text.append(digits[Int(byte >> 4)])
            text.append(digits[Int(byte & 0x0f)])
        }
        return text
    }

    /// The bytes `text` stands for in hex, or `nil` if it isn't hex.
    static func bytes(hex text: String) -> [UInt8]? {
        let characters = Array(text)
        guard characters.count.isMultiple(of: 2) else { return nil }
        var bytes: [UInt8] = []
        for index in stride(from: 0, to: characters.count, by: 2) {
            guard let byte = UInt8(String(characters[index...index + 1]), radix: 16) else { return nil }
            bytes.append(byte)
        }
        return bytes
    }

    /// Whether `given` is `expected`. It takes as long whatever the two have
    /// in common, so the time it takes gives nothing away.
    static func matches(_ given: [UInt8], _ expected: [UInt8]) -> Bool {
        var difference = given.count ^ expected.count
        for index in expected.indices {
            let byte = given.isEmpty ? 0 : given[index % given.count]
            difference |= Int(byte ^ expected[index])
        }
        return difference == 0
    }

    // MARK: Names

    /// Whether `name` will do as a device's name: letters, digits, `-`, `_`
    /// and `.`, starting with a letter or a digit, and at most 64 of them,
    /// so it is easy to type in a shell.
    static func isName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, name.unicodeScalars.count <= 64 else { return false }
        let lower: ClosedRange<Unicode.Scalar> = "a"..."z"
        let upper: ClosedRange<Unicode.Scalar> = "A"..."Z"
        let digits: ClosedRange<Unicode.Scalar> = "0"..."9"
        func isPlain(_ scalar: Unicode.Scalar) -> Bool {
            lower.contains(scalar) || upper.contains(scalar) || digits.contains(scalar)
        }
        return isPlain(first) && name.unicodeScalars.allSatisfy { isPlain($0) || "-_.".unicodeScalars.contains($0) }
    }

    // MARK: The file

    /// The device tokens `data` holds, `[]` with no data, as when there's no
    /// file yet. Throws if it isn't what `add-device` writes.
    static func devices(in data: Data?, file: URL) throws -> [DeviceToken] {
        guard let data else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let devices: [DeviceToken]
        do {
            devices = try decoder.decode(Saved.self, from: data).devices
        } catch {
            throw ConfigurationError("Couldn't read the device tokens in \(file.path): \(error)")
        }
        for device in devices where bytes(hex: device.tokenHash)?.count != 32 {
            throw ConfigurationError("The device token \(device.name) in \(file.path) has no proper SHA-256 hash. Take it away with remove-device \(device.name), and add it again.")
        }
        return devices
    }

    /// The device tokens in `file`, `[]` if it isn't there yet.
    static func read(_ file: URL) throws -> [DeviceToken] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return try devices(in: Data(contentsOf: file), file: file)
    }

    /// Writes `devices` to `file`, readable by its owner only.
    static func write(_ devices: [DeviceToken], to file: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try writePrivately(encoder.encode(Saved(devices: devices)), to: file)
    }

    /// Adds a device called `name` to `file`, at `now`, and returns its
    /// token, which isn't kept anywhere. Throws if the name won't do, or
    /// another device has it.
    static func add(named name: String, to file: URL, now: Date = Date()) throws -> String {
        guard isName(name) else {
            throw ConfigurationError("\"\(name)\" won't do as a device's name: use letters, digits, - _ and . only, such as iphone or light-phone, at most 64 of them.")
        }
        var devices = try read(file)
        guard !devices.contains(where: { $0.name == name }) else {
            throw ConfigurationError("There's a device called \(name) already. Choose another name, or take that one away first with remove-device \(name).")
        }
        let token = makeToken()
        devices.append(DeviceToken(name: name, tokenHash: hex(hash(token)), createdAt: now))
        try write(devices, to: file)
        return token
    }

    /// Takes the device called `name` away from `file`, and returns it.
    /// Throws if there's no such device.
    @discardableResult
    static func remove(named name: String, from file: URL) throws -> DeviceToken {
        var devices = try read(file)
        guard let index = devices.firstIndex(where: { $0.name == name }) else {
            let names = devices.map(\.name)
            throw ConfigurationError("There's no device called \(name). \(names.isEmpty ? "There are no devices." : "The devices are: \(names.joined(separator: ", ")).")")
        }
        let device = devices.remove(at: index)
        try write(devices, to: file)
        return device
    }

    /// When each device last used the server, by its token's hash, as
    /// `lastUsedFile` says; empty if it isn't there or can't be read.
    static func readLastUsed(_ file: URL) -> [String: Date] {
        guard let data = try? Data(contentsOf: file) else { return [:] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return (try? decoder.decode([String: Date].self, from: data)) ?? [:]
    }

    /// Writes when each device last used the server to `file`.
    static func writeLastUsed(_ lastUsed: [String: Date], to file: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try writePrivately(encoder.encode(lastUsed), to: file)
    }

    /// Writes `data` to `file` in one go, so a reader sees all of it or none
    /// of it, readable and writable by its owner only (mode 600), even if
    /// the file was there before with other permissions.
    static func writePrivately(_ data: Data, to file: URL) throws {
        let directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let temporary = directory.appendingPathComponent(".\(file.lastPathComponent).\(UUID().uuidString)")
        // Made empty and private first, so what goes in it never shows.
        guard FileManager.default.createFile(atPath: temporary.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw ConfigurationError("Couldn't write \(file.path)")
        }
        do {
            let handle = try FileHandle(forWritingTo: temporary)
            try handle.write(contentsOf: data)
            try handle.close()
            guard rename(temporary.path, file.path) == 0 else {
                throw ConfigurationError("Couldn't write \(file.path): \(String(cString: strerror(errno)))")
            }
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
    }

    // MARK: ALIFE_TOKEN

    /// Throws, with how to move to device tokens, if `ALIFE_TOKEN`, the one
    /// shared token the server used to have, is still set: the server won't
    /// start with it, so it isn't left in place thinking it still keeps
    /// anyone out.
    static func refuseRetiredToken(in environment: [String: String] = ProcessInfo.processInfo.environment) throws {
        guard let token = environment["ALIFE_TOKEN"], !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        throw ConfigurationError(
            """
            ALIFE_TOKEN is set, but the server doesn't use it any more: each device has a token of its own now. To move to device tokens:
              1. Add each device that uses the server, with ALifeServer add-device <name>, such as add-device iphone. \
            (In Docker: docker compose run --rm a-life add-device iphone.) Each prints its token, once.
              2. Put each token in its device: in the a*life app's Settings, under Device token.
              3. Take ALIFE_TOKEN out of .env, /home/alife/a-life.env or your shell, and start the server again.
            See Device tokens in a-life-server/README.md.
            """
        )
    }
}

/// Who the running server lets in: the devices in `device-tokens.json`. It
/// reads the file again whenever it is asked about a token and every second
/// besides, so a device added with `add-device` can use the server at once,
/// and one taken away with `remove-device` is refused at once and its open
/// event streams end within a second. It keeps when each device last used
/// the server, at most once a minute each.
actor DeviceTokenGate {
    /// How often a device's last use is written down, at most.
    static let recordEvery: TimeInterval = 60

    /// A device and its token's hash, as bytes.
    private struct Known {
        let device: DeviceToken
        let hash: [UInt8]
    }

    let file: URL
    let lastUsedFile: URL
    private let logger: Logger
    private var known: [Known] = []
    /// The file as it was last read, to tell when it changes.
    private var lastRead: Data?
    private var lastUsed: [String: Date]
    /// What ends each open event stream, by the token's hash of the device
    /// that opened it.
    private var revocations: [String: [UUID: AsyncStream<Void>.Continuation]] = [:]
    private var watching: Task<Void, Never>?

    /// Reads the device tokens in the state directory `state`. Throws if
    /// the file is there but can't be read, so the server doesn't start
    /// without knowing who it lets in.
    init(state: URL, logger: Logger = Logger(label: "a-life.device-tokens")) throws {
        file = DeviceTokens.file(in: state)
        lastUsedFile = DeviceTokens.lastUsedFile(in: state)
        self.logger = logger
        var data: Data?
        if FileManager.default.fileExists(atPath: file.path) {
            data = try Data(contentsOf: file)
        }
        known = try DeviceTokens.devices(in: data, file: file).map(Self.makeKnown)
        lastRead = data
        lastUsed = DeviceTokens.readLastUsed(lastUsedFile)
    }

    private static func makeKnown(_ device: DeviceToken) -> Known {
        Known(device: device, hash: DeviceTokens.bytes(hex: device.tokenHash) ?? [])
    }

    /// The devices it lets in, in the order they were added.
    var devices: [DeviceToken] { known.map(\.device) }

    /// The device `token` belongs to, if it is let in, and notes that it
    /// used the server at `now`.
    func device(for token: String, at now: Date = Date()) -> DeviceToken? {
        reload()
        let given = DeviceTokens.hash(token)
        var found: DeviceToken?
        // Every one is compared, the whole way, whichever matches.
        for candidate in known where DeviceTokens.matches(given, candidate.hash) {
            found = candidate.device
        }
        guard let found else { return nil }
        recordUse(of: found, at: now)
        return found
    }

    /// Reads the file again if it has changed, and ends the open event
    /// streams of the devices that are no longer in it. A file that can't
    /// be read lets nobody in until it is fixed.
    func reload() {
        let data = try? Data(contentsOf: file)
        guard data != lastRead else { return }
        lastRead = data
        let before = known
        do {
            known = try DeviceTokens.devices(in: data, file: file).map(Self.makeKnown)
        } catch {
            logger.error("\(error) Until it is fixed, every request is refused.")
            known = []
        }
        let now = Set(known.map(\.device.tokenHash))
        let then = Set(before.map(\.device.tokenHash))
        for device in known.map(\.device) where !then.contains(device.tokenHash) {
            logger.notice("The device \(device.name) can use the server now")
        }
        for device in before.map(\.device) where !now.contains(device.tokenHash) {
            logger.notice("The device \(device.name)'s token was taken away: it is refused from now on, and its open streams are closed")
            for continuation in (revocations.removeValue(forKey: device.tokenHash) ?? [:]).values {
                continuation.finish()
            }
        }
    }

    /// Reads the file again every `interval`, so the streams of a device
    /// that is taken away end even while it asks for nothing new.
    func watch(every interval: Duration) {
        watching?.cancel()
        watching = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                await self?.reload()
            }
        }
    }

    /// A stream that ends when `device` is taken away, or the server stops:
    /// an event stream it opened ends with it.
    func revocation(of device: DeviceToken) -> AsyncStream<Void> {
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        let hash = device.tokenHash
        guard known.contains(where: { $0.device.tokenHash == hash }) else {
            continuation.finish()
            return stream
        }
        let id = UUID()
        revocations[hash, default: [:]][id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.forget(id, of: hash) }
        }
        return stream
    }

    private func forget(_ id: UUID, of hash: String) {
        revocations[hash]?[id] = nil
        if revocations[hash]?.isEmpty == true { revocations[hash] = nil }
    }

    /// Stops reading the file, and ends the open streams.
    func stop() {
        watching?.cancel()
        watching = nil
        for continuation in revocations.values.flatMap(\.values) {
            continuation.finish()
        }
        revocations = [:]
    }

    /// Notes that `device` used the server at `now`, unless it did less than
    /// a minute before, and forgets the devices that are gone.
    private func recordUse(of device: DeviceToken, at now: Date) {
        if let last = lastUsed[device.tokenHash], now.timeIntervalSince(last) < Self.recordEvery { return }
        let current = Set(known.map(\.device.tokenHash))
        lastUsed = lastUsed.filter { current.contains($0.key) }
        lastUsed[device.tokenHash] = now
        do {
            try DeviceTokens.writeLastUsed(lastUsed, to: lastUsedFile)
        } catch {
            logger.warning("Couldn't note when \(device.name) last used the server: \(error)")
        }
    }
}

/// The device that made a request, once `DeviceTokenMiddleware` has let it in.
struct AuthenticatedDevice: StorageKey {
    typealias Value = DeviceToken
}

/// Lets a request through only if it carries a device token the server
/// knows, as `Authorization: Bearer <token>`. Anything else is answered with
/// `401` and `WWW-Authenticate: Bearer`.
struct DeviceTokenMiddleware: AsyncMiddleware {
    let gate: DeviceTokenGate

    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        guard let given = request.headers.bearerAuthorization?.token, let device = await gate.device(for: given) else {
            var headers = HTTPHeaders()
            headers.replaceOrAdd(name: .wwwAuthenticate, value: "Bearer")
            throw Abort(.unauthorized, headers: headers, reason: DeviceTokens.reason)
        }
        request.storage[AuthenticatedDevice.self] = device
        return try await next.respond(to: request)
    }
}
