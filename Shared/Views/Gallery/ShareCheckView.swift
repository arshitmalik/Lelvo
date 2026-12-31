import CoreGraphics
import ImageIO
import LelvoCore
import SwiftUI
import UniformTypeIdentifiers

/// Looks at a photo before it is shared and shows what others could read or recognise in it.
@MainActor
final class ShareCheckModel: ObservableObject {
    enum State: Equatable { case loading, ready, failed(String) }

    let entry: GalleryEntry
    @Published private(set) var state: State = .loading
    @Published private(set) var preview: CGImage?
    @Published private(set) var spots: [ShareCheck.Spot] = []
    @Published private(set) var covered: Set<Int> = []
    @Published private(set) var style: ShareCheckEye.Cover = .blur

    private var image: CGImage?
    private var small: CGImage?
    private var drawing: Task<Void, Never>?

    /// The shared copy is at most this long: sharp on any screen, and a 48 MP photo still fits in memory.
    private nonisolated static let longest = 4096
    private nonisolated static let previewLongest: CGFloat = 1600

    init(entry: GalleryEntry) { self.entry = entry }

    /// Photos only in the cloud aren't read: Telegram's terms don't allow machine learning on what comes from there. They
    /// can still be covered by hand.
    var isRead: Bool { entry.asset != nil }

    func start() async {
        guard image == nil else { return }
        do {
            let file = try await GalleryActions.shareableFile(for: entry)
            let reading = isRead
            let result = await Task.detached(priority: .userInitiated) { () -> (CGImage, CGImage, [ShareCheck.Spot])? in
                defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
                guard let image = Self.decode(file, longest: Self.longest) else { return nil }
                return (image, Self.scaled(image) ?? image, reading ? ShareCheckEye.look(at: image) : [])
            }.value
            try Task.checkCancellation()
            guard let result else { throw ShareCheckError.unreadable }
            (image, small, spots) = result
            covered = Set(spots.filter { $0.kind.isCoveredAtFirst }.map(\.id))
            state = .ready
            draw()
        } catch is CancellationError {
            // Closed while it was loading.
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    // MARK: - Choices

    /// What was found, each kind once, in the order that matters.
    var kinds: [(kind: ShareCheck.Kind, count: Int)] {
        ShareCheck.Kind.allCases.compactMap { kind in
            let count = spots.filter { $0.kind == kind }.count
            return count > 0 ? (kind, count) : nil
        }
    }

    func isCovered(_ kind: ShareCheck.Kind) -> Bool { spots.contains { $0.kind == kind } && spots.allSatisfy { $0.kind != kind || covered.contains($0.id) } }

    func toggle(_ kind: ShareCheck.Kind) {
        let ids = spots.filter { $0.kind == kind }.map(\.id)
        if isCovered(kind) { covered.subtract(ids) } else { covered.formUnion(ids) }
        draw()
    }

    /// A place marked by hand goes away again; one that was found stays in the list.
    func toggle(_ spot: ShareCheck.Spot) {
        if covered.contains(spot.id) { covered.remove(spot.id) } else { covered.insert(spot.id) }
        if spot.kind == .marked { spots.removeAll { $0.id == spot.id } }
        draw()
    }

    func mark(_ box: CGRect) {
        let inside = box.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard inside.width > 0.01, inside.height > 0.01 else { return }
        let spot = ShareCheck.Spot(id: (spots.map(\.id).max() ?? -1) + 1, kind: .marked, box: inside)
        spots.append(spot)
        covered.insert(spot.id)
        draw()
    }

    func setStyle(_ new: ShareCheckEye.Cover) {
        style = new
        draw()
    }

    private var chosen: [ShareCheck.Spot] { spots.filter { covered.contains($0.id) } }

    private func draw() {
        drawing?.cancel()
        guard let small else { return }
        let chosen = chosen, style = style
        drawing = Task {
            let image = await Task.detached(priority: .userInitiated) { ShareCheckEye.cover(small, spots: chosen, with: style) }.value
            guard !Task.isCancelled else { return }
            preview = image
        }
    }

    /// The covered photo as a new JPEG: only pixels, no place, date or camera, and no trace of what is under the covers.
    func export() async throws -> URL {
        guard let image else { throw ShareCheckError.unreadable }
        let chosen = chosen, style = style
        return try await Task.detached(priority: .userInitiated) {
            guard let covered = ShareCheckEye.cover(image, spots: chosen, with: style) else { throw ShareCheckError.unwritable }
            let folder = try HandOffFiles.makeSafeShareDirectory()
            let file = folder.appendingPathComponent("Photo.jpg")
            guard let out = CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { throw ShareCheckError.unwritable }
            CGImageDestinationAddImage(out, covered, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
            guard CGImageDestinationFinalize(out) else {
                try? FileManager.default.removeItem(at: folder)
                throw ShareCheckError.unwritable
            }
            return file
        }.value
    }

    private nonisolated static func decode(_ file: URL, longest: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: longest
        ] as CFDictionary)
    }

    private nonisolated static func scaled(_ image: CGImage) -> CGImage? {
        let ratio = min(1, previewLongest / CGFloat(max(image.width, image.height)))
        guard ratio < 1, let space = image.colorSpace.flatMap({ $0.model == .rgb ? $0 : nil }) ?? CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: Int(CGFloat(image.width) * ratio), height: Int(CGFloat(image.height) * ratio), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
        return ctx.makeImage()
    }
}

enum ShareCheckError: LocalizedError {
    case unreadable, unwritable
    var errorDescription: String? {
        switch self {
        case .unreadable: return "This photo can't be opened here."
        case .unwritable: return "The covered copy couldn't be made. Free up a little space on this \(Device.name) and try again."
        }
    }
}

/// Check Before Sharing: the photo with what was found covered, one tap to change each cover, then the share sheet.
struct ShareCheckView: View {
    let onClose: () -> Void
    @StateObject private var model: ShareCheckModel
    @State private var working: Task<Void, Never>?
    @State private var share: ShareItems?
    @State private var alert: GalleryAlert?
    /// The place being drawn with the finger, 0…1.
    @State private var drawn: CGRect?

