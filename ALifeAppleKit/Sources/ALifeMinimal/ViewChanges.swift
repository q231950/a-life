import SwiftUI

/// Whether the views say why they were drawn again, in a debug build
/// launched with `-printViewChanges YES`: a row should only say so when its
/// own character changes, and the list only when someone starts or finishes
/// work.
@MainActor
private let printsViewChanges = UserDefaults.standard.bool(forKey: "printViewChanges")

extension View {
    /// Prints why this view's body ran, while `-printViewChanges YES` asks
    /// for it in a debug build; nothing otherwise. Call it as
    /// `let _ = Self.printChangesIfAsked()` at the top of a body.
    @MainActor
    static func printChangesIfAsked() {
        #if DEBUG
        if printsViewChanges { Self._printChanges() }
        #endif
    }
}
