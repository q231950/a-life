import ALifeClient
import AVKit
import ImageIO
import PDFKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

// MARK: Picking files to hand over

/// The paperclip beside the message field: a menu to pick pictures and
/// videos from Photos, or any file from Files, to hand to the character
/// with your next message. What is picked shows as chips above the field.
/// A file over 15 MB isn't taken, and the conversation says why; a picture
/// is scaled down first, so the character can look at it, and only counts
/// against that once it has been.
struct AttachButton: View {
    let session: AgentSession
    @Binding var attachments: [PendingAttachment]
    @State private var showsPhotos = false
    @State private var showsFiles = false
    @State private var pickedPhotos: [PhotosPickerItem] = []

    var body: some View {
        Menu {
            Button("Photos and videos", systemImage: "photo.on.rectangle") { showsPhotos = true }
            Button("Files", systemImage: "folder") { showsFiles = true }
        } label: {
            Label("Attach", systemImage: "paperclip")
                .labelStyle(.iconOnly)
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityHint("Hands \(session.name) pictures, videos or files with your next message")
        .photosPicker(isPresented: $showsPhotos, selection: $pickedPhotos, matching: .any(of: [.images, .videos]))
        .fileImporter(isPresented: $showsFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let files): take(files)
            case .failure(let error): session.couldNotRead("the file", because: error)
            }
        }
        .onChange(of: pickedPhotos) { _, items in
            guard !items.isEmpty else { return }
            pickedPhotos = []
            Task { await take(items) }
        }
    }

    /// Takes the pictures and videos picked in Photos.
    private func take(_ items: [PhotosPickerItem]) async {
        for (index, item) in items.enumerated() {
            let types = item.supportedContentTypes
            let fallbackName = "Photo \(index + 1)"
            do {
                if let movieType = types.first(where: { $0.conforms(to: .movie) }) {
                    // To a file first, to see how big it is before reading it.
                    guard let movie = try await item.loadTransferable(type: PickedMovie.self) else { continue }
                    defer { try? FileManager.default.removeItem(at: movie.url.deletingLastPathComponent()) }
                    let name = movie.url.lastPathComponent
                    let size = (try? movie.url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                    if Upload.isTooBig(size) {
                        session.refuse(name, size: size)
                        continue
                    }
                    let type = UTType(filenameExtension: movie.url.pathExtension) ?? movieType
                    add(PendingAttachment(filename: name, contentType: type.preferredMIMEType ?? "video/quicktime", data: try Data(contentsOf: movie.url)))
                } else {
                    guard let data = try await item.loadTransferable(type: Data.self) else { continue }
                    let type = types.first { $0.conforms(to: .image) } ?? .jpeg
                    let name = "\(fallbackName).\(type.preferredFilenameExtension ?? "jpg")"
                    add(PictureScaling.prepare(data, type: type, filename: name))
                }
            } catch {
                session.couldNotRead(fallbackName, because: error)
            }
        }
    }

    /// Takes the files picked in Files. One over 15 MB isn't even read,
    /// unless it is a picture, which is scaled down first.
    private func take(_ files: [URL]) {
        for file in files {
            let scoped = file.startAccessingSecurityScopedResource()
            defer { if scoped { file.stopAccessingSecurityScopedResource() } }
            let name = file.lastPathComponent
            let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentTypeKey])
            let type = values?.contentType ?? UTType(filenameExtension: file.pathExtension) ?? .data
            let size = values?.fileSize ?? 0
            let isPicture = type.conforms(to: .image)
            if !isPicture, Upload.isTooBig(size) {
                session.refuse(name, size: size)
                continue
            }
            do {
                let data = try Data(contentsOf: file)
                add(isPicture
                    ? PictureScaling.prepare(data, type: type, filename: name)
                    : PendingAttachment(filename: name, contentType: type.preferredMIMEType ?? "application/octet-stream", data: data))
            } catch {
                session.couldNotRead(name, because: error)
            }
        }
    }

    /// Adds `attachment` to the next message, unless it is too big.
    private func add(_ attachment: PendingAttachment) {
        if attachment.isTooBig {
            session.refuse(attachment.filename, size: attachment.data.count)
        } else {
            attachments.append(attachment)
        }
    }
}

/// A video picked in Photos, copied to a file of its own, so its size is
/// known before it is read.
private struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let copy = folder.appendingPathComponent(received.file.lastPathComponent)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedMovie(url: copy)
        }
    }
}

/// Pictures made ready for the character to look at: Claude takes PNG,
/// JPEG, GIF and WebP up to a size, so anything else, or bigger, is scaled
/// down to the size Claude works best with, as a JPEG.
enum PictureScaling {
    /// The longest edge a scaled picture has, in pixels: what Claude
    /// looks at without scaling it down itself.
    static let longestEdge = 1568
    /// The longest edge Claude takes at all.
    static let largestClaudeTakes = 8000

