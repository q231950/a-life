import ALifeClient
import SwiftUI

/// A `PixelAvatar` drawn as crisp squares, one for each inked pixel, in the
/// foreground style on a clear background, as big as fits and in the
/// middle. Its pixels are whole points where there's room, and never
/// smoothed, so it scales up cleanly.
public struct PixelAvatarView: View {
    let avatar: PixelAvatar

    public init(_ avatar: PixelAvatar) {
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

/// Every avatar a character could wear, the robots and then the monsters,
/// to look through and pick one for `agentName`. Picking one only marks it
/// here: nothing is kept, and the character doesn't wear it yet. Both
/// interfaces open it from the More menu, as a sheet.
public struct AvatarPickerView: View {
    @Environment(\.dismiss) private var dismiss
    let agentName: String
    /// The avatar picked, by name, while the sheet is open.
    @State private var picked: PixelAvatar.ID?

    /// The avatars, for the character called `agentName`.
    public init(agentName: String) {
        self.agentName = agentName
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 12)], spacing: 12) {
                    ForEach(PixelAvatar.Kind.allCases, id: \.self) { kind in
                        Section {
                            ForEach(PixelAvatar.all(kind)) { avatar in
                                AvatarCell(avatar: avatar, isPicked: picked == avatar.id) {
                                    picked = avatar.id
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
                .padding()

                Text("Just to look at for now: \(agentName) won't wear the one you pick yet.")
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding([.horizontal, .bottom])
            }
            .navigationTitle("Avatar for \(agentName)")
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
}

/// One avatar in the picker, with its name under it, marked in the accent
/// colour while it is the one picked.
private struct AvatarCell: View {
    let avatar: PixelAvatar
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
