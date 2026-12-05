import Vapor

/// The server's access token: a shared secret that every front end sends
/// with each request, so that not everyone who can reach the server can
/// tell the characters what to do. It is opt-in: with no `ALIFE_TOKEN` set,
/// the server is open, as it was before it had one.
enum AccessToken {
    /// The text a front end is told when its token is missing or wrong.
    static let reason = "This server needs its access token. See Access token in a-life-server/README.md."

    /// What `ALIFE_TOKEN` says, without the white space round it, or `nil`
    /// if it isn't set or is empty.
    static func fromEnvironment(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        guard let token = environment["ALIFE_TOKEN"]?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty else {
            return nil
        }
        return token
    }

    /// Whether `given` is `expected`. It takes as long whatever the two
    /// have in common, so the time it takes gives nothing away about the
    /// token.
    static func matches(_ given: String, _ expected: String) -> Bool {
        let given = Array(given.utf8)
        let expected = Array(expected.utf8)
        var difference = given.count ^ expected.count
        for index in expected.indices {
            let byte = given.isEmpty ? 0 : given[index % given.count]
            difference |= Int(byte ^ expected[index])
        }
        return difference == 0
    }
}

/// Lets a request through only if it carries the access token, as
/// `Authorization: Bearer <token>`. Anything else is answered with `401`
/// and `WWW-Authenticate: Bearer`.
struct AccessTokenMiddleware: AsyncMiddleware {
    let token: String

    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        guard let given = request.headers.bearerAuthorization?.token, AccessToken.matches(given, token) else {
            var headers = HTTPHeaders()
            headers.replaceOrAdd(name: .wwwAuthenticate, value: "Bearer")
            throw Abort(.unauthorized, headers: headers, reason: AccessToken.reason)
        }
        return try await next.respond(to: request)
    }
}
