import ALifeAPI
import Vapor

extension SessionState: @retroactive Content {}
extension Lot: @retroactive Content {}
extension Usage: @retroactive Content {}
extension ModelOption: @retroactive Content {}
extension DeviceRegistration: @retroactive Content {}
extension InitialState: @retroactive Content {}
extension Upload: @retroactive Content {}
extension SentMessage: @retroactive Content {}
extension AgentSummary: @retroactive Content {}
extension AgentConfiguration: @retroactive Content {}
extension Blueprint: @retroactive Content {}
extension Avatar: @retroactive Content {}
extension DeployStatus: @retroactive Content {}

/// What `GET /health` says: that the server is up, and that its routes need a
/// device token, which they always do; `token_required` is kept for the front
/// ends that read it.
struct Health: Content {
    var status: String
    var tokenRequired: Bool

    enum CodingKeys: String, CodingKey {
        case status
        case tokenRequired = "token_required"
    }
}

func routes(
    _ app: Application,
    team: Team,
    lot: LotHub,
    usage: UsageHub = UsageHub(file: nil),
    models: ModelCatalog = ModelCatalog(),
    avatars: AvatarChoices = AvatarChoices(file: nil),
    voice: URL? = nil,
    push: PushNotifier = PushNotifier(registry: DeviceRegistry(file: nil), sender: nil, topic: nil),
    uploads: UploadStore? = nil,
    deviceTokens: DeviceTokenGate? = nil,
    deploys: Deploys = Deploys(directory: nil, builtFrom: nil)
) {
    /// The session a request names in its path.
    @Sendable func session(_ request: Request) async throws -> HostedSession {
        guard let id = request.parameters.get("session"), let session = await team.session(id) else {
            throw Abort(.notFound, reason: "No such session")
        }
        return session
    }

    /// What ends an event stream the device that made `request` opened,
    /// once its token is taken away.
    @Sendable func revocation(of request: Request) async -> AsyncStream<Void>? {
        guard let deviceTokens, let device = request.storage[AuthenticatedDevice.self] else { return nil }
        return await deviceTokens.revocation(of: device)
    }

    // Open to everyone, so a front end can tell a wrong address from a
    // wrong device token.
    app.get("health") { _ in
        Health(status: "ok", tokenRequired: true)
    }

    // Everything else is for the devices with a token. Only the tests,
    // which start the server themselves, may leave the tokens out.
    let api: any RoutesBuilder
    if let deviceTokens {
        api = app.grouped(DeviceTokenMiddleware(gate: deviceTokens))
    } else {
        api = app
    }

    // Everything as it is right now: every session, the lot and the usage.
    // Front ends take it on in one go when they launch or reconnect, then
    // follow each session's events from the `last_seq` it gives.
    api.get("v1", "init") { _ -> InitialState in
        var states: [SessionState] = []
        for session in await team.sessions {
            states.append(await session.hub.state)
        }
        return InitialState(sessions: states, lot: await lot.lot, usage: await usage.usage)
    }

    // Who is on the lot, in brief: each character's id, name, colour, what it
    // is for, what it is doing, and how many requests wait and helpers are
    // out, without any conversation, so it is small and quick for Siri and
    // widgets to ask. In the same order as `GET /v1/sessions`.
    api.get("v1", "agents") { _ -> [AgentSummary] in
        var summaries: [AgentSummary] = []
        for session in await team.sessions {
            summaries.append(AgentSummary(await session.hub.state))
        }
        return summaries
    }

    // How one character is set up, as it is run: what it is told, its
    // helper, where it works, and its tools once its session has started.
    api.get("v1", "agents", ":session", "configuration") { request -> AgentConfiguration in
        let hosted = try await session(request)
        return await hosted.backend.configuration(origin: await team.origin(of: hosted.id))
    }

    let all = api.grouped("v1", "sessions")

    // Every session as it is right now, one per character. Front ends read
    // this to learn who is on the lot, then follow each session's events.
    all.get { _ -> [SessionState] in
        var states: [SessionState] = []
        for session in await team.sessions {
            states.append(await session.hub.state)
        }
        return states
    }

    // Server-sent events: who is on the lot now, as a roster, then again each
    // time an agent joins or leaves, such as when the Team Lead adds one.
    // A front end that sees it differ from the sessions it follows takes on
    // everything again with `GET /v1/init`.
    all.get("events") { request -> Response in
        eventStream(await team.subscribe(), until: await revocation(of: request)) { roster in
            try serverSentEvent(id: roster.revision, type: "roster", data: roster)
        }
    }

    let one = all.grouped(":session")

    // One session as it is right now. Handy with curl.
    one.get { request in
        try await session(request).hub.state
    }

    // Server-sent events: what the client missed, then live events.
    //   ?after=<seq>              the last sequence number the client has seen
    //   ?conversation=<id>        the conversation that number belongs to
    one.get("events") { request -> Response in
        let hub = try await session(request).hub
        let after = (try? request.query.get(Int.self, at: "after")) ?? 0
        let conversationID = try? request.query.get(String.self, at: "conversation")
        let events = await hub.subscribe(conversationID: conversationID, after: after)
        return eventStream(events, until: await revocation(of: request)) { envelope in
            try serverSentEvent(id: envelope.seq, type: envelope.event.type, data: envelope)
        }
    }

    // Something said to the character, with the files uploaded for it, if
    // any; with files, the text may be empty.
    // `id` is one the sender chose, and `via` how it got here. A message
    // with an `id` the conversation has already is not said again, and is
    // answered as the first time. Answers with the message's id and the
    // conversation's.
    one.post("messages") { request -> Response in
        let hosted = try await session(request)
        let body = try request.content.decode(SendMessageRequest.self)
        let text = body.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !body.attachments.isEmpty else { throw Abort(.badRequest, reason: "The message is empty") }
        var attachments: [UploadStore.Stored] = []
        for id in body.attachments {
            guard let found = await uploads?.find(id, of: hosted.id) else {
                throw Abort(.badRequest, reason: "There's no upload \(id) in this conversation. Upload it again.")
            }
            attachments.append(found)
        }
        let sent = try await hosted.backend.handleMessage(text, attachments: attachments, id: body.id, via: body.via)
        let response = Response(status: .accepted)
        try response.content.encode(sent)
        return response
    }

    // A file for the character, to go with a message: the file itself is the
    // body, streamed to disk as it comes in, and refused once it passes
    // `Upload.maxSize`.
    //   ?filename=<name>          its name (or a Content-Disposition's filename)
    //   Content-Type              what kind of file it is
    // Kept for as long as the conversation lasts, and answered with what was
    // kept. It isn't in the conversation until a message names it.
    one.on(.POST, "uploads", body: .stream) { request -> Upload in
        let hosted = try await session(request)
        guard let uploads else {
            throw Abort(.notFound, reason: "This server doesn't keep files.")
        }
        let filename = (try? request.query.get(String.self, at: "filename"))
            ?? request.headers.contentDisposition?.filename
            ?? "upload"
        if let length = request.headers.first(name: .contentLength).flatMap(Int.init), Upload.isTooBig(length) {
            throw Abort(.payloadTooLarge, reason: Upload.tooBig(filename, size: length))
        }
        var contentType = request.headers.contentType.map { "\($0.type)/\($0.subType)" } ?? ""
        if contentType.isEmpty || contentType == "application/octet-stream" {
            contentType = UploadStore.contentType(of: filename)
        }
        let reservation = try await uploads.reserve(filename: filename, contentType: contentType, for: hosted.id)
        do {
            let size = try await receive(request.body, into: reservation.file, named: filename)
            return try await uploads.keep(reservation, size: size)
        } catch {
            await uploads.discard(reservation)
            throw error
        }
    }

    // A file handed over in the session's conversation, by you or the
    // character, for as long as the conversation lasts.
    one.get("uploads", ":upload") { request -> Response in
        let hosted = try await session(request)
        guard let id = request.parameters.get("upload"), let found = await uploads?.find(id, of: hosted.id) else {
            throw Abort(.notFound, reason: "No such file in this conversation")
        }
        let parts = found.upload.contentType.split(separator: "/", maxSplits: 1).map(String.init)
        let mediaType = parts.count == 2 ? HTTPMediaType(type: parts[0], subType: parts[1]) : nil
        return try await request.fileio.asyncStreamFile(at: found.file.path, mediaType: mediaType)
    }

    one.post("interrupt") { request -> HTTPStatus in
        try await session(request).backend.interrupt()
        return .accepted
    }

    one.post("approvals", ":approval") { request -> HTTPStatus in
        let backend = try await session(request).backend
        let id = try request.parameters.require("approval")
        let decision = try request.content.decode(ApprovalDecision.self)
        try await backend.decide(approvalID: id, allow: decision.allow)
        return .accepted
    }

    // Auto approve, on or off, for this session only.
    one.put("auto-approve") { request -> HTTPStatus in
        let backend = try await session(request).backend
        let setting = try request.content.decode(AutoApproveRequest.self)
        await backend.setAutoApprove(setting.enabled)
        return .accepted
    }

    // The model the character runs on, for every front end; null goes back
    // to the agents file's.
    one.put("model") { request -> HTTPStatus in
        let backend = try await session(request).backend
        let choice = try request.content.decode(ModelChoiceRequest.self)
        try await backend.setModel(choice.model)
        return .accepted
    }

    // The avatar the character wears, for every front end, by its id;
    // null goes back to the agents file's. A 400 for an avatar the server
    // doesn't have.
    one.put("avatar") { request -> HTTPStatus in
        let hub = try await session(request).hub
        let choice = try request.content.decode(AvatarChoiceRequest.self)
        if let id = choice.avatar, AvatarCatalogue.avatar(id) == nil {
            throw Abort(.badRequest, reason: "\"\(id)\" isn't one of the avatars a character can wear: \(AvatarCatalogue.ids).")
        }
        let state = await hub.state
        await avatars.choose(choice.avatar, for: state.id, fileAvatar: state.fileAvatar)
        await hub.setAvatar(choice.avatar ?? state.fileAvatar)
        return .accepted
    }

    one.post("reset") { request -> HTTPStatus in
        try await session(request).backend.reset()
        return .accepted
    }

    // The models a character can be switched to, strongest first, with the
    // versions they stand for once Claude Code has said.
    api.get("v1", "models") { _ -> [ModelOption] in
        await models.optionsWhenKnown()
    }

    // Every avatar a character can wear, the robots and then the monsters:
    // each one's id, name, kind and its rows of pixels, for the front ends
    // to draw themselves.
    api.get("v1", "avatars") { _ -> [Avatar] in
        AvatarCatalogue.all
    }

    // Everything the characters have built and planted on the lot.
    api.get("v1", "lot") { _ in
        await lot.lot
    }

    // Server-sent events: the lot as it is now, then the whole lot again
    // each time something on it changes.
    api.get("v1", "lot", "events") { request -> Response in
        eventStream(await lot.subscribe(), until: await revocation(of: request)) { lot in
            try serverSentEvent(id: lot.revision, type: "lot", data: lot)
        }
    }

    /// Tells the Builder `text`, as if you had said it. If it can't be told
    /// right now, such as while it waits for your answer, the blueprint is
    /// still in lot.md for it to find.
    @Sendable func tellBuilder(_ text: String, logger: Logger) async {
        guard let builder = await team.session(Blueprint.builderID) else {
            logger.warning("There's no Builder on the lot to tell: \(text)")
            return
        }
        do {
            try await builder.backend.handleMessage(text)
        } catch {
            logger.warning("Couldn't tell the Builder \"\(text)\": \(error)")
        }
    }

    /// The HTTP error for a blueprint that can't be put down or torn up.
    @Sendable func refused(_ refusal: LotHub.Refusal) -> Abort {
        switch refusal {
        case .conflict(let reason): Abort(.conflict, reason: reason)
        case .notFound(let reason): Abort(.notFound, reason: reason)
        case .noLot: Abort(.serviceUnavailable, reason: refusal.description)
        }
    }

    // A building you have chosen a spot for: what is in the way is pushed
    // aside, as `moves` says, its tiles are kept for it, and the Builder is
    // told to build it exactly there. A 409, changing nothing, if it can't
    // go there or the lot has changed since `moves` was worked out.
    api.post("v1", "lot", "blueprints") { request -> Blueprint in
        let body = try request.content.decode(DrawBlueprintRequest.self)
        let blueprint: Blueprint
        do {
            blueprint = try await lot.draw(body)
        } catch let refusal as LotHub.Refusal {
            throw refused(refusal)
        }
        await tellBuilder(LotFiles.request(for: blueprint), logger: request.logger)
        return blueprint
    }

    // Tears up a blueprint, so its tiles are free again, and tells the
    // Builder not to build it. What was pushed aside for it stays put.
    api.delete("v1", "lot", "blueprints", ":blueprint") { request -> HTTPStatus in
        let id = try request.parameters.require("blueprint")
        let blueprint: Blueprint
        do {
            blueprint = try await lot.tearUp(id)
        } catch let refusal as LotHub.Refusal {
            throw refused(refusal)
        }
        await tellBuilder(LotFiles.tornUp(blueprint), logger: request.logger)
        return .noContent
    }

    // How much of Claude's 5-hour usage window is used, as the server last
    // heard from its characters' runs.
    api.get("v1", "usage") { _ in
        await usage.usage
    }

    // Server-sent events: the usage as it is now, then again each time it
    // changes.
    api.get("v1", "usage", "events") { request -> Response in
        eventStream(await usage.subscribe(), until: await revocation(of: request)) { usage in
            try serverSentEvent(id: usage.revision, type: "usage", data: usage)
        }
    }

    // Whether the server can be deployed from the app, the commit it was
    // built from, and how the last deploy went, as its machine says.
    api.get("v1", "deploy") { _ -> DeployStatus in
        await deploys.status()
    }

    // Asks the server's machine to deploy the latest main: to pull it, build
    // the server again and restart it. Nothing in the request but when. A
    // 409 while one is waiting or running already, and a 503 if this server
    // can't be deployed from the app.
    api.post("v1", "deploy") { request -> Response in
        let status: DeployStatus
        do {
            status = try await deploys.request()
        } catch let refusal as Deploys.Refusal {
            switch refusal {
            case .unavailable(let reason): throw Abort(.serviceUnavailable, reason: reason)
            case .underWay(let reason): throw Abort(.conflict, reason: reason)
            }
        }
        request.logger.notice("A deploy of the latest main was asked for from the app")
        let response = Response(status: .accepted)
        try response.content.encode(status)
        return response
    }

    // A device that wants to hear when a character finishes its work, by
    // its APNs token in hex. Registering again updates it and says it was
    // seen, so the app does it on every launch. Taken while notifications
    // are off, too, so the devices are there once they're on.
    let device = api.grouped("v1", "devices", ":token")

    /// The token a request names in its path, if it looks like one.
    @Sendable func deviceToken(_ request: Request) throws -> String {
        guard let token = request.parameters.get("token"), DeviceRegistry.isToken(token) else {
            throw Abort(.badRequest, reason: "That isn't a device token: it's the APNs token, in hex.")
        }
        return token.lowercased()
    }

    device.put { request -> DeviceRegistration in
        let token = try deviceToken(request)
        let registration = try request.content.decode(DeviceRegistrationRequest.self)
        guard registration.environment != .unknown else {
            throw Abort(.badRequest, reason: "The environment can be sandbox or production.")
        }
        if let topic = push.topic, registration.bundleID != topic {
            throw Abort(.badRequest, reason: "This server sends notifications for \(topic), not \(registration.bundleID). See Push notifications in a-life-server/README.md.")
        }
        await push.registry.register(token: token, registration)
        return DeviceRegistration(serverID: push.registry.serverID, pushEnabled: push.isEnabled)
    }

    device.delete { request -> HTTPStatus in
        let token = try deviceToken(request)
        await push.registry.unregister(token: token)
        return .noContent
    }

    // Sends the device a test notification, to see that it can be reached.
    device.post("test") { request -> HTTPStatus in
        guard push.isEnabled else {
            throw Abort(.serviceUnavailable, reason: "This server isn't set up to send notifications. See Push notifications in a-life-server/README.md.")
        }
        let token = try deviceToken(request)
        guard let registered = await push.registry.device(token) else {
            throw Abort(.notFound, reason: "That device isn't registered for notifications.")
        }
        switch await push.sendTest(to: registered) {
        case .delivered:
            return .noContent
        case .goneForGood:
            throw Abort(.gone, reason: "Apple says the device's token is no longer valid, so it was forgotten. Register it again.")
        case .failed(let reason):
            throw Abort(.badGateway, reason: "Apple didn't take the notification: \(reason)")
        case nil:
            throw Abort(.serviceUnavailable, reason: "This server isn't set up to send notifications.")
        }
    }

    // The voice model the front ends speak the characters' lines with: a
    // Phonon model bundle, `bundle.json` and the files it lists, served as
    // they are from `voice`. Not found if there's no model there.
    api.get("v1", "voice", "**") { request -> Response in
        guard let voice, let file = voiceFile(at: request.url.path, in: voice) else {
            throw Abort(.notFound, reason: "The server has no voice model. See Voices in a-life-server/README.md.")
        }
        return try await request.fileio.asyncStreamFile(at: file.path)
    }
}