    init(_ entry: GalleryEntry, onClose: @escaping () -> Void) {
        self.onClose = onClose
        _model = StateObject(wrappedValue: ShareCheckModel(entry: entry))
    }

    var body: some View {
        NavigationStack {
            content
                .background(Color.screenBackground)
                .navigationTitle("Check Before Sharing")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { working?.cancel(); onClose() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Share", action: shareCopy).disabled(model.state != .ready || working != nil)
                    }
                }
        }
        .task { await model.start() }
        .onDisappear { working?.cancel() }
        .alert(item: $alert) { a in Alert(title: Text(a.title), message: Text(a.message)) }
        #if os(iOS)
        .sheet(item: $share) { ActivityView(items: $0.urls, onComplete: $0.cleanup).presentationDetents([.medium, .large]) }
        #endif
    }

    @ViewBuilder private var content: some View {
        switch model.state {
        case .loading:
            VStack(spacing: 12) {
                ProgressView()
                Text(model.isRead ? "Checking this photo" : "Loading this photo").font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let reason):
            EmptyStateView(systemImage: "photo.badge.exclamationmark", title: "Can't Check This Photo", message: reason)
        case .ready:
            VStack(spacing: 14) {
                photo.padding(.horizontal, 16).padding(.top, 8).frame(maxWidth: .infinity, maxHeight: .infinity)
                controls.padding(.bottom, 12)
            }
        }
    }

    // MARK: - Photo

