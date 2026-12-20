#if os(iOS)
import ALifeClient
import UIKit
import UserNotifications

/// The iPhone and iPad app's delegate, for what SwiftUI doesn't offer: the
/// device's token for push notifications, and notifications being shown and
/// tapped. It is the notification centre's delegate from the moment the app
/// launches, so a tap that launched the app isn't missed.
@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    /// Where a tapped notification leads, for `RouterFollowing` to follow.
    let router = AppRouter.shared
    private weak var server: ServerConnection?
    private var registration: PushRegistration?
    /// A token that came before the registration was attached.
    private var token: Data?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories(Self.categories)
        return true
    }

    /// Hands the delegate the app's connection and its registration, once
    /// the app has them.
    func attach(server: ServerConnection, registration: PushRegistration) {
        self.server = server
        self.registration = registration
        if let token {
            Task { await registration.setDeviceToken(token) }
        }
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        token = deviceToken
        if let registration {
            Task { await registration.setDeviceToken(deviceToken) }
        }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        registration?.couldNotGetToken(error.localizedDescription)
    }

    // MARK: Actions on notifications

    /// The category of a notification for a job that finished, which offers
    /// Reply and Open (the server sets it as `aps.category`).
    nonisolated static let finishedCategory = "alife.finished"
    /// The category of one for a job that stopped on an error, which offers
    /// Open.
    nonisolated static let errorCategory = "alife.error"
    private nonisolated static let replyAction = "alife.reply"
    private nonisolated static let openAction = "alife.open"
    /// Marks a notification the app made itself, to say a reply couldn't be
    /// sent, so it is shown even while the app is open.
    private nonisolated static let localKey = "alifeLocal"

    /// What notifications offer. Each action asks for the device to be
    /// unlocked first, since a reply tells a character what to do, and the
    /// device holds the server's token. There is no action that allows a
    /// request: that is done in the app, where it can be read.
    static var categories: Set<UNNotificationCategory> {
        let reply = UNTextInputNotificationAction(
            identifier: replyAction, title: "Reply", options: [.authenticationRequired],
            textInputButtonTitle: "Send", textInputPlaceholder: "Say something…"
        )
        let open = UNNotificationAction(identifier: openAction, title: "Open", options: [.authenticationRequired, .foreground])
        return [
            UNNotificationCategory(identifier: finishedCategory, actions: [reply, open], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: errorCategory, actions: [open], intentIdentifiers: [], options: []),
        ]
    }

    // MARK: Notifications

    /// While you're in the app, a notification from the server you're
    /// following isn't shown: you hear about the job already. One from
    /// another server, or the test, is.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        let route = PushRoute(userInfo: notification.request.content.userInfo)
        let isLocal = notification.request.content.userInfo[Self.localKey] != nil
        Task { @MainActor in
            completionHandler(isLocal ? [.banner, .list, .sound] : self.presentation(of: route))
        }
    }

    /// A tapped notification, or its Open action: the app opens on that
    /// character, at its reply. Its Reply action sends what you typed to the
    /// character, without opening the app.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let route = PushRoute(userInfo: response.notification.request.content.userInfo)
        let action = response.actionIdentifier
        let opened = action == UNNotificationDefaultActionIdentifier || action == Self.openAction
        let reply = action == Self.replyAction ? (response as? UNTextInputNotificationResponse)?.userText : nil
        Task { @MainActor in
            if opened, let route {
                self.router.pending = route
            } else if let reply, let route {
                await Self.send(reply, to: route)
            }
            completionHandler()
        }
    }

    /// Sends `text` to the character a notification is about, as the app's
    /// own message field would (it is typed, so with no `via`), through the
    /// same `ErrandSender` the intents use, and keeps it with the tasks. If it
    /// can't go, says so in a notification of its own, which opens the
    /// conversation when tapped.
    private static func send(_ text: String, to route: PushRoute) async {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        // Only to the server it came from, which is the one the app is set to.
        guard UserDefaultsPushRegistrationStore().load()?.serverID == route.serverID else {
            await tellReplyFailed(to: route.session, "That notification is from another server than the one a*life is set to.", route: route)
            return
        }
        let lookup = await IntentServices.directory.agent(withID: route.session)
        let agent = lookup?.agent ?? LotAgent(id: route.session, name: route.session)
        do {
            if lookup?.isOnTheLot == false { throw ErrandFailure.notOnTheLot(agent.name) }
            var errand = try await IntentServices.sender.send(task: text, via: nil, to: agent)
            errand.summary = TaskSummary.make(task: text, agentName: agent.name, suggested: await OnDeviceModel.summarise(text))
            IntentServices.errands.add(errand)
            PushPermission.removeDelivered(about: route.session)
        } catch {
            await tellReplyFailed(to: agent.name, ErrandFailure(error, agentName: agent.name).localizedDescription, route: route)
        }
    }

    /// A notification that says a reply wasn't sent, and why.
    private static func tellReplyFailed(to name: String, _ reason: String, route: PushRoute) async {
        let content = UNMutableNotificationContent()
        content.title = "Couldn't send your reply to \(name)"
        content.body = reason
        content.threadIdentifier = route.session
        content.sound = .default
        var userInfo: [AnyHashable: Any] = [localKey: true]
        if let data = try? JSONEncoder().encode(route), let json = try? JSONSerialization.jsonObject(with: data) {
            userInfo["alife"] = json // a tap opens the conversation
        }
        content.userInfo = userInfo
        try? await UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        )
    }

    private func presentation(of route: PushRoute?) -> UNNotificationPresentationOptions {
        if let route, registration?.isFromThisServer(route) == true, server?.phase == .live {
            return []
        }
        return [.banner, .list, .sound]
    }

    // MARK: Which of Apple's servers

    /// Which of Apple's servers this build's tokens belong to: sandbox for a
    /// build signed for development, as its provisioning profile says, and
    /// production for TestFlight and the App Store, which have none. Read
    /// from the profile rather than `DEBUG`, which a release build run from
    /// Xcode would get wrong.
    static var pushEnvironment: PushEnvironment {
        #if targetEnvironment(simulator)
        return .sandbox
        #else
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url)
        else { return .production }
        // A signed property list, with the XML readable in the middle.
        let profile = String(decoding: data, as: UTF8.self)
        guard let key = profile.range(of: "<key>aps-environment</key>") else { return .production }
        let rest = profile[key.upperBound...]
        guard let start = rest.range(of: "<string>"), let end = rest.range(of: "</string>"), start.upperBound <= end.lowerBound else {
            return .production
        }
        let value = rest[start.upperBound..<end.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        return value == "development" ? .sandbox : .production
        #endif
    }
}

