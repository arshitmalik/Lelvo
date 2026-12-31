import CoreGraphics
import ImageIO
import LelvoCore
import Photos
import SwiftUI
import UniformTypeIdentifiers

/// The photos a collage is made from: a selection, or a memory.
struct CollageRequest: Identifiable {
    let id = UUID()
    let entries: [GalleryEntry]

    /// Nil with fewer than two photos. Videos and what's in the Locked Folder stay out.
    @MainActor init?(_ entries: [GalleryEntry]) {
        let photos = Self.photos(in: entries)
        guard photos.count >= 2 else { return nil }
        self.entries = photos.sorted { ($0.date ?? .distantPast, $0.id) < ($1.date ?? .distantPast, $1.id) }
    }

    @MainActor static func photos(in entries: [GalleryEntry]) -> [GalleryEntry] {
        entries.filter { !$0.isVideo && $0.item?.locked != true && !LockedFolderStore.shared.hidesFromTimeline($0) }
    }
}

/// What the collage screen shows. `Collage` decides which photos go where, `CollageEye` looks at them and
/// `CollageRenderer` draws; all of it on this device.
@MainActor
final class CollageModel: ObservableObject {
    private struct Seen {
        let image: CGImage
        let cutout: CGImage?
        let colours: [Collage.Colour]
        let photo: Collage.Photo
    }

    let entries: [GalleryEntry]
    /// The photos in the collage.
    @Published private(set) var chosen: Set<String> = []
    @Published private(set) var preview: CGImage?
    @Published private(set) var plan: Collage.Plan?
    @Published private(set) var styles: [Collage.Style] = [.tiles, .prints]
    @Published private(set) var backdrops: [Collage.Backdrop] = [.plain]
    /// Photos still being read, of how many. Nil when there's nothing to wait for.
    @Published private(set) var reading: (done: Int, of: Int)?
    /// Photos that wouldn't load (only in the cloud, and no connection).
    @Published private(set) var unavailable: Set<String> = []
    /// Tapped, waiting for the photo to swap it with.
    @Published private(set) var picked: String?
    @Published private(set) var style: Collage.Style = .tiles
    @Published private(set) var shape: Collage.Shape = .portrait
    @Published private(set) var backdrop: Collage.Backdrop.Kind?

    private var known: [String: Collage.Photo] = [:]
    private var seen: [String: Seen] = [:]
    private var variant = 0
    private var swaps: [(String, String)] = []
    private var loading: Task<Void, Never>?
    private var drawing: Task<Void, Never>?

    private nonisolated static let previewWidth: CGFloat = 1200
    private nonisolated static let previewPixels: CGFloat = 1100

    init(entries: [GalleryEntry]) { self.entries = entries }

    func start() async {
        guard known.isEmpty else { return }
        let entries = entries, store = AppEnvironment.shared.store
        known = await Task.detached(priority: .userInitiated) { Self.known(entries, facts: (try? store.photoFacts()) ?? [:]) }.value
        chosen = Set(Collage.pick(Array(known.values)).map(\.id))
        load()
    }

    /// What search already knows about the photos, before any of them is loaded.
    private nonisolated static func known(_ entries: [GalleryEntry], facts: [String: LibraryStore.PhotoFacts]) -> [String: Collage.Photo] {
        var out: [String: Collage.Photo] = [:]
        for e in entries {
            let fact = facts[e.id]
            let isScreenshot = e.asset?.mediaSubtypes.contains(.photoScreenshot) == true
            out[e.id] = Collage.Photo(id: e.id, date: e.date ?? .distantPast, aspect: 1, score: fact?.score,
                                      isUtility: isScreenshot || fact?.utility == true, things: fact?.things ?? [])
        }
        return out
    }

    func stop() {
        loading?.cancel()
        drawing?.cancel()
    }

    // MARK: - Choices

    func setStyle(_ new: Collage.Style) { change { style = new } }
    func setShape(_ new: Collage.Shape) { change { shape = new } }
    func shuffle() { change { variant += 1 } }

    func setBackdrop(_ new: Collage.Backdrop.Kind) {
        backdrop = new
        draw()
    }

