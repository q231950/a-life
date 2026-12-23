import ALifeClient
import SwiftUI

/// An `Avatar` drawn as crisp squares, one for each inked pixel, in the
/// foreground style on a clear background, as big as fits and in the
/// middle. Its pixels are whole points where there's room, and never
/// smoothed, so it scales up cleanly.
public struct PixelAvatarView: View {
    let avatar: Avatar

    public init(_ avatar: Avatar) {
        self.avatar = avatar
    }

    public var body: some View {
        Canvas { context, size in
            let columns = CGFloat(max(avatar.width, 1))
            let rows = CGFloat(max(avatar.height, 1))
            let fit = min(size.width / columns, size.height / rows)
            // Whole points keep every pixel the same size, once there's room.
            let pixel = fit >= 1 ? fit.rounded(.down) : fit
            let origin = CGPoint(
                x: ((size.width - pixel * columns) / 2).rounded(.down),
                y: ((size.height - pixel * rows) / 2).rounded(.down)
            )
            var path = Path()
            for dot in avatar.pixels {
                path.addRect(CGRect(
                    x: origin.x + CGFloat(dot.x) * pixel,
                    y: origin.y + CGFloat(dot.y) * pixel,
                    width: pixel,
                    height: pixel
                ))
            }
            context.fill(path, with: .foreground, style: FillStyle(antialiased: false))
        }
        .aspectRatio(CGFloat(max(avatar.width, 1)) / CGFloat(max(avatar.height, 1)), contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel(avatar.name)
    }
}

/// A character's avatar, by its id, as the server sent it, in the
/// foreground style; or `fallback`, what the front end showed before there
/// were avatars, such as its shirt's dot, if it wears none or the server
/// hasn't sent that one.
public struct CharacterAvatar<Fallback: View>: View {
    @Environment(ServerConnection.self) private var server
    let avatarID: String?
    let size: CGFloat?
    let fallback: Fallback

    /// The avatar `avatarID`, such as an `AgentSession`'s `avatar`, `size`
    /// points across and down, or as big as fits for `nil`; or `fallback`
    /// without one, as it is.
    public init(_ avatarID: String?, size: CGFloat? = nil, @ViewBuilder fallback: () -> Fallback) {
        self.avatarID = avatarID
        self.size = size
        self.fallback = fallback()
    }

    public var body: some View {
        if let avatar = server.avatar(avatarID) {
            PixelAvatarView(avatar)
                .frame(width: size, height: size)
                .accessibilityHidden(true) // the character's name says who it is
        } else {
            fallback
        }
    }
}

extension CharacterAvatar where Fallback == EmptyView {
    /// The avatar `avatarID`, `size` points across and down, or nothing at
    /// all, taking no room, without one.
    public init(_ avatarID: String?, size: CGFloat? = nil) {
        self.init(avatarID, size: size) { EmptyView() }
    }
}

/// Every avatar the server has, the robots and then the monsters, with the
/// one the character wears marked. Picking one puts it on the character at
/// once, for every front end, and the server keeps it; it can go back to
/// the agents file's. Both interfaces open it from the More menu, as a
/// sheet.
public struct AvatarPickerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(ServerConnection.self) private var server
    let session: AgentSession

    /// The avatars, for `session`'s character to wear.
    public init(session: AgentSession) {
        self.session = session
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                if server.avatars.isEmpty {
                    Text("The server hasn't sent any avatars. It may be from before there were any.")
                        .scaledFont(.body)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 12)], spacing: 12) {
                        ForEach(Avatar.Kind.allCases, id: \.self) { kind in
                            let avatars = server.avatars.filter { $0.kind == kind }
                            if !avatars.isEmpty {
                                Section {
                                    ForEach(avatars) { avatar in
                                        AvatarCell(avatar: avatar, isPicked: session.avatar == avatar.id) {
                                            Task { await session.setAvatar(avatar.id) }
                                        }
                                    }
                                } header: {
                                    Text(kind.title)
                                        .scaledFont(.headline)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.top, 8)
                                }
                            }
                        }
                    }
                    .padding()
                    .disabled(server.phase != .live)

                    VStack(alignment: .leading, spacing: 8) {
                        if session.avatar != session.fileAvatar {
                            Button(backTitle) {
                                Task { await session.setAvatar(nil) }
                            }
                            .disabled(server.phase != .live)
                        }
                        Text("\(session.name) wears the one you pick on every device.")
                            .scaledFont(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding([.horizontal, .bottom])
                }
            }
            .navigationTitle("Avatar for \(session.name)")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 480)
        #endif
    }

    /// Going back to the agents file's avatar, or to none if it gives none.
    private var backTitle: String {
        if let name = server.avatar(session.fileAvatar)?.name {
            return "Back to the agents file's, \(name)"
        }
        return "Wear none"
    }
}

/// One avatar in the picker, with its name under it, marked in the accent
/// colour while it is the one the character wears.
private struct AvatarCell: View {
    let avatar: Avatar
    let isPicked: Bool
    let pick: () -> Void

    var body: some View {
        Button(action: pick) {
            VStack(spacing: 6) {
                PixelAvatarView(avatar)
                    .frame(width: 60, height: 60)
                    .foregroundStyle(.primary)
                Text(avatar.name)
                    .scaledFont(.caption)
                    .lineLimit(1)
            }
            .padding(8)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(isPicked ? Color.accentColor.opacity(0.15) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(isPicked ? Color.accentColor : Color.secondary.opacity(0.3),
                                  lineWidth: isPicked ? 3 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(avatar.name)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }
}
