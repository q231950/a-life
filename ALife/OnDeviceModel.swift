import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// The device's own model (Foundation Models), where Apple Intelligence is
/// on. It only ever helps: everything works without it, with the plain
/// fallbacks in `TaskSummary`.
enum OnDeviceModel {
    /// How long it is given to say a task in few words.
    static let summaryTimeout = Duration.milliseconds(1500)

    #if canImport(FoundationModels)
    /// What the model is asked for.
    @Generable
    struct TaskGist {
        @Guide(description: "At most eight words")
        var summary: String
    }
    #endif

    /// A task in at most eight words, as a command and without who it is
    /// for, or `nil` if Apple Intelligence is off or not on this device, the
    /// model refuses, or it takes longer than `summaryTimeout`. A guide is a
    /// request, not a guarantee: `TaskSummary.make` makes what comes back fit.
    static func summarise(_ task: String) async -> String? {
        #if canImport(FoundationModels)
        guard case .available = SystemLanguageModel.default.availability else { return nil }
        return await withTaskGroup(of: String?.self) { group in
            group.addTask {
                let session = LanguageModelSession(instructions: """
                    You write very short titles for tasks that are handed to a helper. Say the task in at most eight words, \
                    as a command, in the same language, leaving out who it is for and words such as please.
                    """)
                return try? await session.respond(to: task, generating: TaskGist.self).content.summary
            }
            group.addTask {
                try? await Task.sleep(for: summaryTimeout)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        #else
        return nil
        #endif
    }
}
