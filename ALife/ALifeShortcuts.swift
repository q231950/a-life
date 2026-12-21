import AppIntents

/// What Siri, Spotlight and the Action button offer without anyone setting
/// anything up: five app shortcuts, of the ten allowed. Each phrase says the app's name and can carry one
/// parameter, an entity, never free text: hence "Ask the Builder in a*life",
/// and Siri asking for the task. The characters' names are as they are on
/// the lot: see `ALifeShortcuts.updateAppShortcutParameters()`, which the
/// app calls whenever it changes. Siri fills a parameter with the name as
/// it is ("Builder"), and a phrase has to fit what was said closely, so
/// each phrase that names a character comes as it is, with "the" before
/// the name and with "agent" after it: "How's the Builder agent getting on
/// in a*life".
struct ALifeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: SendAgentOnTaskIntent(),
            phrases: [
                "Send an agent on a task in \(.applicationName)",
                "Give \(\.$agent) a task in \(.applicationName)",
                "Give the \(\.$agent) a task in \(.applicationName)",
                "Give \(\.$agent) agent a task in \(.applicationName)",
                "Give the \(\.$agent) agent a task in \(.applicationName)",
                "Ask \(\.$agent) in \(.applicationName)",
                "Ask the \(\.$agent) in \(.applicationName)",
                "Ask \(\.$agent) agent in \(.applicationName)",
                "Ask the \(\.$agent) agent in \(.applicationName)",
            ],
            shortTitle: "Send an Agent",
            systemImageName: "figure.walk"
        )
        AppShortcut(
            intent: CheckOnTaskIntent(),
            phrases: [
                "How's \(\.$agent) getting on in \(.applicationName)",
                "How's the \(\.$agent) getting on in \(.applicationName)",
                "How's \(\.$agent) agent getting on in \(.applicationName)",
                "How's the \(\.$agent) agent getting on in \(.applicationName)",
                "Check on my task in \(.applicationName)",
            ],
            shortTitle: "Check on a Task",
            systemImageName: "hourglass"
        )
        AppShortcut(
            intent: ListAgentsIntent(),
            phrases: [
                "Who's on the lot in \(.applicationName)",
            ],
            shortTitle: "Who's on the Lot",
            systemImageName: "person.3"
        )
        AppShortcut(
            intent: TalkToAgentIntent(),
            phrases: [
                "Talk to \(\.$agent) in \(.applicationName)",
                "Talk to the \(\.$agent) in \(.applicationName)",
                "Talk to \(\.$agent) agent in \(.applicationName)",
                "Talk to the \(\.$agent) agent in \(.applicationName)",
                "Talk to an agent in \(.applicationName)",
                "Talk to my agents in \(.applicationName)",
            ],
            shortTitle: "Talk to an Agent",
            systemImageName: "waveform"
        )
        AppShortcut(
            intent: StopAgentIntent(),
            phrases: [
                "Stop \(\.$agent) in \(.applicationName)",
                "Stop the \(\.$agent) in \(.applicationName)",
                "Stop \(\.$agent) agent in \(.applicationName)",
                "Stop the \(\.$agent) agent in \(.applicationName)",
            ],
            shortTitle: "Stop an Agent",
            systemImageName: "stop.circle"
        )
    }
}