    @ViewBuilder private var photo: some View {
        if let image = model.preview {
            Image(decorative: image, scale: 1)
                .resizable()
                .aspectRatio(CGFloat(image.width) / CGFloat(image.height), contentMode: .fit)
                .overlay { marks }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay { if working != nil { ProgressView().controlSize(.large) } }
        } else {
            ProgressView()
        }
    }

    private var marks: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 10)
                        .onChanged { drawn = place($0, in: geo.size) }
                        .onEnded { value in
                            drawn = nil
                            Haptics.selection()
                            model.mark(place(value, in: geo.size))
                        })
                ForEach(model.spots) { mark($0, in: geo.size) }
                if let drawn {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(.white.opacity(0.35))
                        .overlay { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.white, lineWidth: 2) }
                        .frame(width: drawn.width * geo.size.width, height: drawn.height * geo.size.height)
                        .offset(x: drawn.minX * geo.size.width, y: drawn.minY * geo.size.height)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private func place(_ value: DragGesture.Value, in size: CGSize) -> CGRect {
        let a = value.startLocation, b = value.location
        return CGRect(x: min(a.x, b.x) / size.width, y: min(a.y, b.y) / size.height, width: abs(a.x - b.x) / size.width, height: abs(a.y - b.y) / size.height)
    }

    private func mark(_ spot: ShareCheck.Spot, in size: CGSize) -> some View {
        let on = model.covered.contains(spot.id)
        let points = ShareCheck.cover(spot, in: size)
        let box = ShareCheck.Spot(id: 0, kind: spot.kind, corners: points).box
        // Easy to hit, however small the text is.
        let width = max(box.width, 32), height = max(box.height, 32)
        return Button { Haptics.selection(); model.toggle(spot) } label: {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(on ? .clear : .yellow, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                .shadow(color: .black.opacity(on ? 0 : 0.6), radius: 1)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(width: width, height: height)
        .offset(x: box.midX - width / 2, y: box.midY - height / 2)
        .accessibilityLabel(spot.kind.title(count: 1))
        .accessibilityValue(on ? "Covered" : "Visible")
        .accessibilityHint(on ? "Shows it again" : "Covers it")
    }

    // MARK: - Choices

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !model.kinds.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) { ForEach(model.kinds, id: \.kind) { chip($0.kind, $0.count) } }.padding(.horizontal, 16)
                }
            }
            Group {
                Text(advice).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Picker("Cover with", selection: Binding(get: { model.style }, set: { model.setStyle($0) })) {
                    ForEach(ShareCheckEye.Cover.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            .padding(.horizontal, 16)
        }
    }

    private var advice: String {
        if !model.isRead { return "This photo is only in your library, so Lelvo doesn't read it. Drag over anything you want to cover." }
        if model.kinds.isEmpty { return "Nothing found. The check can miss things, so look for yourself too. Drag over anything you want to cover." }
        return "Tap a cover to change it, or drag over anything else. The check can miss things, so look for yourself too."
    }

    private func chip(_ kind: ShareCheck.Kind, _ count: Int) -> some View {
        let on = model.isCovered(kind)
        return Button { Haptics.selection(); model.toggle(kind) } label: {
            Label(kind.title(count: count), systemImage: on ? "eye.slash.fill" : "eye")
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
                .background(on ? AnyShapeStyle(Color.accentColor.opacity(0.16)) : AnyShapeStyle(.quaternary.opacity(0.6)), in: Capsule())
                .foregroundStyle(on ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary))
        }
        .buttonStyle(.plain)
        .accessibilityValue(on ? "Covered" : "Visible")
    }

    private func shareCopy() {
        working = Task {
            defer { working = nil }
            do {
                let file = try await model.export()
                #if os(macOS)
                MacActions.share([file])
                #else
                let folder = file.deletingLastPathComponent()
                share = ShareItems(urls: [file]) { try? FileManager.default.removeItem(at: folder) }
                #endif
            } catch {
                Haptics.error()
                alert = GalleryAlert(title: "Can't Share", message: error.localizedDescription)
            }
        }
    }
}
