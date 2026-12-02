import Defaults
import SwiftUI
import UniformTypeIdentifiers

struct IdleArtworkSettings: Codable, Equatable, Defaults.Serializable {
    enum Choice: Codable, Equatable {
        case heart, preset(String), emoji, photo
    }

    var choice: Choice = .heart
    var emoji = "🪼"
    var emojiColor: UInt32 = 0xa6c5ef
    var emojiCorner: CGFloat = 0.5
    var photoID: UUID?
    var crop = IdleArtworkCrop()
}

extension Defaults.Keys {
    static let idleArtwork = Key<IdleArtworkSettings>("idleArtwork", default: .init())
}

private struct IdleArtworkPreset: Identifiable {
    let id: String
    let name: LocalizedStringKey
    let color: UInt32

    init(_ emoji: String, _ name: LocalizedStringKey, _ color: UInt32) {
        id = emoji
        self.name = name
        self.color = color
    }

    @MainActor static let all: [Self] = [
        .init("🏖️", "Beach", 0x94c9ee), .init("🚀", "Rocket", 0xb8abf0),
        .init("🦋", "Butterfly", 0xeca983), .init("👻", "Ghost", 0xb8e4a4),
        .init("🍕", "Pizza", 0xb6abec), .init("🌈", "Rainbow", 0xf0c482),
        .init("🧸", "Teddy bear", 0xb0b4be), .init("🍄", "Mushroom", 0x88bce5),
        .init("🔥", "Fire", 0xf2a0bc), .init("⚽️", "Football", 0xbfb0f4),
        .init("🍩", "Doughnut", 0xf0c482), .init("🦄", "Unicorn", 0xb8e4a4),
        .init("🌹", "Rose", 0xb6abec), .init("🍜", "Noodles", 0xb0b4be),
        .init("🚗", "Car", 0x94c9ee), .init("🌴", "Palm tree", 0xeca983),
        .init("🎸", "Guitar", 0xb0b4be), .init("👑", "Crown", 0xf2a0bc)
    ]
}

private extension Color {
    init(artworkRGB rgb: UInt32) {
        self.init(
            .sRGB,
            red: Double((rgb >> 16) & 255) / 255,
            green: Double((rgb >> 8) & 255) / 255,
            blue: Double(rgb & 255) / 255
        )
    }

    var artworkRGB: UInt32? {
        guard let sRGB = NSColor(self).usingColorSpace(.sRGB) else { return nil }
        func byte(_ value: CGFloat) -> UInt32 { UInt32((min(1, max(0, value)) * 255).rounded()) }
        return byte(sRGB.redComponent) << 16 | byte(sRGB.greenComponent) << 8 | byte(sRGB.blueComponent)
    }
}

struct IdleArtworkView: View {
    let settings: IdleArtworkSettings
    let side: CGFloat
    @State private var photo: CGImage?
    @State private var loadedPhotoID: UUID?

    private static let photoCache: NSCache<NSUUID, CGImage> = {
        let cache = NSCache<NSUUID, CGImage>()
        cache.countLimit = 1
        return cache
    }()

    private var photoID: UUID? { settings.choice == .photo ? settings.photoID : nil }

    private var displayedPhoto: CGImage? {
        guard let photoID else { return nil }
        return photoID == loadedPhotoID ? photo : Self.photoCache.object(forKey: photoID as NSUUID)
    }

    static func clearPhotoCache() { photoCache.removeAllObjects() }

    fileprivate static func cachePhoto(_ image: CGImage, id: UUID) {
        photoCache.setObject(image, forKey: id as NSUUID)
    }

