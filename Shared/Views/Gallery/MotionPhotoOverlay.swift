import SwiftUI
import AVFoundation
import LelvoCore
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Over a cloud photo in the viewer: when it is an Android Motion Photo, a MOTION badge like Android's that plays its
/// video once on top of the photo. Nothing is added for any other photo.
struct MotionPhotoOverlay: View {
    let item: MediaItem
    var chromeHidden = false
    var zoomed = false
    /// Turns true when the original replaces a smaller copy, which is checked again then.
    var originalShown = false
    @State private var video: URL?
    @State private var player: AVPlayer?

    var body: some View {
        MotionPhotoSurface(player: player, showsBadge: video != nil && !chromeHidden && !zoomed, onPlay: play)
            .task(id: originalShown) {
                if video == nil { video = await MotionVideos.video(for: item) }
            }
            .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)) { note in
                if let ended = note.object as? AVPlayerItem, ended === player?.currentItem { stop() }
            }
            .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification)) { note in
                if let failed = note.object as? AVPlayerItem, failed === player?.currentItem { stop() }
            }
            // The video fills the page; the photo under it is zoomed in, so the two would no longer match.
            .onChange(of: zoomed) { _, now in if now { stop() } }
            .onDisappear { stop() }
    }

    private func play() {
        guard let video else { return }
        stop()
        let player = AVPlayer(url: video)
        self.player = player
        player.play()
    }

    private func stop() {
        player?.pause()
        player = nil
    }
}

#if os(iOS)
/// The video layer and the badge, placed where a Live Photo has its LIVE badge. Touches anywhere else go through to
/// the photo, so tapping, zooming and swiping work as before.
private struct MotionPhotoSurface: UIViewRepresentable {
    let player: AVPlayer?
    let showsBadge: Bool
    let onPlay: () -> Void

    final class Container: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer? { layer as? AVPlayerLayer }
        let badge = UIButton()
        var onPlay: () -> Void = {}

        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            let hit = super.hitTest(point, with: event)
            return hit === self ? nil : hit
        }
    }

    func makeUIView(context: Context) -> Container {
        let container = Container()
        container.backgroundColor = .clear
        container.playerLayer?.videoGravity = .resizeAspect
        var style = UIButton.Configuration.plain()
        style.image = UIImage(systemName: "livephoto.play")
        style.title = "MOTION"
        style.imagePadding = 4
        style.baseForegroundColor = .white
        style.background.backgroundColor = UIColor.black.withAlphaComponent(0.4)
        style.background.cornerRadius = 12
        style.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8)
        let badge = container.badge
        badge.configuration = style
        badge.isHidden = true
        badge.accessibilityLabel = "Play Motion Photo"
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.addAction(UIAction { [weak container] _ in container?.onPlay() }, for: .touchUpInside)
        container.addSubview(badge)
        NSLayoutConstraint.activate([
            badge.leadingAnchor.constraint(equalTo: container.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            badge.topAnchor.constraint(equalTo: container.safeAreaLayoutGuide.topAnchor, constant: 64)
        ])
        return container
    }

    func updateUIView(_ container: Container, context: Context) {
        container.onPlay = onPlay
        container.badge.isHidden = !showsBadge
        if container.playerLayer?.player !== player { container.playerLayer?.player = player }
    }

    /// Always exactly the space offered (the page).
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Container, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}
#else
private struct MotionPhotoSurface: View {
    let player: AVPlayer?
    let showsBadge: Bool
    let onPlay: () -> Void
    @State private var hovering = false

    var body: some View {
        MotionVideoLayer(player: player)
            .allowsHitTesting(false)
            .overlay(alignment: .topLeading) {
                if showsBadge {
                    Button(action: onPlay) {
                        Label("MOTION", systemImage: "livephoto")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(.black.opacity(hovering ? 0.6 : 0.4), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .onHover { inside in
                        hovering = inside
                        if inside { onPlay() }
                    }
                    .help("Point here to play the Motion Photo")
                    .accessibilityLabel("Play Motion Photo")
                    .padding(16)
                }
            }
    }
}

private struct MotionVideoLayer: NSViewRepresentable {
    let player: AVPlayer?

    final class LayerView: NSView {
        let playerLayer = AVPlayerLayer()

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            playerLayer.videoGravity = .resizeAspect
            layer?.addSublayer(playerLayer)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            playerLayer.frame = bounds
            CATransaction.commit()
        }
    }

    func makeNSView(context: Context) -> LayerView { LayerView() }

    func updateNSView(_ view: LayerView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
    }
}
#endif