    /// `data`, a picture of `type` called `filename`, as it is if Claude can
    /// look at it, or else scaled down. As it is if it can't be scaled.
    static func prepare(_ data: Data, type: UTType, filename: String) -> PendingAttachment {
        let contentType = type.preferredMIMEType ?? "application/octet-stream"
        if Upload.inlineImageTypes.contains(contentType), data.count <= Upload.maxInlineImageSize,
           let edge = longEdge(of: data), edge <= largestClaudeTakes
        {
            return PendingAttachment(filename: filename, contentType: contentType, data: data)
        }
        guard let scaled = scaledJPEG(data) else {
            return PendingAttachment(filename: filename, contentType: contentType, data: data)
        }
        let name = (filename as NSString).deletingPathExtension + ".jpg"
        return PendingAttachment(filename: name, contentType: "image/jpeg", data: scaled)
    }

    /// The longest edge of the picture in `data`, in pixels.
    static func longEdge(of data: Data) -> Int? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        return max(width, height)
    }

    /// The picture in `data`, the right way up, no longer on its longest
    /// edge than `longestEdge`. Smaller pictures aren't made bigger.
    static func image(from data: Data, longestEdge: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longestEdge,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// The picture in `data`, scaled down, as a JPEG.
    private static func scaledJPEG(_ data: Data) -> Data? {
        guard let image = image(from: data, longestEdge: longestEdge) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}

/// What you picked to hand over with your next message, a chip each, with
/// an x to take one out again.
struct AttachmentChips: View {
    @Binding var attachments: [PendingAttachment]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(attachments) { attachment in
                    HStack(spacing: 4) {
                        AttachmentThumbnail(attachment: attachment)
                        Text(attachment.filename)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: 140, alignment: .leading)
                        Button("Take \(attachment.filename) out", systemImage: "xmark.circle.fill") {
                            attachments.removeAll { $0.id == attachment.id }
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                    }
                    .scaledFont(.caption)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .background(Color.secondary.opacity(0.12), in: Capsule())
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(attachment.filename), \(Upload.describe(size: attachment.data.count))")
                    .accessibilityAction(named: "Take out") { attachments.removeAll { $0.id == attachment.id } }
                }
            }
        }
    }
}

/// A small picture of a picture you picked, or a symbol for its kind.
private struct AttachmentThumbnail: View {
    let attachment: PendingAttachment

    var body: some View {
        if attachment.isImage, let image = PictureScaling.image(from: attachment.data, longestEdge: 64) {
            Image(decorative: image, scale: 1)
                .resizable()
                .scaledToFill()
                .frame(width: 20, height: 20)
                .clipShape(RoundedRectangle(cornerRadius: 4))
        } else {
            Image(systemName: Upload.symbol(for: attachment.contentType))
                .frame(width: 20, height: 20)
        }
    }
}

// MARK: Files in the conversation

extension Upload {
    /// Whether you handed it over, rather than the character.
    var isYours: Bool { speaker == "You" }

    /// Who handed it over, as the conversation says it.
    var sharedBy: String { "\(speaker) shared" }

    /// A symbol for a file of `contentType`.
    static func symbol(for contentType: String) -> String {
        let type = contentType.lowercased()
        if type.hasPrefix("image/") { return "photo" }
        if type.hasPrefix("video/") { return "film" }
        if type.hasPrefix("audio/") { return "waveform" }
        if type == "application/pdf" { return "doc.richtext" }
        if type.hasPrefix("text/") || type.hasSuffix("json") || type.hasSuffix("xml") || type.hasSuffix("yaml") { return "doc.text" }
        if type.contains("zip") || type.contains("tar") || type.contains("compressed") { return "doc.zipper" }
        return "doc"
    }

    var isText: Bool {
        let type = contentType.lowercased()
        return type.hasPrefix("text/") || ["application/json", "application/xml", "application/yaml", "application/x-yaml"].contains(type)
    }
}

/// A file handed over in the conversation, where it was handed over: who
/// shared it, as messages are, and the file, with a small picture of it if
/// it is one. Tap it to see it in full.
struct UploadRow: View {
    let upload: Upload
    /// Fetches the file from the server, for its small picture.
    let contents: @MainActor (Upload) async throws -> Data
    /// Shows the file in full.
    let showDetails: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(upload.sharedBy)
                .scaledFont(.caption, weight: .bold)
                .foregroundStyle(upload.isYours ? Color.accentColor : Color.secondary)
            HStack(spacing: 8) {
                UploadThumbnail(upload: upload, contents: contents)
                VStack(alignment: .leading, spacing: 0) {
                    Text(upload.filename)
                        .scaledFont(.footnote)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(Upload.describe(size: upload.size))
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(6)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture(perform: showDetails)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Shows the file")
        .accessibilityAction { showDetails() }
    }
}

/// A small picture of a picture handed over, fetched from the server with
/// its access token (which `AsyncImage` can't send), or a symbol for its
/// kind.
private struct UploadThumbnail: View {
    let upload: Upload
    /// Fetches the file from the server.
    let contents: @MainActor (Upload) async throws -> Data
    @State private var picture: CGImage?