    var body: some View {
        Group {
            switch settings.choice {
            case .heart:
                heart
            case .preset(let id):
                if let preset = IdleArtworkPreset.all.first(where: { $0.id == id }) {
                    EmojiArtwork(glyph: preset.id, color: preset.color, corner: 0.5, side: side)
                } else {
                    heart
                }
            case .emoji:
                EmojiArtwork(glyph: settings.emoji, color: settings.emojiColor, corner: settings.emojiCorner, side: side)
            case .photo:
                if let displayedPhoto {
                    CroppedArtwork(image: displayedPhoto, crop: settings.crop, side: side)
                } else {
                    heart
                }
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
        .task(id: photoID) {
            photo = nil
            loadedPhotoID = nil
            guard let photoID else { return }
            if let cached = Self.photoCache.object(forKey: photoID as NSUUID) {
                photo = cached
                loadedPhotoID = photoID
                return
            }
            let load = Task.detached(priority: .utility) {
                Task.isCancelled ? nil : IdleArtworkPhotoStore.shared.preview(photoID)
            }
            let image = await withTaskCancellationHandler {
                await load.value
            } onCancel: {
                load.cancel()
            }
            guard !Task.isCancelled, let image else { return }
            Self.cachePhoto(image, id: photoID)
            photo = image
            loadedPhotoID = photoID
        }
    }

    private var heart: some View {
        Image(nsImage: defaultImage)
            .resizable()
            .scaledToFit()
            .padding(side * 0.14)
            .foregroundStyle(.gray)
    }
}

private struct EmojiArtwork: View {
    let glyph: String
    let color: UInt32
    let corner: CGFloat
    let side: CGFloat

    var body: some View {
        Text(glyph)
            .font(.system(size: side * 0.57))
            .frame(width: side, height: side)
            .background(Color(artworkRGB: color), in: artworkShape(corner, side: side))
    }
}

private func artworkShape(_ corner: CGFloat, side: CGFloat) -> RoundedRectangle {
    RoundedRectangle(cornerRadius: side * min(0.5, max(0, corner)), style: .continuous)
}

private struct CroppedArtwork: View {
    let image: CGImage
    let crop: IdleArtworkCrop
    let side: CGFloat

    var body: some View {
        let rect = crop.imageRect(for: imageSize, side: side)
        Image(decorative: image, scale: 1)
            .resizable()
            .interpolation(.high)
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
            .frame(width: side, height: side)
            .clipShape(artworkShape(crop.corner, side: side))
    }

    private var imageSize: CGSize { CGSize(width: image.width, height: image.height) }
}

struct IdleArtworkSettingsView: View {
    private enum Editor: String, Identifiable {
        case emoji, photo
        var id: String { rawValue }
    }

    @Default(.idleArtwork) private var artwork
    @State private var editor: Editor?

    var body: some View {
        LabeledContent("Artwork preview") {
            IdleArtworkView(settings: artwork, side: 58)
        }

        VStack(alignment: .leading, spacing: 10) {
            Text("Artwork presets").font(.subheadline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 8)], alignment: .leading, spacing: 9) {
                presetButton(.heart, name: "Heart") {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 19))
                        .foregroundStyle(.secondary)
                        .frame(width: 38, height: 38)
                        .background(.quaternary, in: Circle())
                }
                ForEach(IdleArtworkPreset.all) { preset in
                    presetButton(.preset(preset.id), name: preset.name) {
                        EmojiArtwork(glyph: preset.id, color: preset.color, corner: 0.5, side: 38)
                    }
                }
            }
            HStack {
                Button("Create from Emoji…") { editor = .emoji }
                Button(artwork.photoID == nil ? "Choose Photo…" : "Edit Crop…") { editor = .photo }
            }
        }
        .padding(.vertical, 4)
        .sheet(item: $editor) { editor in
            switch editor {
            case .emoji:
                IdleEmojiEditor(settings: artwork) { updated in artwork = updated }
            case .photo:
                IdlePhotoEditor(settings: artwork) { updated in artwork = updated }
            }
        }
    }

    private func presetButton<Label: View>(
        _ choice: IdleArtworkSettings.Choice,
        name: LocalizedStringKey,
        @ViewBuilder label: () -> Label
    ) -> some View {
        Button {
            artwork.choice = choice
        } label: {
            label()
                .frame(width: 44, height: 44)
                .overlay {
                    if artwork.choice == choice {
                        Circle().strokeBorder(Color.accentColor, lineWidth: 2)
                    }
                }
        }
        .buttonStyle(.plain)
        .help(Text(name))
        .accessibilityLabel(Text(name))
        .accessibilityAddTraits(artwork.choice == choice ? .isSelected : [])
    }
}

private struct IdleEmojiEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var settings: IdleArtworkSettings
    let onApply: (IdleArtworkSettings) -> Void

    private var glyph: String? {
        settings.emoji.first {
            $0.unicodeScalars.contains {
                $0.properties.isEmojiPresentation || $0.value == 0xfe0f || ($0.value > 127 && $0.properties.isEmoji)
            }
        }.map(String.init)
    }

    var body: some View {
        ArtworkEditorSheet(title: "Create from Emoji", canApply: glyph != nil) {
            HStack(alignment: .top, spacing: 20) {
                EmojiArtwork(glyph: glyph ?? "🙂", color: settings.emojiColor, corner: settings.emojiCorner, side: 96)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        TextField("Emoji", text: $settings.emoji)
                            .textFieldStyle(.roundedBorder)
                        Button {
                            NSApp.orderFrontCharacterPalette(nil)
                        } label: {
                            Image(systemName: "face.smiling").accessibilityLabel("Show Emoji & Symbols")
                        }
                        .help("Show Emoji & Symbols")
                    }
                    ArtworkColorPicker(rgb: $settings.emojiColor)
                    CornerSlider(value: $settings.emojiCorner)
                }
                .frame(minWidth: 218)
            }
        } apply: {
            guard let glyph else { return }
            settings.emoji = glyph
            settings.choice = .emoji
            onApply(settings)
            dismiss()
        }
    }
}

