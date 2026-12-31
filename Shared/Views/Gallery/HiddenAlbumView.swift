import SwiftUI
import Photos
import LelvoCore

/// Photos hidden in Photos that are in the backup, behind Face ID, like Photos' Hidden album. Only for looking: hiding,
/// unhiding and deleting stay in Photos. Off until turned on in More options. Leaving it, or Lelvo, locks it again.
struct HiddenAlbumView: View {
    @State private var unlocked = false
    @State private var unlocking = false
    @State private var authError: String?
    @State private var didAutoPrompt = false
    @State private var entries: [GalleryEntry]?
    @State private var openId: String?
    @State private var reloadTask: Task<Void, Never>?
    @Environment(\.scenePhase) private var scenePhase

    private let columns = [GridItem(.adaptive(minimum: 104, maximum: 180), spacing: 2)]

    var body: some View {
        Group {
            if !unlocked {
                lockedView
            } else if let entries {
                if entries.isEmpty {
                    ContentUnavailableView("No Hidden Photos", systemImage: "eye.slash",
                                           description: Text("Photos you hide in Photos show here once they're backed up."))
                } else {
                    grid(entries)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .modifier(HiddenPrivacyCover(active: unlocked))
        #if os(macOS)
        .overlay {
            if unlocked, openId != nil, let entries {
                MacViewer(entries: entries, currentId: $openId) { openId = nil }
                    .modifier(HiddenPrivacyCover(active: true))
            }
        }
        #else
        .fullScreenCover(isPresented: Binding(get: { openId != nil && unlocked }, set: { if !$0 { openId = nil } })) {
            if let openId, let entries {
                ViewerView(entries: entries, startId: openId)
                    .modifier(HiddenPrivacyCover(active: true))
            }
        }
        #endif
        .navigationTitle("Hidden")
        .inlineNavigationTitle()
        .task {
            // Photos' Hidden album asks as soon as it opens.
            guard !unlocked, !didAutoPrompt, BiometricGate.canEvaluate else { return }
            didAutoPrompt = true
            await unlock()
        }
        .onReceive(NotificationCenter.default.publisher(for: LibraryStore.didChange)) { _ in
            guard unlocked else { return }
            reloadTask?.cancel()
            reloadTask = Task {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled else { return }
                await reload()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // Not on .inactive: Face ID itself makes the app inactive.
            if phase == .background { lock() }
        }
        .onDisappear {
            #if os(macOS)
            lock()
            #else
            // Opening a photo covers this screen; that isn't leaving it.
            if openId == nil { lock() }
            #endif
        }
    }

    private var lockedView: some View {
        ContentUnavailableView {
            Label("Hidden", systemImage: "eye.slash")
        } description: {
            Text(BiometricGate.canEvaluate
                 ? "Unlock with \(BiometricGate.biometryTitle) to view hidden photos."
                 : "Set a passcode on this \(Device.name) to view hidden photos.")
        } actions: {
            if BiometricGate.canEvaluate {
                Button {
                    Task { await unlock() }
                } label: {
                    if unlocking { ProgressView() } else { Text("Unlock with \(BiometricGate.biometryTitle)") }
                }
                .buttonStyle(.borderedProminent)
                .disabled(unlocking)
            }
            if let authError {
                Text(authError).font(.footnote).foregroundStyle(DS.ColorToken.destructive)
            }
        }
    }

    private func grid(_ entries: [GalleryEntry]) -> some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(entries) { entry in
                    if let item = entry.item {
                        Button { openId = entry.id } label: { HiddenTile(item: item) }
                            .buttonStyle(.plain)
                    }
                }
            }
        }
        .accessibilityIdentifier("hiddenGrid")
    }

    private func unlock() async {
        guard !unlocking else { return }
        unlocking = true
        authError = nil
        defer { unlocking = false }
        do {
            try await BiometricGate.unlock(reason: "View hidden photos")
            unlocked = true
            Haptics.success()
            await reload()
        } catch BiometricGate.Failure.cancelled {
            // Quiet: the Unlock button stays.
        } catch {
            authError = (error as? LocalizedError)?.errorDescription ?? "Couldn't unlock. Try again."
            Haptics.error()
        }
    }

    private func lock() {
        reloadTask?.cancel()
        let seen = entries?.compactMap(\.item) ?? []
        unlocked = false
        didAutoPrompt = false
        entries = nil
        openId = nil
        guard !seen.isEmpty else { return }
        Task.detached(priority: .utility) { Self.forget(seen) }
    }

    private func reload() async {
        let found = await Task.detached(priority: .userInitiated) { () -> [GalleryEntry] in
            let backup = ((try? AppEnvironment.shared.store.items(status: .backedUp)) ?? []).filter { $0.hidden == true }
            // Without "include hidden", Photos answers only with the ones that aren't hidden there any more.
            var shown = Set<String>()
            if PhotoLibraryService.hasAccess {
                PHAsset.fetchAssets(withLocalIdentifiers: backup.compactMap(\.localIdentifier), options: nil)
                    .enumerateObjects { asset, _, _ in shown.insert(asset.localIdentifier) }
            }
            return HiddenAlbum.items(in: backup, shownInPhotos: shown)
                .map { GalleryEntry(id: "cloud-\($0.id)", date: $0.creationDate, asset: nil, item: $0) }
        }.value
        // Locked meanwhile: nothing may appear behind the lock.
        guard unlocked else { return }
        entries = found
        if let openId, !found.contains(where: { $0.id == openId }) { self.openId = nil }
    }

    /// Looking at a photo keeps it on this device for a while. Hidden ones don't stay behind, as with Locked Folder.
    nonisolated private static func forget(_ items: [MediaItem]) {
        let env = AppEnvironment.shared
        for item in items {
            env.thumbnailCache.remove(CloudMediaService.thumbnailKey(item))
            for role in ["o", "d", "e", "pv", "sp"] { env.originalsCache.remove(CloudMediaService.originalKey(item, role: role)) }
        }
        env.reader.forgetCaches()
    }
}

extension GalleryEntry {
    /// A photo that only the Hidden album shows. It can be looked at, and nothing else.
    var isHiddenBackup: Bool { asset == nil && item?.hidden == true }
}

private struct HiddenTile: View {
    let item: MediaItem
    @State private var image: PlatformImage?

    var body: some View {
        Color.tileBackground
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image { Image(platformImage: image).resizable().scaledToFill() }
            }
            .clipped()
            .overlay(alignment: .bottomTrailing) {
                if item.kind == .video {
                    Image(systemName: "video.fill")
                        .font(.caption2)
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.6), radius: 2)
                        .padding(5)
                }
            }
            .contentShape(Rectangle())
            .task(id: item.id) { image = try? await AppEnvironment.shared.media.thumbnail(for: item) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(item.kind == .video ? "Video" : "Photo"), \(Format.date(item.creationDate, style: .long, time: .short))")
            .accessibilityAddTraits(.isButton)
    }
}

/// Covers the photos the moment Lelvo isn't in front, so the app switcher never shows them.
private struct HiddenPrivacyCover: ViewModifier {
    let active: Bool
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .overlay {
                if active, scenePhase != .active {
                    ZStack {
                        Rectangle().fill(.ultraThickMaterial)
                        Image(systemName: "eye.slash").font(.largeTitle).foregroundStyle(.secondary)
                    }
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
                }
            }
            .animation(nil, value: scenePhase)
    }
}
