import UIKit
import VisionKit

/// Touch and hold a person, a pet or a thing in a photo, and it lifts out, like in Photos: Apple's own gesture, glow and
/// menu, on this iPhone only. Looking starts once the photo has been on screen for a moment, so swiping past costs nothing.
@MainActor
final class SubjectLift {
    private static let analyzer = ImageAnalyzer()

    private let interaction = ImageAnalysisInteraction()
    private weak var image: UIImage?
    private var looking: Task<Void, Never>?
    /// Where they are, as parts of the view's size, so that turning the iPhone changes nothing.
    private var boxes: [CGRect] = []

    func attach(to view: UIImageView) {
        guard ImageAnalyzer.isSupported else { return }
        interaction.preferredInteractionTypes = .imageSubject
        view.addInteraction(interaction)
    }

    /// Nil for a photo that isn't on screen, or that nobody may be lifted from.
    func look(at new: UIImage?) {
        guard ImageAnalyzer.isSupported, new !== image else { return }
        image = new
        looking?.cancel()
        interaction.analysis = nil
        boxes = []
        guard let new else { return }
        looking = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled,
                  let analysis = try? await Self.analyzer.analyze(new, configuration: ImageAnalyzer.Configuration(.visualLookUp)),
                  !Task.isCancelled, let self else { return }
            interaction.analysis = analysis
            let subjects = await interaction.subjects
            guard !Task.isCancelled, let size = interaction.view?.bounds.size, size.width > 0, size.height > 0 else { return }
            boxes = subjects.map(\.bounds).map {
                CGRect(x: $0.minX / size.width, y: $0.minY / size.height, width: $0.width / size.width, height: $0.height / size.height)
            }
        }
    }

    /// Whether holding here lifts somebody or something out.
    func hasSubject(at point: CGPoint, in size: CGSize) -> Bool {
        guard size.width > 0, size.height > 0 else { return false }
        return boxes.contains { $0.contains(CGPoint(x: point.x / size.width, y: point.y / size.height)) }
    }
}