private struct ArtworkColorPicker: View {
    @Binding var rgb: UInt32
    @Environment(\.colorScheme) private var colorScheme

    private let colors: [(name: LocalizedStringKey, value: UInt32)] = [
        ("Blue", 0xa6c5ef), ("Lavender", 0xb9a7ee), ("Rose pink", 0xed9fbe),
        ("Peach", 0xeeaf8b), ("Gold", 0xf2cc81), ("Mint", 0xb2dfaa),
        ("Teal", 0x8bcfc7), ("Slate", 0xa0a8b7)
    ]

    var body: some View {
        let labelColor = colorScheme == .dark ? Color.white : Color.black
        VStack(alignment: .leading, spacing: 8) {
            Text("Background color").font(.subheadline)
            HStack(spacing: 3) {
                ForEach(colors, id: \.value) { color in
                    Button {
                        rgb = color.value
                    } label: {
                        Circle()
                            .fill(Color(artworkRGB: color.value))
                            .overlay { Circle().strokeBorder(.primary.opacity(0.18)) }
                            .frame(width: 19, height: 19)
                            .frame(width: 25, height: 25)
                            .overlay {
                                if rgb == color.value {
                                    Circle().strokeBorder(Color.accentColor, lineWidth: 1.5)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .help(Text(color.name))
                    .accessibilityLabel(Text(color.name))
                    .accessibilityAddTraits(rgb == color.value ? .isSelected : [])
                }
            }
            ColorPicker("Custom color", selection: Binding(
                get: { Color(artworkRGB: rgb) },
                set: { if let value = $0.artworkRGB { rgb = value } }
            ), supportsOpacity: false)
        }
        .foregroundStyle(labelColor)
        .padding(11)
        .modifier(ArtworkColorGlass())
    }
}

private struct ArtworkColorGlass: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16)
#if compiler(>=6.2)
        if #available(macOS 26, *) {
            content.glassEffect(.regular, in: shape)
                .overlay { shape.strokeBorder(.primary.opacity(0.12)).allowsHitTesting(false) }
        } else {
            content.background(.regularMaterial, in: shape)
        }
#else
        content.background(.regularMaterial, in: shape)
#endif
    }
}

