import Foundation
import Vapor

@main
enum Entrypoint {
    static func main() async throws {
        // Adding an agent to the cast, showing one, changing it or putting
        // it back, taking one away, taking something off the lot, adding,
        // listing or taking away the devices that may use the server, or
        // bringing the characters' old memories into their homes needs
        // nothing else of the server.
        let arguments = CommandLine.arguments.dropFirst()
        if arguments.first == AddDevice.command {
            exit(AddDevice.main(Array(arguments.dropFirst())))
        }
        if arguments.first == ListDevices.command {
            exit(ListDevices.main(Array(arguments.dropFirst())))
        }
        if arguments.first == RemoveDevice.command {
            exit(RemoveDevice.main(Array(arguments.dropFirst())))
        }
        if arguments.first == AddAgent.command {
            exit(AddAgent.main(Array(arguments.dropFirst())))
        }
        if arguments.first == ShowAgent.command {
            exit(ShowAgent.main(Array(arguments.dropFirst())))
        }
        if arguments.first == EditAgent.command {
            exit(EditAgent.main(Array(arguments.dropFirst())))
        }
        if arguments.first == ResetAgent.command {
            exit(ResetAgent.main(Array(arguments.dropFirst())))
        }
        if arguments.first == RemoveAgent.command {
            exit(RemoveAgent.main(Array(arguments.dropFirst())))
        }
        if arguments.first == RemoveFromLot.command {
            exit(RemoveFromLot.main(Array(arguments.dropFirst())))
        }
        if arguments.first == ImportMemories.command {
            exit(ImportMemories.main(Array(arguments.dropFirst())))
        }

        var environment = try Environment.detect()
        try LoggingSystem.bootstrap(from: &environment)
        let app = try await Application.make(environment)
        do {
            try await configure(app)
            try await app.execute()
        } catch {
            app.logger.report(error: error)
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }
}