    /// The photos get new places, so earlier swaps mean nothing any more.
    private func change(_ body: () -> Void) {
        body()
        swaps = []
        picked = nil
        draw()
    }

    var canAdd: Bool { chosen.count < Collage.maximumPhotos }

    /// Puts a photo in or takes it out. One always stays.
    func toggle(_ id: String) {
        if chosen.contains(id) {
            guard chosen.count > 1 else { return }
            chosen.remove(id)
        } else {
            guard canAdd else { return }
            unavailable.remove(id)
            chosen.insert(id)
        }
        swaps = []
        picked = nil
        load()
    }

    /// The first tap picks a photo up, the second swaps it with the one tapped.
    func tap(_ id: String) {
        Haptics.selection()
        guard let first = picked else { picked = id; return }
        picked = nil
        guard first != id else { return }
        swaps.append((first, id))
        draw()
    }

    // MARK: - Reading and drawing

    private func load() {
        loading?.cancel()
        let missing = entries.filter { chosen.contains($0.id) && seen[$0.id] == nil }
        guard !missing.isEmpty else { reading = nil; draw(); return }
        reading = (0, missing.count)
        let work = missing.compactMap { entry in known[entry.id].map { (entry: entry, photo: $0) } }
        loading = Task {
            await withTaskGroup(of: (String, Seen?).self) { group in
                // Three at a time: each one holds a decoded photo and Vision's buffers.
                var waiting = work.makeIterator()
                for _ in 0..<3 {
                    if let next = waiting.next() { group.addTask { (next.entry.id, await Self.read(next.entry, next.photo)) } }
                }
                for await (id, result) in group {
                    if Task.isCancelled { return }
                    if let result {
                        seen[id] = result
                    } else {
                        unavailable.insert(id)
                        chosen.remove(id)
                    }
                    reading = (min((reading?.done ?? 0) + 1, missing.count), missing.count)
                    if let next = waiting.next() { group.addTask { (next.entry.id, await Self.read(next.entry, next.photo)) } }
                }
            }
            guard !Task.isCancelled else { return }
            reading = nil
            draw()
        }
    }

    private nonisolated static func read(_ entry: GalleryEntry, _ photo: Collage.Photo) async -> Seen? {
        guard let image = await picture(entry, pixels: previewPixels) else { return nil }
        let look = CollageEye.look(at: image, reading: entry.asset != nil)
        return Seen(image: image, cutout: look.cutout, colours: look.colours,
                    photo: Collage.Photo(id: photo.id, date: photo.date, aspect: Double(image.width) / Double(image.height), score: photo.score,
                                         isUtility: photo.isUtility, things: photo.things, focus: look.focus, subject: look.subject,
                                         faceHeight: look.faceHeight))
    }

    private nonisolated static func picture(_ entry: GalleryEntry, pixels: CGFloat) async -> CGImage? {
        await MemoryStoryView.image(for: entry, maxPixel: pixels)?.uprightCGImage
    }

    private func draw() {
        drawing?.cancel()
        let used = entries.compactMap { chosen.contains($0.id) ? seen[$0.id] : nil }
        guard !used.isEmpty else { plan = nil; preview = nil; return }
        let photos = used.map(\.photo)
        styles = Collage.Style.available(for: photos)
        if !styles.contains(style) { style = .tiles }
        let style = style, shape = shape, variant = variant, swaps = swaps, wanted = backdrop
        let pictures = Dictionary(uniqueKeysWithValues: used.map { ($0.photo.id, $0) })
        drawing = Task {
            let (plan, choices, image) = await Self.make(photos, colours: used.flatMap(\.colours), style: style, shape: shape, variant: variant,
                                                         swaps: swaps, backdrop: wanted, pictures: pictures)
            guard !Task.isCancelled, let image else { return }
            backdrops = choices
            self.plan = plan
            preview = image
        }
    }

