import ALifeClient
import SwiftUI

/// The Minimal interface: the characters in a plain list, who is working and
/// who is idle, and beside it (or, on an iPhone, pushed over it) the one you
/// picked. Nothing of the lot.
///
/// It reads the `ServerConnection` and the `AppModel` from the environment,
/// and the app's `showSettings` and `showTheLot`, where they're set. Who you
/// picked is the `AppModel`'s, so a tapped notification or Siri opening a
/// character picks it in the list too.
public struct MinimalRootView: View {
    public init() {}

    public var body: some View {
        // Each column reads what it shows itself, so picking someone redraws
        // the rows that change and the detail, not this.
        NavigationSplitView {
            MinimalSidebar()
        } detail: {
            MinimalDetail()
        }
    }
}
