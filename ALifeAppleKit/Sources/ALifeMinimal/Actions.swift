import SwiftUI

/// Something only the app can do, handed to the Minimal interface through
/// the environment, as SwiftUI's own `openURL` is: showing Settings, or
/// switching to the lot. Where the app hasn't set one, its button isn't
/// there, so the interface works in a preview, or in another app, without
/// it.
public struct MinimalAction {
    private let action: @MainActor () -> Void

    public init(_ action: @escaping @MainActor () -> Void) {
        self.action = action
    }

    @MainActor
    public func callAsFunction() {
        action()
    }
}

extension EnvironmentValues {
    /// Opens Settings, where the server's address and access token go.
    @Entry public var showSettings: MinimalAction? = nil
    /// Switches to the lot, the interface with the world in it.
    @Entry public var showTheLot: MinimalAction? = nil
}
