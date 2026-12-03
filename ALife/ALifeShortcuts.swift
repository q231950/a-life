import AppIntents

/// What Siri, Spotlight and the Action button offer without anyone setting
/// anything up. Each phrase says the app's name and can carry one
/// parameter, an entity, never free text: hence "Ask the Builder in a*life",
/// and Siri asking for the task. The characters' names are as they are on
/// the lot: see `ALifeShortcuts.updateAppShortcutParameters()`, which the
/// app calls whenever it changes. The phrases for checking on a task, who is
/// on the lot and stopping a character come with their intents.
struct ALifeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: SendAgentOnTaskIntent(),
            phrases: [
                "Send an agent on a task in \(.applicationName)",
                "Give \(\.$agent) a task in \(.applicationName)",
                "Ask \(\.$agent) in \(.applicationName)",
            ],
            shortTitle: "Send an Agent",
            systemImageName: "figure.walk"
        )
    }
}
