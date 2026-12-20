import SwiftUI

/// Whether the views say why they were drawn again, in a debug build
/// launched with `-printViewChanges YES`: a row in the list should only say
/// so when its own character changes, the list only when someone starts or
/// finishes work, and a row of a conversation only when its own entry
/// changes.
@MainActor
private let printsViewChanges = UserDefaults.standard.bool(forKey: "printViewChanges")

extension View {
    /// Prints why this view's body ran, while `-printViewChanges YES` asks
    /// for it in a debug build; nothing otherwise. Call it as
    /// `let _ = Self.printChangesIfAsked()` at the top of a body.
    @MainActor
    public static func printChangesIfAsked() {
        #if DEBUG
        if printsViewChanges { Self._printChanges() }
        #endif
    }
}
