import CoreGraphics
import ImageIO
import LelvoCore
import Photos
import SwiftUI
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#endif

/// The photo a sticker is made from.
struct StickerRequest: Identifiable {
    var id: String { entry.id }
    let entry: GalleryEntry
    let asset: PHAsset

    /// Only photos on this device: Lelvo doesn't look at the pictures in photos that are only in the cloud. Nothing from
    /// the Locked Folder.
    @MainActor init?(_ entry: GalleryEntry) {
        guard let asset = entry.asset, !entry.isVideo, entry.item?.locked != true, !LockedFolderStore.shared.hidesFromTimeline(entry) else { return nil }
        self.entry = entry
        self.asset = asset
    }
}

/// Finds the people and things in a photo, and cuts out the ones picked. All of it on this device.
@MainActor
final class StickerModel: ObservableObject {
    enum Stage: Equatable { case looking, ready, nothing, unavailable }

    /// The sticker, and where it lies on the photo (0…1 from the top left corner).
    struct Cut {
        let image: CGImage
        let frame: CGRect
    }

    let asset: PHAsset
    @Published private(set) var stage = Stage.looking
    @Published private(set) var photo: CGImage?
    @Published private(set) var cut: Cut?
    @Published private(set) var isCutting = false
    @Published private(set) var canPick = false
    @Published var hasOutline = true { didSet { if hasOutline != oldValue { make() } } }

    private var subjects: SubjectCutout?
    private var picked = IndexSet()
    private var work: Task<Void, Never>?

    /// Large enough to print on a mug, small enough for every chat app.
    private nonisolated static let pixels: CGFloat = 2048

    init(asset: PHAsset) { self.asset = asset }

    func start() async {
        guard photo == nil else { return }
        stage = .looking
        let size = CGSize(width: Self.pixels, height: Self.pixels)
        guard let image = await AppEnvironment.shared.photos.image(for: asset, targetSize: size)?.uprightCGImage else {
            if !Task.isCancelled { stage = .unavailable }
            return
        }
        photo = image
        guard let found = await Task.detached(priority: .userInitiated, operation: { SubjectCutout(image) }).value else {
            stage = .nothing
            return
        }
        subjects = found
        picked = found.main
        canPick = found.all.count > 1
        make()
    }

    func stop() { work?.cancel() }

    /// Puts the person or thing at this point of the photo on the sticker, or takes it off. One always stays.
    func tap(_ point: CGPoint) {
        guard canPick, let one = subjects?.one(at: point) else { return }
        if picked.contains(one) {
            guard picked.count > 1 else { return }
            picked.remove(one)
        } else {
            picked.insert(one)
        }
        Haptics.selection()
        make()
    }

    private func make() {
        guard let subjects else { return }
        work?.cancel()
        isCutting = true
        let picked = picked, hasOutline = hasOutline
        work = Task {
            let made = await Task.detached(priority: .userInitiated) { Self.make(subjects, picked, hasOutline) }.value
            guard !Task.isCancelled else { return }
            isCutting = false
            cut = made
            stage = made == nil ? .nothing : .ready
        }
    }

    private nonisolated static func make(_ subjects: SubjectCutout, _ picked: IndexSet, _ hasOutline: Bool) -> Cut? {
        guard let (cut, box) = subjects.cut(picked) else { return nil }
        guard hasOutline else { return Cut(image: cut, frame: box) }
        let line = max(4, (CGFloat(max(cut.width, cut.height)) * 0.014).rounded())
        guard let sticker = SubjectCutout.sticker(cut, line: line) else { return Cut(image: cut, frame: box) }
        let room = CGSize(width: line * 2 / CGFloat(subjects.image.width), height: line * 2 / CGFloat(subjects.image.height))
        return Cut(image: sticker, frame: box.insetBy(dx: -room.width, dy: -room.height))
    }

    /// A PNG, because it keeps the clear background. Without a place, and nothing about the photo it came from.
    func export() async throws -> URL {
        guard let image = cut?.image else { throw StickerError.failed }
        return try await Task.detached(priority: .userInitiated) {
            let folder = try HandOffFiles.makeSafeShareDirectory()
            let file = folder.appendingPathComponent("Sticker.png")
            guard let out = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw StickerError.failed }
            CGImageDestinationAddImage(out, image, nil)
            guard CGImageDestinationFinalize(out) else {
                try? FileManager.default.removeItem(at: folder)
                throw StickerError.failed
            }
            return file
        }.value
    }
}

enum StickerError: LocalizedError {
    case failed
    var errorDescription: String? { "The sticker couldn't be made. Free up a little space on this \(Device.name) and try again." }
}

/// Lifts a person, a pet or a thing out of a photo as a sticker with a clear background.
struct StickerView: View {
    let onClose: () -> Void
    @StateObject private var model: StickerModel
    @State private var working: Task<Void, Never>?
    @State private var share: ShareItems?
    @State private var alert: GalleryAlert?
    /// What was just done, shown on its button for a moment.
    @State private var done: Done?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Done { case copied, saved }