    private nonisolated static func make(_ photos: [Collage.Photo], colours: [Collage.Colour], style: Collage.Style, shape: Collage.Shape, variant: Int,
                                         swaps: [(String, String)], backdrop: Collage.Backdrop.Kind?,
                                         pictures: [String: Seen]) async -> (Collage.Plan, [Collage.Backdrop], CGImage?) {
        let choices = Collage.backdrops(for: photos, swatches: Collage.swatches(of: colours))
        var plan = Collage.plan(photos, colours: choices, style: style, shape: shape, variant: variant,
                                backdrop: choices.firstIndex { $0.kind == backdrop } ?? 0)
        for (a, b) in swaps { plan = plan.swapping(a, b, photos: photos) }
        let image = await CollageRenderer.draw(plan, width: previewWidth, variant: variant, behind: behind(photos, pictures)) { piece in
            piece.style == .cutouts ? pictures[piece.id]?.cutout : pictures[piece.id]?.image
        }
        return (plan, choices, image)
    }

    /// The best photo, for the blurred background.
    private nonisolated static func behind(_ photos: [Collage.Photo], _ pictures: [String: Seen]) -> CGImage? {
        photos.max { ($0.score ?? 0) < ($1.score ?? 0) }.flatMap { pictures[$0.id]?.image }
    }

    // MARK: - Saving

    /// Draws the collage at full size and writes it as a new photo: without a place, and nothing about the photos in it.
    func export() async throws -> URL {
        guard let plan else { throw CollageError.failed }
        let byId = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let pictures = seen, variant = variant, photos = chosen.compactMap { seen[$0]?.photo }.sorted { $0.date < $1.date }
        return try await Self.write(plan, variant: variant, photos: photos, pictures: pictures, entries: byId)
    }

    private nonisolated static func write(_ plan: Collage.Plan, variant: Int, photos: [Collage.Photo], pictures: [String: Seen],
                                          entries: [String: GalleryEntry]) async throws -> URL {
        let width = CollageRenderer.exportWidth
        let image = await CollageRenderer.draw(plan, width: width, variant: variant, behind: behind(photos, pictures)) { piece in
            let small = piece.style == .cutouts ? pictures[piece.id]?.cutout : pictures[piece.id]?.image
            // The whole photo's size, from the size of the part that shows.
            let pixels = max(piece.frame.width / piece.crop.width, piece.frame.height / piece.crop.height) * width / plan.canvas.width
            guard pixels > previewPixels, let entry = entries[piece.id], let large = await picture(entry, pixels: min(pixels, 4000)) else { return small }
            return piece.style == .cutouts ? SubjectCutout.cut(from: large)?.0 ?? small : large
        }
        try Task.checkCancellation()
        guard let image else { throw CollageError.failed }
        let folder = try HandOffFiles.makeSafeShareDirectory()
        let file = folder.appendingPathComponent("Collage.jpg")
        guard let out = CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { throw CollageError.failed }
        CGImageDestinationAddImage(out, image, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        guard CGImageDestinationFinalize(out) else {
            try? FileManager.default.removeItem(at: folder)
            throw CollageError.failed
        }
        return file
    }
}

enum CollageError: LocalizedError {
    case failed
    var errorDescription: String? { "The collage couldn't be made. Free up a little space on this \(Device.name) and try again." }
}

/// Makes a collage from chosen photos or a memory: it arrives finished, and everything can be changed.
struct CollageView: View {
    let onClose: () -> Void
    @StateObject private var model: CollageModel
    @State private var working: Task<Void, Never>?
    @State private var share: ShareItems?
    @State private var alert: GalleryAlert?

    /// `onClose` instead of Environment dismiss, which often fails for a fullScreenCover (see `MemoriesView.story`).
    init(_ request: CollageRequest, onClose: @escaping () -> Void) {
        self.onClose = onClose
        _model = StateObject(wrappedValue: CollageModel(entries: request.entries))
    }