/// The file in the voice model directory `voice` that `path`, such as
/// `/v1/voice/voices/Sir%20Bramwell.safetensors`, asks for, if there is
/// one. Nothing outside `voice` is ever served, nor any hidden file.
func voiceFile(at path: String, in voice: URL) -> URL? {
    let prefix = "/v1/voice/"
    guard path.hasPrefix(prefix) else { return nil }
    var file = voice
    for component in path.dropFirst(prefix.count).split(separator: "/", omittingEmptySubsequences: false) {
        guard let name = String(component).removingPercentEncoding,
              !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), !name.contains("\0") else { return nil }
        file.appendPathComponent(name)
    }
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory), !isDirectory.boolValue else { return nil }
    return file
}

/// Writes an upload's body to `file` as it comes in, without holding it all
/// in memory, and returns how many bytes it was. Throws a 413 as soon as it
/// passes `Upload.maxSize`.
private func receive(_ body: Request.Body, into file: URL, named filename: String) async throws -> Int {
    guard FileManager.default.createFile(atPath: file.path, contents: nil) else {
        throw Abort(.internalServerError, reason: "Couldn't keep \(filename) on the server.")
    }
    let handle = try FileHandle(forWritingTo: file)
    defer { try? handle.close() }
    var size = 0
    for try await chunk in body {
        size += chunk.readableBytes
        guard !Upload.isTooBig(size) else {
            throw Abort(.payloadTooLarge, reason: Upload.tooBig(filename, size: size))
        }
        try handle.write(contentsOf: Data(chunk.readableBytesView))
    }
    return size
}