    var body: some View {
        Group {
            if upload.contentType.lowercased().hasPrefix("image/") {
                if let picture {
                    Image(decorative: picture, scale: 1).resizable().scaledToFill()
                } else {
                    Image(systemName: "photo")
                }
            } else {
                Image(systemName: Upload.symbol(for: upload.contentType))
                    .imageScale(.large)
            }
        }
        .frame(width: 36, height: 36)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .foregroundStyle(.secondary)
        .task(id: upload.id) {
            guard upload.contentType.lowercased().hasPrefix("image/"),
                  let data = try? await contents(upload) else { return }
            // Twice its size, for sharp pictures on a retina screen.
            picture = PictureScaling.image(from: data, longestEdge: 108)
        }
    }
}

/// A file handed over, in full, for the detail sheet: a picture you can
/// zoom, a video to play, a PDF, text, or else what kind of file it is.
/// Under it, how big it is, when it was handed over, where the character
/// finds it on the server, and a button to save or share it.
struct UploadDetail: View {
    let session: AgentSession
    let upload: Upload

    /// The file fetched from the server, written to a file of its own so it
    /// can be played, shown and shared under its name.
    @State private var file: URL?
    @State private var contents: Data?
    @State private var problem: String?
    @State private var player: AVPlayer?
    @State private var zoom: CGFloat = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(upload.isYours ? "You shared \(upload.filename)" : "\(upload.speaker) shared \(upload.filename)")
                .scaledFont(.headline)
            preview
            VStack(alignment: .leading, spacing: 6) {
                LabeledContent("Size", value: Upload.describe(size: upload.size))
                LabeledContent("Kind", value: upload.contentType)
                if let sharedAt = upload.sharedAt {
                    LabeledContent("Shared", value: sharedAt.formatted(date: .abbreviated, time: .shortened))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Where \(session.name) finds it")
                        .foregroundStyle(.secondary)
                    Text(upload.path)
                        .scaledFont(.caption, design: .monospaced)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .scaledFont(.footnote)
            if let file {
                ShareLink(item: file) {
                    Label("Save or share", systemImage: "square.and.arrow.up")
                }
                .scaledFont(.footnote)
                .buttonStyle(.bordered)
            }
        }
        .task(id: upload.id) { await load() }
        .onDisappear { player?.pause() }
    }

    @ViewBuilder private var preview: some View {
        if let problem {
            Text(problem)
                .scaledFont(.footnote)
                .foregroundStyle(.secondary)
        } else if let contents, let file {
            let type = upload.contentType.lowercased()
            if type.hasPrefix("image/"), let image = PictureScaling.image(from: contents, longestEdge: 4096) {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(zoom)
                    .frame(maxWidth: .infinity, maxHeight: 420)
                    .clipped()
                    .gesture(MagnifyGesture().onChanged { zoom = min(max(1, $0.magnification), 6) })
                    .onTapGesture(count: 2) { withAnimation { zoom = zoom > 1 ? 1 : 2.5 } }
                    .accessibilityLabel(upload.filename)
                    .accessibilityHint("Double-tap to zoom")
            } else if type.hasPrefix("video/"), let player {
                VideoPlayer(player: player)
                    .frame(maxWidth: .infinity)
                    .frame(height: 280)
            } else if type == "application/pdf" {
                PDFPreview(url: file)
                    .frame(maxWidth: .infinity)
                    .frame(height: 420)
            } else if upload.isText, contents.count <= 512 * 1024, let text = String(data: contents, encoding: .utf8) {
                StepInput(title: "", input: text)
            } else {
                HStack(spacing: 12) {
                    Image(systemName: Upload.symbol(for: upload.contentType))
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading) {
                        Text(upload.filename).scaledFont(.callout, weight: .bold)
                        Text("\(upload.contentType), \(Upload.describe(size: upload.size))")
                            .scaledFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } else {
            ProgressView()
                .frame(maxWidth: .infinity)
        }
    }

    /// Fetches the file from the server, once.
    private func load() async {
        guard contents == nil else { return }
        do {
            let data = try await session.contents(of: upload)
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("uploads", isDirectory: true)
                .appendingPathComponent(upload.id, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let saved = folder.appendingPathComponent(upload.filename)
            try data.write(to: saved, options: .atomic)
            contents = data
            file = saved
            if upload.contentType.lowercased().hasPrefix("video/") {
                player = AVPlayer(url: saved)
            }
        } catch let error as ALifeClientError {
            if case .server(404, _) = error {
                problem = "This is no longer on the server: the conversation it was in was started over."
            } else {
                problem = "Couldn't fetch it: \(error.localizedDescription)"
            }
        } catch {
            problem = "Couldn't fetch it: \(error.localizedDescription)"
        }
    }
}

/// A PDF, to scroll through.
#if os(macOS)
private struct PDFPreview: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.document = PDFDocument(url: url)
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        if view.document?.documentURL != url { view.document = PDFDocument(url: url) }
    }
}
#else
private struct PDFPreview: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.document = PDFDocument(url: url)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        if view.document?.documentURL != url { view.document = PDFDocument(url: url) }
    }
}
#endif