    init(_ request: StickerRequest, onClose: @escaping () -> Void) {
        self.onClose = onClose
        _model = StateObject(wrappedValue: StickerModel(asset: request.asset))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                canvas.frame(maxWidth: .infinity, maxHeight: .infinity)
                if model.cut != nil { controls }
            }
            .padding(16)
            .background(Color.screenBackground)
            .navigationTitle("Sticker")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done", action: onClose) }
                ToolbarItem(placement: .primaryAction) {
                    Button { run { try await shareSticker() } } label: { Label("Share", systemImage: "square.and.arrow.up") }
                        .disabled(!ready)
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

    private var ready: Bool { model.stage == .ready && !model.isCutting && working == nil }

    @ViewBuilder private var canvas: some View {
        switch model.stage {
        case .nothing:
            EmptyStateView(systemImage: "person.crop.rectangle", title: "Nothing Stands Out in This Photo",
                           message: "Stickers work best with a person, a pet or a thing in front of a calm background.")
        case .unavailable:
            EmptyStateView(systemImage: "exclamationmark.icloud", title: "This Photo Couldn't Load", message: "Check your connection and try again.")
        case .looking, .ready:
            if let photo = model.photo {
                picture(photo)
            } else {
                ProgressView().controlSize(.large)
            }
        }
    }

    /// The photo fades back and the sticker rises off it.
    private func picture(_ photo: CGImage) -> some View {
        Image(decorative: photo, scale: 1)
            .resizable()
            .opacity(model.cut == nil ? 1 : 0.22)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                GeometryReader { geo in
                    if let cut = model.cut {
                        Image(decorative: cut.image, scale: 1)
                            .resizable()
                            .frame(width: cut.frame.width * geo.size.width, height: cut.frame.height * geo.size.height)
                            .shadow(color: .black.opacity(0.3), radius: 8, y: 5)
                            .position(x: cut.frame.midX * geo.size.width, y: cut.frame.midY * geo.size.height)
                            .transition(reduceMotion ? .opacity : .scale(scale: 0.94).combined(with: .opacity))
                            .opacity(model.isCutting ? 0.6 : 1)
                    }
                }
            }
            .overlay { if model.stage == .looking || model.isCutting { ProgressView().controlSize(.large) } }
            .overlay {
                GeometryReader { geo in
                    Color.clear.contentShape(Rectangle())
                        .onTapGesture { model.tap(CGPoint(x: $0.x / geo.size.width, y: $0.y / geo.size.height)) }
                }
                .allowsHitTesting(model.canPick)
            }
            .aspectRatio(CGFloat(photo.width) / CGFloat(photo.height), contentMode: .fit)
            .animation(reduceMotion ? nil : .spring(duration: 0.45, bounce: 0.3), value: model.cut == nil)
            .accessibilityElement()
            .accessibilityLabel(model.cut == nil ? "Photo" : "Sticker")
    }

    private var controls: some View {
        VStack(spacing: 14) {
            if model.canPick {
                Text("Tap a person or thing to add it or take it off.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Toggle("White outline", isOn: $model.hasOutline).fixedSize()
            HStack(spacing: 12) {
                Button { run { try await copy() } } label: { label(done == .copied ? "Copied" : "Copy", done == .copied ? "checkmark" : "doc.on.clipboard") }
                    .buttonStyle(.borderedProminent)
                Button { run { try await save() } } label: { label(done == .saved ? "Saved" : "Save", done == .saved ? "checkmark" : "square.and.arrow.down") }
                    .buttonStyle(.bordered)
                    .accessibilityHint("Saves the sticker to Photos")
            }
            .controlSize(.large)
            .frame(maxWidth: 420)
            .disabled(!ready)
        }
    }

    private func label(_ title: String, _ symbol: String) -> some View {
        Label(title, systemImage: symbol).frame(maxWidth: .infinity)
    }

    // MARK: - Actions

    private func show(_ what: Done) {
        Haptics.success()
        done = what
        Task {
            try? await Task.sleep(for: .seconds(2))
            if done == what { done = nil }
        }
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        working = Task {
            defer { working = nil }
            do {
                try await action()
            } catch is CancellationError {
                // Closed while it was written.
            } catch {
                Haptics.error()
                alert = GalleryAlert(title: "Couldn't Finish the Sticker", message: error.localizedDescription)
            }
        }
    }

    private func copy() async throws {
        let file = try await model.export()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let data = try Data(contentsOf: file)
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(data, forType: .png)
        #else
        UIPasteboard.general.setData(data, forPasteboardType: UTType.png.identifier)
        #endif
        show(.copied)
    }

    private func save() async throws {
        let file = try await model.export()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        try await AppEnvironment.shared.photos.addPhoto(at: file)
        show(.saved)
    }

    private func shareSticker() async throws {
        let file = try await model.export()
        let folder = file.deletingLastPathComponent()
        #if os(macOS)
        MacActions.share([file])
        #else
        share = ShareItems(urls: [file]) { try? FileManager.default.removeItem(at: folder) }
        #endif
    }
}