/// Asking iOS for notifications, and for the device's token.
@MainActor
enum PushPermission {
    /// Turns notifications on or off. Turning them on asks iOS first, the
    /// first time, then asks for the device's token, which registers it.
    static func set(_ wanted: Bool, for registration: PushRegistration) async {
        await registration.setWanted(wanted)
        guard wanted else { return }
        await askForToken(registration, mayAsk: true)
    }

    /// On launch: if you want notifications, asks for the token again,
    /// which registers the device again, so the server knows it's about.
    static func resume(_ registration: PushRegistration) async {
        guard registration.isWanted else {
            await registration.refresh() // takes back anything left over
            return
        }
        await askForToken(registration, mayAsk: false)
    }

    private static func askForToken(_ registration: PushRegistration, mayAsk: Bool) async {
        let center = UNUserNotificationCenter.current()
        let allowed: Bool
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            allowed = true
        case .notDetermined:
            guard mayAsk else { return }
            allowed = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        default:
            allowed = false
        }
        if allowed {
            UIApplication.shared.registerForRemoteNotifications()
        } else {
            await registration.notAllowed()
        }
    }

    /// Takes a character's notifications out of Notification Centre, once
    /// you've opened its conversation: you've seen what they were about.
    static func removeDelivered(about sessionID: String) {
        Task {
            let center = UNUserNotificationCenter.current()
            let delivered = await center.deliveredNotifications()
            let ids = delivered
                .filter { $0.request.content.threadIdentifier == sessionID }
                .map(\.request.identifier)
            if !ids.isEmpty {
                center.removeDeliveredNotifications(withIdentifiers: ids)
            }
        }
    }
}

/// Takes a character's notifications out of Notification Centre once you
/// open its conversation, for `AppModel`.
struct DeliveredNotifications: NotificationClearing {
    @MainActor func clearNotifications(about sessionID: String) {
        PushPermission.removeDelivered(about: sessionID)
    }
}
#endif