    var body: some View {
        NavigationStack {
            layout
                .background(Color.screenBackground)
                .navigationTitle("Collage")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: close) }
                    ToolbarItem(placement: .primaryAction) {
                        Button { run { try await shareCollage() } } label: { Label("Share", systemImage: "square.and.arrow.up") }
                            .disabled(!ready)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { run { try await save() } }
                            .disabled(!ready)
                            .accessibilityHint("Saves the collage to Photos")
                    }
                }
        }
        .task { await model.start() }
        .onDisappear {
            model.stop()
            working?.cancel()
        }
        .alert(item: $alert) { a in Alert(title: Text(a.title), message: Text(a.message)) }
        #if os(iOS)
        .sheet(item: $share) { ActivityView(items: $0.urls, onComplete: $0.cleanup).presentationDetents([.medium, .large]) }
        #endif
    }

    private var ready: Bool { model.preview != nil && model.reading == nil && working == nil }

    @ViewBuilder private var layout: some View {
        #if os(macOS)
        HStack(spacing: 0) {
            canvas.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            ScrollView { controls.padding(20) }.frame(width: 320)
        }
        #else
        VStack(spacing: 12) {
            canvas.padding(.horizontal, 16).padding(.top, 8).frame(maxWidth: .infinity, maxHeight: .infinity)
            controls.padding(.bottom, 8)
        }
        #endif
    }

    // MARK: - The collage

    @ViewBuilder private var canvas: some View {
        if let image = model.preview, let plan = model.plan {
            VStack(spacing: 8) {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(CGFloat(image.width) / CGFloat(image.height), contentMode: .fit)
                    .overlay { pieces(plan) }
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
                    .opacity(model.reading == nil && working == nil ? 1 : 0.6)
                    .overlay { if model.reading != nil || working != nil { ProgressView().controlSize(.large) } }
                    .motion(Motion.standard, value: image)
                Text(model.picked == nil ? "Tap two photos to swap them." : "Now tap the photo to swap it with.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } else if model.chosen.isEmpty, !model.unavailable.isEmpty {
            EmptyStateView(systemImage: "exclamationmark.icloud", title: "These Photos Couldn't Load", message: "Check your connection and try again.")
        } else {
            VStack(spacing: 12) {
                ProgressView()
                if let reading = model.reading { Text("Looking at photo \(min(reading.done + 1, reading.of)) of \(reading.of)").foregroundStyle(.secondary) }
            }
            .font(.subheadline)
        }
    }

    private func pieces(_ plan: Collage.Plan) -> some View {
        GeometryReader { geo in
            let scale = geo.size.width / plan.canvas.width
            ForEach(Array(plan.pieces.enumerated()), id: \.element.id) { index, piece in
                let picked = model.picked == piece.id
                Button { model.tap(piece.id) } label: {
                    RoundedRectangle(cornerRadius: 16 * scale, style: .continuous)
                        .strokeBorder(picked ? Color.accentColor : .clear, lineWidth: 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button(role: .destructive) { model.toggle(piece.id) } label: { Label("Remove from Collage", systemImage: "minus.circle") }
                        .disabled(plan.pieces.count < 2)
                }
                .frame(width: piece.frame.width * scale, height: piece.frame.height * scale)
                .rotationEffect(.radians(piece.angle))
                .position(x: piece.frame.midX * scale, y: piece.frame.midY * scale)
                .accessibilityLabel("Photo \(index + 1) of \(plan.pieces.count)\(date(piece.id))")
                .accessibilityHint(model.picked == nil ? "Picks this photo to swap it" : "Swaps the two photos")
                .accessibilityAddTraits(picked ? .isSelected : [])
            }
        }
    }

    private func date(_ id: String) -> String {
        model.entries.first { $0.id == id }?.date.map { ", \(Format.date($0, style: .long, time: .none))" } ?? ""
    }

    // MARK: - Choices

    private var controls: some View {
        VStack(alignment: .leading, spacing: 14) {
            Group {
                Picker("Style", selection: Binding(get: { model.style }, set: { model.setStyle($0) })) {
                    ForEach(model.styles) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                HStack(spacing: 4) {
                    ForEach(Collage.Shape.allCases) { shapeButton($0) }
                    Spacer(minLength: 8)
                    Button { Haptics.selection(); model.shuffle() } label: { Label("Shuffle", systemImage: "shuffle") }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .disabled(model.preview == nil)
                }
                HStack(spacing: 10) {
                    ForEach(model.backdrops) { backdropButton($0) }
                }
            }
            .padding(.horizontal, sidePadding)
            photos
        }
    }

    private var sidePadding: CGFloat { Device.isMac ? 0 : 16 }

    private func shapeButton(_ shape: Collage.Shape) -> some View {
        let on = model.shape == shape
        let size = shape.canvas, longest = max(size.width, size.height)
        return Button { Haptics.selection(); model.setShape(shape) } label: {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .strokeBorder(lineWidth: 2)
                .frame(width: 22 * size.width / longest, height: 22 * size.height / longest)
                .frame(width: 44, height: 44)
                .background(on ? AnyShapeStyle(Color.accentColor.opacity(0.15)) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(on ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
        .help(shape.title)
        .accessibilityLabel(shape.title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func backdropButton(_ choice: Collage.Backdrop) -> some View {
        let on = model.plan?.backdrop.kind == choice.kind
        return Button { Haptics.selection(); model.setBackdrop(choice.kind) } label: {
            Circle()
                .fill(LinearGradient(colors: [Color(cgColor: choice.from.cg()), Color(cgColor: choice.to.cg())], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay { if choice.kind == .blurred { Image(systemName: "photo").font(.caption).foregroundStyle(.white) } }
                .overlay { Circle().strokeBorder(.primary.opacity(0.15), lineWidth: 1) }
                .frame(width: 34, height: 34)
                .padding(4)
                .overlay { Circle().strokeBorder(on ? Color.accentColor : .clear, lineWidth: 2.5) }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(choice.kind.title)
        .accessibilityLabel("\(choice.kind.title) background")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var photos: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(model.chosen.count) of \(model.entries.count) photos")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, sidePadding)
            #if os(macOS)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 60), spacing: 6)], spacing: 6) { strip }
            #else
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 6) { strip }.padding(.horizontal, sidePadding)
            }
            .frame(height: 60)
            #endif
        }
    }

    private var strip: some View {
        ForEach(Array(model.entries.enumerated()), id: \.element.id) { index, entry in
            let on = model.chosen.contains(entry.id)
            Button { Haptics.selection(); model.toggle(entry.id) } label: { CollageThumb(entry: entry, on: on) }
                .buttonStyle(.plain)
                .disabled(!on && !model.canAdd)
                .accessibilityLabel("Photo \(index + 1) of \(model.entries.count)\(date(entry.id))")
                .accessibilityValue(on ? "In the collage" : model.unavailable.contains(entry.id) ? "Couldn't load" : "Not in the collage")
                .accessibilityAddTraits(on ? .isSelected : [])
        }
    }

    // MARK: - Actions

    private func close() {
        working?.cancel()
        onClose()
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        working = Task {
            defer { working = nil }
            do {
                try await work()
            } catch is CancellationError {
                // Closed while it was drawn.
            } catch {
                Haptics.error()
                alert = GalleryAlert(title: "Couldn't Finish the Collage", message: error.localizedDescription)
            }
        }
    }

    private func save() async throws {
        let file = try await model.export()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        try await AppEnvironment.shared.photos.addPhoto(at: file)
        Haptics.success()
        onClose()
        ToastCenter.shared.show(.success, "Collage saved to Photos")
    }

    private func shareCollage() async throws {
        let file = try await model.export()
        let folder = file.deletingLastPathComponent()
        #if os(macOS)
        MacActions.share([file])
        #else
        share = ShareItems(urls: [file]) { try? FileManager.default.removeItem(at: folder) }
        #endif
    }
}

private struct CollageThumb: View {
    let entry: GalleryEntry
    let on: Bool
    @State private var image: PlatformImage?

    var body: some View {
        Color.tileBackground
            .overlay { if let image { Image(platformImage: image).resizable().scaledToFill() } }
            .frame(width: 60, height: 60)
            .opacity(on ? 1 : 0.45)
            .overlay(alignment: .bottomTrailing) {
                if on {
                    Image(systemName: "checkmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Color.accentColor)
                        .padding(4)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
            .task(id: entry.id) { for await img in ThumbnailPipeline.shared.images(for: entry, pixels: 180) { image = img } }
    }
}

private extension PlatformImage {
    /// The pixels the way the photo is shown.
    var uprightCGImage: CGImage? {
        #if os(macOS)
        return cgImageValue
        #else
        if imageOrientation == .up { return cgImage }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let pixels = CGSize(width: size.width * scale, height: size.height * scale)
        return UIGraphicsImageRenderer(size: pixels, format: format).image { _ in draw(in: CGRect(origin: .zero, size: pixels)) }.cgImage
        #endif
    }
}
