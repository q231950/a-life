import SwiftUI

/// Which way the app shows the characters: Minimal, a plain list of them
/// and their conversations, or the lot, the world they live in. Each device
/// remembers its own choice in the standard defaults, under `storageKey`;
/// with nothing stored, it opens in Minimal. Launching with
/// `-interface world` or `-interface minimal` opens that one without saving
/// it.
enum Interface: String, CaseIterable, Identifiable {
    case minimal
    case world

    /// The key the choice is kept under, and the launch argument's name.
    static let storageKey = "interface"

    var id: Self { self }

    /// Its name, in Settings and the Mac's View menu.
    var name: String {
        switch self {
        case .minimal: return "Minimal"
        case .world: return "The Lot"
        }
    }

    /// A line saying what it is, for Settings.
    var about: String {
        switch self {
        case .minimal: return "The characters in a plain list, with nothing of the lot."
        case .world: return "The lot, with the office, the characters walking about and everything built and planted on it."
        }
    }
}

#if os(macOS)
/// The View menu's Minimal (⌘⇧M) and The Lot (⌘⇧L), with a tick by the
/// one showing.
struct InterfaceCommands: Commands {
    @Binding var interface: Interface

    var body: some Commands {
        CommandGroup(before: .toolbar) {
            Section {
                choice(.minimal, key: "m")
                choice(.world, key: "l")
            }
        }
    }

    private func choice(_ choice: Interface, key: KeyEquivalent) -> some View {
        Toggle(choice.name, isOn: Binding(
            get: { interface == choice },
            set: { if $0 { interface = choice } }
        ))
        .keyboardShortcut(key, modifiers: [.command, .shift])
    }
}
#endif