private struct IdlePhotoEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var settings: IdleArtworkSettings
    let onApply: (IdleArtworkSettings) -> Void

    @State private var image: CGImage?
    @State private var selectedURL: URL?
    @State private var loadRequest: URL?
    @State private var pickingFile = false
    @State private var error: LocalizedStringKey?
    @State private var dragStart: IdleArtworkCrop?
    @State private var saveTask: Task<Void, Never>?
    private let side: CGFloat = 204

    var body: some View {
        ArtworkEditorSheet(title: "Crop Photo", canApply: image != nil && loadRequest == nil && saveTask == nil) {
            HStack(alignment: .top, spacing: 18) {
                cropPreview
                VStack(alignment: .leading, spacing: 11) {
                    Button("Choose File…") { pickingFile = true }
                    if let image {
                        Label("Artwork preview", systemImage: "photo")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        CroppedArtwork(image: image, crop: settings.crop, side: 62)
                            .accessibilityHidden(true)
                    }
                    Slider(value: $settings.crop.scale, in: 1...3) {
                        Text("Zoom")
                    }
                    .accessibilityValue(Double(settings.crop.scale).formatted(.percent.precision(.fractionLength(0))))
                    CornerSlider(value: $settings.crop.corner)
                    if saveTask != nil { ProgressView().controlSize(.small) }
                    if let error {
                        Text(error).font(.caption).foregroundStyle(.red)
                    }
                }
                .frame(width: 208, alignment: .leading)
                .disabled(saveTask != nil)
                .onChange(of: settings.crop.scale) { _, _ in dragStart = nil }
            }
        } apply: {
            apply()
        }
        .task {
            if let id = settings.photoID {
                loadRequest = IdleArtworkPhotoStore.shared.originalURL(id)
            } else {
                pickingFile = true
            }
        }
        .task(id: loadRequest) {
            guard let url = loadRequest else { return }
            let load = Task.detached(priority: .userInitiated) { () -> CGImage? in
                guard !Task.isCancelled else { return nil }
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                return IdleArtworkPhotoStore.preview(at: url)
            }
            let result = await withTaskCancellationHandler {
                await load.value
            } onCancel: {
                load.cancel()
            }
            guard !Task.isCancelled else { return }
            if let result {
                image = result
                if url != settings.photoID.map(IdleArtworkPhotoStore.shared.originalURL) {
                    selectedURL = url
                    settings.crop = IdleArtworkCrop(corner: settings.crop.corner)
                }
            } else {
                error = "This image could not be opened."
            }
            loadRequest = nil
        }
        .onDisappear { saveTask?.cancel() }
        .fileImporter(isPresented: $pickingFile, allowedContentTypes: [.image]) { result in
            switch result {
            case .success(let url):
                error = nil
                loadRequest = url
            case .failure:
                error = "This image could not be opened."
            }
        }
    }

    private var cropPreview: some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(.quaternary)
                if let image {
                    cropSurface(image)
                } else if loadRequest != nil {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "photo").font(.system(size: 26)).foregroundStyle(.secondary)
                }
            }
            .frame(width: side, height: side)
            .accessibilityLabel("Crop area")
            Text("Drag to position the photo.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func cropSurface(_ image: CGImage) -> some View {
        let size = CGSize(width: image.width, height: image.height)
        let shape = artworkShape(settings.crop.corner, side: side)
        return CroppedArtwork(image: image, crop: settings.crop, side: side)
            .overlay {
                Path { path in
                    for index in 1...2 {
                        let fraction = CGFloat(index) / 3
                        path.move(to: CGPoint(x: side * fraction, y: 0))
                        path.addLine(to: CGPoint(x: side * fraction, y: side))
                        path.move(to: CGPoint(x: 0, y: side * fraction))
                        path.addLine(to: CGPoint(x: side, y: side * fraction))
                    }
                }
                .stroke(.white.opacity(0.6), lineWidth: 1)
                .clipShape(shape)
                .shadow(color: .black.opacity(0.6), radius: 1)
                .allowsHitTesting(false)
            }
            .overlay { shape.strokeBorder(.white.opacity(0.72), lineWidth: 1).allowsHitTesting(false) }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if dragStart == nil { dragStart = settings.crop }
                        if let dragStart {
                            settings.crop = dragStart.panned(by: value.translation, imageSize: size, side: side)
                        }
                    }
                    .onEnded { _ in dragStart = nil }
            )
            .focusable()
            .disabled(saveTask != nil)
            .onMoveCommand { direction in
                let offsets: [MoveCommandDirection: CGSize] = [
                    .left: CGSize(width: -8, height: 0), .right: CGSize(width: 8, height: 0),
                    .up: CGSize(width: 0, height: -8), .down: CGSize(width: 0, height: 8)
                ]
                if let offset = offsets[direction] {
                    settings.crop = settings.crop.panned(by: offset, imageSize: size, side: side)
                }
            }
    }

    private func apply() {
        guard let selectedURL else {
            finish(with: settings.photoID)
            return
        }
        let store = IdleArtworkPhotoStore.shared
        saveTask = Task {
            let copy = Task.detached(priority: .userInitiated) {
                try Task.checkCancellation()
                let access = selectedURL.startAccessingSecurityScopedResource()
                defer { if access { selectedURL.stopAccessingSecurityScopedResource() } }
                return try store.importOriginal(from: selectedURL)
            }
            do {
                let id = try await withTaskCancellationHandler {
                    try await copy.value
                } onCancel: {
                    copy.cancel()
                }
                if Task.isCancelled {
                    store.removeOriginal(id)
                } else {
                    finish(with: id)
                }
            } catch {
                if !Task.isCancelled { self.error = "The original photo could not be saved." }
            }
            saveTask = nil
        }
    }

    private func finish(with id: UUID?) {
        let previous = settings.photoID
        settings.photoID = id
        settings.choice = .photo
        if let id, let image { IdleArtworkView.cachePhoto(image, id: id) }
        onApply(settings)
        if let previous, previous != id { IdleArtworkPhotoStore.shared.removeOriginal(previous) }
        dismiss()
    }
}

private struct CornerSlider: View {
    @Binding var value: CGFloat

    var body: some View {
        Slider(value: $value, in: 0...0.5) {
            Text("Corner rounding")
        }
        .accessibilityValue(Double(value).formatted(.percent.precision(.fractionLength(0))))
    }
}

private struct ArtworkEditorSheet<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: LocalizedStringKey
    let canApply: Bool
    @ViewBuilder let content: () -> Content
    let apply: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.title3.weight(.semibold))
            content()
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply", action: apply)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canApply)
            }
        }
        .padding(18)
        .fixedSize(horizontal: true, vertical: false)
    }
}
