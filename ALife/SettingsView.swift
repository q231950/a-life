import ALifeAudio
import ALifeClient
import ALifeSharedUI
import ALifeVoice
import SwiftUI

/// Where the address of the a-life-server is set, and which interface
/// shows.
struct SettingsView: View {
    @Environment(ServerConnection.self) private var server
    @Environment(Voices.self) private var voices
    @Environment(SpeechInput.self) private var speechInput
    @Environment(\.dismiss) private var dismiss
    /// This device's registration for notifications, on the iPhone and iPad.
    @Environment(PushRegistration.self) private var registration: PushRegistration?
    @State private var address = ""
    @State private var addressIsInvalid = false
    @State private var token = ""
    /// Which interface shows. See `Interface`.
    @AppStorage(Interface.storageKey) private var interface = Interface.minimal
    /// Whether Minimal reads the open conversation aloud.
    @AppStorage(RootView.readsAloudKey) private var readsAloud = false
    /// How long a pause ends what you say out loud.
    @AppStorage(RootView.pauseKey) private var pause = EndOfUtterance.Pause.normal

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Interface", selection: $interface) {
                        ForEach(Interface.allCases) { choice in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(choice.name)
                                Text(choice.about)
                                    .scaledFont(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            .tag(choice)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("Interface")
                } footer: {
                    Text("This device remembers which you chose. The lot is built afresh each time you switch to it, so where you stood and how the camera was turned are as they are at launch.")
                }

                Section {
                    TextField("https://my-mac.my-tailnet.ts.net", text: $address)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        #endif
                        .onSubmit(save)
                    Button("Connect", action: save)
                        .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button("Use this machine (localhost:8080)") {
                        address = "http://localhost:8080"
                        save()
                    }
                    if addressIsInvalid {
                        Text("That isn't an http or https address.")
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text("Server")
                } footer: {
                    Text("The address of your a-life-server. Over Tailscale, that is the https address `tailscale serve` prints on the Mac running it. See a-life-server/README.md.")
                }

                Section {
                    SecureField("Device token", text: $token)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .onSubmit(saveToken)
                    Button("Save token", action: saveToken)
                        .disabled(token.trimmingCharacters(in: .whitespacesAndNewlines) == (server.accessToken ?? ""))
                    if server.phase == .needsToken {
                        Text(server.accessToken == nil
                            ? "This server needs a device token. Paste this device's here."
                            : "This server doesn't accept that device token. Paste the right one here.")
                            .foregroundStyle(.red)
                    } else if server.tokenRequired == false {
                        Text("This server doesn't ask for a token: anyone who can reach it can use it. Update it to one that asks for device tokens.")
                            .foregroundStyle(.orange)
                    }
                } header: {
                    Text("Device token")
                } footer: {
                    Text("This device's own token. Make one by running `ALifeServer add-device <name>` on the server, such as add-device iphone, and paste the token it prints here. It is kept in this device's keychain, for this server only. See Device tokens in a-life-server/README.md.")
                }
                .disabled(server.serverURL == nil)

                Section {
                    LabeledContent("Connected to", value: server.serverURL?.absoluteString ?? "—")
                    Button("Start every session over") {
                        Task { await server.startEverySessionOver() }
                        dismiss()
                    }
                    .disabled(server.phase != .live || server.sessions.isEmpty)
                    if server.serverURL != nil {
                        Button("Forget this server", role: .destructive) {
                            server.setServerURL("")
                            address = ""
                            token = ""
                        }
                    }
                } header: {
                    Text("Sessions")
                } footer: {
                    Text("Each character has a session of its own on the server, shared by every front end connected to it. Starting one over clears its conversation for all of them. To start just one over, use the … button next to its name.")
                }

                if server.serverURL != nil {
                    DeploySection(server: server)
                        .id(server.serverURL)
                }

                Section {
                    LabeledContent("Voices", value: voicesStatus)
                    if voices.status == .ready {
                        LabeledContent("Last said", value: voices.lastSaid ?? "Nothing yet")
                            .lineLimit(2)
                    }
                    if let problem = voices.problem {
                        LabeledContent("Problem", value: problem)
                    }
                    if case .unavailable = voices.status {
                        Button("Try again") { voices.load(from: server.serverClient) }
                    }
                } header: {
                    Text("Voices")
                } footer: {
                    voicesFooter
                }

                Section {
                    LabeledContent("Speech model", value: speechModelStatus)
                    switch speechInput.modelState {
                    case .notDownloaded, .unavailable:
                        Button("Get the speech model") {
                            Task { await speechInput.prepareModel() }
                        }
                    default:
                        EmptyView()
                    }
                    Picker("Pause before sending", selection: $pause) {
                        ForEach(EndOfUtterance.Pause.allCases, id: \.self) { pause in
                            Text(pause.title).tag(pause)
                        }
                    }
                    Toggle("Read the open conversation aloud", isOn: $readsAloud)
                } header: {
                    Text("Listening")
                } footer: {
                    Text("In Minimal, Talk (⌘T on a Mac) lets you talk to a character out loud: what you say is turned into text on this device and sent once you pause, and its replies are said in its voice. Say \"cancel\" just after to take it back, \"send it\" to send at once, and \"goodbye\" to stop. The pause before sending is how long you can stop to think. a*life asks for the microphone the first time you press Talk. Read the open conversation aloud says the new lines of the conversation you have open, without listening.")
                }
                .task {
                    await speechInput.prepareModel(download: false)
                }

                #if os(iOS)
                if let registration {
                    NotificationsSection(registration: registration)
                }
                #endif
            }
            .formStyle(.grouped)
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                address = server.serverURL?.absoluteString ?? ""
                token = server.accessToken ?? ""
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 420)
        #endif
    }

    private var voicesFooter: some View {
        Text("Each character says what it has to say out loud, in a voice of its own, while you stand within \(Int(Earshot.distance)) tiles of it. If you were further away, it calls you once its job is done, and you can take the call to hear what you missed. What happened while the app was closed, or finished before you came back, is never said or rung about: it is in the log, behind the list button at the top, under While you were away. A character that finished a job while you were away leaves you a missed call instead, without a sound: call it back to hear what it had to say, or open its conversation to read it. Nothing said yet, with the voices ready, means no character has had anything to say near you. The voice model comes from the server once, and speaks on this device. See Voices in a-life-server/README.md.\n\nIn Minimal there's nowhere to stand: the conversation you have open is read on the screen, and says its new lines out loud only if you turn on Read the open conversation aloud. A character finishing a job you didn't have open calls you, with a green phone on its row, and one that finished while you were away leaves a grey one.")
    }

    private var speechModelStatus: String {
        switch speechInput.modelState {
        case .unknown: return "Looking…"
        case .notDownloaded: return "Not on this device yet"
        case .downloading(let fraction): return "Downloading, \(Int(fraction * 100))%"
        case .ready: return "Ready"
        case .unavailable(let reason): return reason
        }
    }

    private var voicesStatus: String {
        switch voices.status {
        case .off: return "Off"
        case .downloading(let fraction): return "Downloading, \(Int(fraction * 100))%"
        case .loading: return "Getting ready"
        case .ready: return "Ready"
        case .unavailable(let reason): return reason
        }
    }

    private func save() {
        addressIsInvalid = !server.setServerURL(address)
        if !addressIsInvalid { dismiss() }
    }

    private func saveToken() {
        server.setAccessToken(token)
    }
}

