@testable import ALifeServer
import Vapor
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The access token, with the dummy characters over HTTP on a local port.
final class AccessTokenTests: XCTestCase {
    private let token = "0123456789abcdef-the-access-token"

    /// Runs `body` against a server started with `accessToken`, and its URL.
    private func withServer(accessToken: String?, _ body: (URL) async throws -> Void) async throws {
        let app = try await Application.make(Environment(name: "testing", arguments: ["vapor"]))
        do {
            try await configure(app, players: .dummies(step: .milliseconds(20)), cast: [.builder], accessToken: accessToken)
            app.http.server.configuration.hostname = "127.0.0.1"
            app.http.server.configuration.port = 0
            try await app.startup()
            let port = try XCTUnwrap(app.http.server.shared.localAddress?.port)
            try await body(try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)")))
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    private func request(
        _ path: String, method: String = "GET", authorization: String? = nil, base: URL, body: String? = nil
    ) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: base.appendingPathComponent(path))
        request.httpMethod = method
        request.timeoutInterval = 5
        if let authorization { request.setValue(authorization, forHTTPHeaderField: "Authorization") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(body.utf8)
        }
        let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
        return (data, try XCTUnwrap(response as? HTTPURLResponse))
    }

    /// The response headers of `request`, for a stream that never ends: the
    /// request is cancelled once they are in.
    private static func headers(of request: URLRequest) async throws -> HTTPURLResponse {
        final class Delegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
            let continuation: CheckedContinuation<HTTPURLResponse, Error>
            init(_ continuation: CheckedContinuation<HTTPURLResponse, Error>) { self.continuation = continuation }
            private var done = false

            func urlSession(
                _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
            ) {
                finish { response is HTTPURLResponse ? .success(response as! HTTPURLResponse) : .failure(URLError(.badServerResponse)) }
                completionHandler(.cancel)
            }

            func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
                finish { .failure(error ?? URLError(.badServerResponse)) }
            }