/// A `text/event-stream` response with a frame for each of `events`, and a
/// heartbeat in between, until `events` ends, the client goes away, or
/// `revoked` ends, as it does when the device's token is taken away.
private func eventStream<Event: Sendable>(
    _ events: AsyncStream<Event>,
    until revoked: AsyncStream<Void>? = nil,
    frame: @escaping @Sendable (Event) throws -> String
) -> Response {
    let response = Response(status: .ok)
    response.headers.replaceOrAdd(name: .contentType, value: "text/event-stream")
    response.headers.replaceOrAdd(name: .cacheControl, value: "no-cache")
    response.body = .init(asyncStream: { writer in
        // Events and heartbeats are funnelled into one stream of frames,
        // so there is a single writer.
        let (frames, sink) = AsyncStream<String>.makeStream()
        let forwarding = Task {
            for await event in events {
                sink.yield(try frame(event))
            }
            sink.finish()
        }
        // A comment line every so often keeps proxies from closing an
        // idle connection, and shows up a client that has gone away.
        let heartbeat = Task {
            while !Task.isCancelled {
                try await Task.sleep(for: .seconds(15))
                sink.yield(": ping\n\n")
            }
        }
        // Ends the stream once the device that opened it may no longer
        // use the server.
        let revoking = Task {
            guard let revoked else { return }
            for await _ in revoked {}
            if !Task.isCancelled { sink.finish() }
        }
        defer {
            forwarding.cancel()
            heartbeat.cancel()
            revoking.cancel()
        }
        do {
            try await writer.write(.buffer(ByteBuffer(string: ": connected\n\n")))
            for await frame in frames {
                try await writer.write(.buffer(ByteBuffer(string: frame)))
            }
            try await writer.write(.end)
        } catch {
            try? await writer.write(.error(error)) // the client went away
        }
    })
    return response
}

/// One event in `text/event-stream` framing.
private func serverSentEvent(id: Int, type: String, data: some Encodable) throws -> String {
    let json = String(decoding: try JSONEncoder().encode(data), as: UTF8.self)
    return "id: \(id)\nevent: \(type)\ndata: \(json)\n\n"
}