/// Deploying the server from the app: the commit it runs, how the last
/// deploy went (with the end of its log if it failed), and Deploy latest
/// main, after asking. It looks every few seconds while a deploy is under
/// way, and copes with the server being gone for a while as it restarts.
/// Only a server that shares a folder with its machine can be deployed this
/// way; see Updating in a-life-server/README.md.
private struct DeploySection: View {
    @State private var deploy: ServerDeploy
    @State private var isConfirming = false

    init(server: ServerConnection) {
        _deploy = State(initialValue: ServerDeploy(server: server))
    }

    var body: some View {
        Section {
            LabeledContent("Running", value: deploy.status?.builtFrom.map(Self.short) ?? "Not known")
            if let last = deploy.status?.last {
                LabeledContent("Last deploy", value: Self.describe(last))
                if let message = last.message {
                    Text(message)
                        .scaledFont(.footnote)
                        .foregroundStyle(last.state == .failed ? .red : .secondary)
                }
                if last.state == .failed, !last.log.isEmpty {
                    ScrollView(.horizontal) {
                        Text(last.log.joined(separator: "\n"))
                            .scaledFont(.caption, design: .monospaced)
                            .textSelection(.enabled)
                            .fixedSize()
                    }
                    .frame(maxHeight: 240)
                }
            }
            if let note {
                Text(note)
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let refusal = deploy.refusal {
                Text(refusal)
                    .scaledFont(.footnote)
                    .foregroundStyle(.red)
            }
            Button {
                isConfirming = true
            } label: {
                HStack {
                    Text("Deploy latest main")
                    if deploy.isAsking || deploy.isUnderWay {
                        Spacer()
                        ProgressView()
                            .controlSize(.small)
                    }
                }
            }
            .disabled(!deploy.canDeploy)
            .confirmationDialog("Deploy the latest main?", isPresented: $isConfirming, titleVisibility: .visible) {
                Button("Deploy") {
                    Task { await deploy.deploy() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The server's machine pulls the latest main, builds the server again and restarts it. That takes a while, and every character's session stops when the server restarts, so pick a moment when nobody is in the middle of something.")
            }
        } header: {
            Text("Deploy")
        } footer: {
            Text("Running is the commit the server was built from. Deploying goes through a folder the server shares with its machine, which does the work and writes how it went; the log is in deploy.log there. See Updating in a-life-server/README.md for setting it up.")
        }
        .task {
            await deploy.follow()
        }
    }

    /// What to say under the last deploy, if anything: why it can't be
    /// deployed, a deploy waiting or running, or the server out of reach.
    private var note: String? {
        switch deploy.phase {
        case .noServer:
            return "Connect to a server first."
        case .looking:
            return "Asking the server…"
        case .notOffered:
            return "This server is from before it could be deployed from the app. Update it by hand once, as Updating in a-life-server/README.md says."
        case .unreachable(let reason):
            if deploy.isRestarting {
                return "The server is restarting, most likely to run what was just deployed. Waiting for it to come back…"
            }
            return "Can't reach the server just now: \(reason)"
        case .known:
            guard let status = deploy.status else { return nil }
            if !status.isAvailable {
                return status.unavailableReason ?? "This server can't be deployed from the app."
            }
            if let requestedAt = status.requestedAt, status.isWaitingForTheMachine() {
                if Date().timeIntervalSince(requestedAt) > 60 {
                    return "Asked for at \(requestedAt.formatted(date: .omitted, time: .shortened)), and the server's machine hasn't started it yet. Is the a-life-deploy.path unit enabled there? See Updating in a-life-server/README.md."
                }
                return "Asked for. Waiting for the server's machine to start it…"
            }
            return nil
        }
    }

    /// A commit's first seven characters, as git shows it.
    private static func short(_ commit: String) -> String {
        String(commit.prefix(7))
    }

    /// How a deploy went, in a line.
    private static func describe(_ run: DeployRun) -> String {
        let commit = run.commit.map { " \(short($0))" } ?? ""
        switch run.state {
        case .running:
            let since = run.startedAt.map { " since \($0.formatted(date: .omitted, time: .shortened))" } ?? ""
            return "Running\(since)"
        case .finished:
            let at = run.finishedAt.map { ", \($0.formatted(date: .abbreviated, time: .shortened))" } ?? ""
            return "Deployed\(commit)\(at)"
        case .failed:
            let at = run.finishedAt.map { " \($0.formatted(date: .abbreviated, time: .shortened))" } ?? ""
            let code = run.exitCode.map { " (exit code \($0))" } ?? ""
            return "Failed\(at)\(code)"
        case .unknown:
            return "Not known"
        }
    }
}

#if os(iOS)
/// Whether this device hears when a character finishes its work: off until
/// you turn it on, which asks iOS the first time, and what came of it.
private struct NotificationsSection: View {
    let registration: PushRegistration
    @Environment(\.openURL) private var openURL
    @State private var testResult: String?

    var body: some View {
        Section {
            Toggle("Tell me when a character finishes", isOn: Binding(
                get: { registration.isWanted },
                set: { wanted in
                    testResult = nil
                    Task { await PushPermission.set(wanted, for: registration) }
                }
            ))
            if let status {
                Text(status)
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
            }
            if registration.status == .notAllowed, let settings = URL(string: UIApplication.openSettingsURLString) {
                Button("Open iOS's settings for a*life") { openURL(settings) }
            }
            if registration.status == .registered {
                Button("Send a test") {
                    testResult = nil
                    Task {
                        testResult = await registration.sendTest() ?? "Sent. It should be here in a moment."
                    }
                }
            }
            if let testResult {
                Text(testResult)
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Notifications")
        } footer: {
            Text("When any character finishes its work, the server sends this device a notification saying what it worked on: the first line of what you asked, the files it changed, how many commands it ran and helpers it sent, and how long it took. Never its reply: tap the notification to read that here. It goes through Apple's push notification service, and the server has to be set up for it. See Push notifications in a-life-server/README.md.")
        }
    }

    private var status: String? {
        switch registration.status {
        case .off: return nil
        case .waitingForToken: return "Waiting for iOS to say this device can be reached."
        case .notAllowed: return "Notifications for a*life are off in iOS's settings."
        case .noServer: return "Connect to a server first."
        case .registering: return "Registering with the server…"
        case .registered: return "The server will tell this device when a character finishes."
        case .serverHasNoPush: return "This server isn't set up to send notifications. See Push notifications in a-life-server/README.md."
        case .failed(let reason): return "Couldn't register: \(reason)"
        }
    }
}
#endif