            private func finish(_ result: () -> Result<HTTPURLResponse, Error>) {
                guard !done else { return }
                done = true
                continuation.resume(with: result())
            }
        }
        return try await withCheckedThrowingContinuation { continuation in
            let session = URLSession(configuration: .ephemeral, delegate: Delegate(continuation), delegateQueue: nil)
            session.dataTask(with: request).resume()
            session.finishTasksAndInvalidate()
        }
    }

    /// Every kind of route: a read, a stream, a write, a nested group and a file.
    private let paths: [(method: String, path: String, body: String?)] = [
        ("GET", "v1/init", nil),
        ("GET", "v1/sessions", nil),
        ("GET", "v1/agents", nil),
        ("GET", "v1/sessions/events", nil),
        ("GET", "v1/sessions/builder", nil),
        ("GET", "v1/sessions/builder/events", nil),
        ("POST", "v1/sessions/builder/messages", #"{"text":"Hello"}"#),
        ("POST", "v1/sessions/builder/interrupt", nil),
        ("GET", "v1/models", nil),
        ("GET", "v1/lot", nil),
        ("GET", "v1/lot/events", nil),
        ("POST", "v1/lot/blueprints", #"{"kind":"shed","area":{"x":2,"y":2,"width":2,"depth":2}}"#),
        ("DELETE", "v1/lot/blueprints/shed", nil),
        ("GET", "v1/usage", nil),
        ("GET", "v1/usage/events", nil),
        ("GET", "v1/voice/bundle.json", nil),
        ("DELETE", "v1/devices/abcdef0123456789", nil),
    ]

    func testWithATokenEveryRouteRefusesARequestWithoutIt() async throws {
        try await withServer(accessToken: token) { base in
            for route in paths {
                let (data, response) = try await request(route.path, method: route.method, base: base, body: route.body)
                XCTAssertEqual(response.statusCode, 401, "\(route.method) \(route.path)")
                XCTAssertEqual(response.value(forHTTPHeaderField: "WWW-Authenticate"), "Bearer", "\(route.method) \(route.path)")
                // Decoded, since JSON may write the reason's `/` as `\/`.
                let refusal = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                XCTAssertEqual(refusal?["reason"] as? String, AccessToken.reason, "\(route.method) \(route.path)")
            }
        }
    }

    func testWithATokenAWrongOneIsRefusedToo() async throws {
        try await withServer(accessToken: token) { base in
            for authorization in [
                "Bearer wrong", "Bearer \(token)x", "Bearer \(token.dropLast())", "Bearer ", "Basic \(token)", token,
            ] {
                for route in paths {
                    let (_, response) = try await request(route.path, method: route.method, authorization: authorization, base: base, body: route.body)
                    XCTAssertEqual(response.statusCode, 401, "\(authorization) for \(route.method) \(route.path)")
                }
            }
        }
    }

    func testWithTheTokenRoutesAnswerAsEver() async throws {
        try await withServer(accessToken: token) { base in
            let authorization = "Bearer \(token)"
            let (_, sessions) = try await request("v1/sessions", authorization: authorization, base: base)
            XCTAssertEqual(sessions.statusCode, 200)
            let (_, one) = try await request("v1/sessions/builder", authorization: authorization, base: base)
            XCTAssertEqual(one.statusCode, 200)
            let (_, missing) = try await request("v1/sessions/nobody", authorization: authorization, base: base)
            XCTAssertEqual(missing.statusCode, 404)
            let (_, sent) = try await request(
                "v1/sessions/builder/messages", method: "POST", authorization: authorization, base: base, body: #"{"text":"Hello"}"#
            )
            XCTAssertEqual(sent.statusCode, 202)
        }
    }

    func testTheEventStreamsNeedTheTokenToo() async throws {
        try await withServer(accessToken: token) { base in
            // Without it, a stream is refused at once, not opened.
            let (_, refused) = try await request("v1/sessions/builder/events", base: base)
            XCTAssertEqual(refused.statusCode, 401)

            // With it, the stream opens.
            var request = URLRequest(url: base.appendingPathComponent("v1/sessions/builder/events"))
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.timeoutInterval = 5
            let response = try await Self.headers(of: request)
            XCTAssertEqual(response.statusCode, 200)
            XCTAssertTrue(response.value(forHTTPHeaderField: "Content-Type")?.contains("text/event-stream") == true)
        }
    }

    func testHealthIsOpenAndSaysATokenIsNeeded() async throws {
        try await withServer(accessToken: token) { base in
            let (data, response) = try await request("health", base: base)
            XCTAssertEqual(response.statusCode, 200)
            let health = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(health["status"] as? String, "ok")
            XCTAssertEqual(health["token_required"] as? Bool, true)
        }
    }

    func testWithoutATokenEverythingIsOpenAsBefore() async throws {
        try await withServer(accessToken: nil) { base in
            for route in paths where route.method == "GET" && !route.path.hasSuffix("events") && !route.path.contains("voice") {
                let (_, response) = try await request(route.path, base: base)
                XCTAssertEqual(response.statusCode, 200, route.path)
            }
            // A header that nobody asked for does no harm.
            let (_, response) = try await request("v1/sessions", authorization: "Bearer anything", base: base)
            XCTAssertEqual(response.statusCode, 200)

            let (data, health) = try await request("health", base: base)
            XCTAssertEqual(health.statusCode, 200)
            let says = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(says["status"] as? String, "ok")
            XCTAssertEqual(says["token_required"] as? Bool, false)
        }
    }

    func testReadingTheSetting() {
        XCTAssertNil(AccessToken.fromEnvironment([:]))
        XCTAssertNil(AccessToken.fromEnvironment(["ALIFE_TOKEN": ""]))
        XCTAssertNil(AccessToken.fromEnvironment(["ALIFE_TOKEN": "  \n"]))
        XCTAssertEqual(AccessToken.fromEnvironment(["ALIFE_TOKEN": " abc123\n"]), "abc123")
    }

    func testMatching() {
        XCTAssertTrue(AccessToken.matches("abc", "abc"))
        XCTAssertFalse(AccessToken.matches("abd", "abc"))
        XCTAssertFalse(AccessToken.matches("ab", "abc"))
        XCTAssertFalse(AccessToken.matches("abcd", "abc"))
        XCTAssertFalse(AccessToken.matches("", "abc"))
        XCTAssertFalse(AccessToken.matches("abcabc", "abc"))
    }
}
