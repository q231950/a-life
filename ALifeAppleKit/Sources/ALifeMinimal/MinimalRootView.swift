import ALifeClient
import ALifeSharedUI
import SwiftUI

/// The Minimal interface: the characters in a plain list, who is working and
/// who is idle, and beside it (or, on an iPhone, pushed over it) the one you
/// picked. Nothing of the lot.
///
/// It reads the `ServerConnection` and the `AppModel` from the environment,
/// and the app's `showSettings` and `showTheLot`, where they're set. Who you
/// picked, and what's open, are the `AppModel`'s, so a tapped notification
/// or Siri opening a character picks it in the list too, and the Mac's View
/// menu can open Waiting for you and the helpers.
public struct MinimalRootView: View {
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    public init() {}

    public var body: some View {
        // Each column reads what it shows itself, so picking someone redraws
        // the rows that change and the detail, not this.
        NavigationSplitView {
            MinimalSidebar()
        } detail: {
            MinimalDetail()
        }
        .modifier(MinimalSheets(presentsAsSheets: presentsAsSheets))
        .environment(\.minimalPresentsAsSheets, presentsAsSheets)
    }

    /// Whether Waiting for you and the helpers open as sheets, from here, as
    /// on an iPhone, rather than as popovers from their buttons, as on a Mac
    /// and an iPad.
    private var presentsAsSheets: Bool {
        #if os(iOS)
        sizeClass == .compact
        #else
        false
        #endif
    }
}

extension EnvironmentValues {
    /// Whether Waiting for you and the helpers open as sheets from the root
    /// of the Minimal interface, as on an iPhone, rather than as popovers
    /// from their buttons. In a sheet they have Done; in a popover, which
    /// closes when you click elsewhere, they don't.
    @Entry var minimalPresentsAsSheets = false
}

/// What the Minimal interface opens over everything: the log, and, on an
/// iPhone, Waiting for you and the helpers, each from the `AppModel`'s
/// small value for it, so opening one doesn't draw the list behind it again.
struct MinimalSheets: ViewModifier {
    @Environment(AppModel.self) private var model
    let presentsAsSheets: Bool

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: Bindable(model).showsLog) {
                MinimalLog()
            }
            .sheet(isPresented: waitingForYou) {
                WaitingForYouList(inSheet: true)
            }
            .sheet(item: helpers) { shown in
                HelpersView(sessionID: shown.sessionID, inSheet: true)
            }
    }

    private var waitingForYou: Binding<Bool> {
        let model = model
        let presentsAsSheets = presentsAsSheets
        return Binding(
            get: { presentsAsSheets && model.showsWaitingForYou },
            set: { model.showsWaitingForYou = $0 }
        )
    }

    private var helpers: Binding<ShownHelpers?> {
        let model = model
        let presentsAsSheets = presentsAsSheets
        return Binding(
            get: { presentsAsSheets ? model.shownHelpers : nil },
            set: { model.shownHelpers = $0 }
        )
    }
}

/// The log, with each character in its shirt's colour; picking an entry
/// talks to that character.
struct MinimalLog: View {
    @Environment(ServerConnection.self) private var server
    @Environment(AppModel.self) private var model

    var body: some View {
        EventLogView { id in model.select(id) }
            .environment(\.shirts, server.shirtsBySession)
    }
}
