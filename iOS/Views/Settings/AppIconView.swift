import SwiftUI

/// The icons in the asset catalog, drawn by `Scripts/brand-assets.py`. The first is the one Lelvo installs with.
enum AppIconChoice: String, CaseIterable, Identifiable {
    case violet = "Violet"
    case midnight = "Midnight"
    case black = "Black"
    case light = "Light"

    var id: String { rawValue }

    /// What iOS calls it; nil is the app's own icon.
    var assetName: String? { self == .violet ? nil : "AppIcon-\(rawValue)" }

    @MainActor static var current: AppIconChoice {
        let name = UIApplication.shared.alternateIconName
        return allCases.first { $0.assetName == name } ?? .violet
    }
}

/// Settings → App icon: pick one and the Home Screen changes at once. iOS confirms it with a message of its own.
struct AppIconView: View {
    @State private var current = AppIconChoice.current
    @State private var failed = false

    var body: some View {
        List {
            Section {
                ForEach(AppIconChoice.allCases) { choice in
                    Button { Task { await pick(choice) } } label: {
                        HStack(spacing: 14) {
                            AppIconTile(choice: choice).frame(width: 56, height: 56)
                            Text(choice.rawValue).foregroundStyle(.primary)
                            Spacer()
                            if choice == current {
                                Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(.tint)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(choice.rawValue)
                    .accessibilityAddTraits(choice == current ? [.isButton, .isSelected] : .isButton)
                }
            } footer: {
                Text("Violet turns dark with your iPhone. The others stay as they are.")
            }
        }
        .navigationTitle("App icon")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Couldn't change the icon", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Try again in a moment.")
        }
    }

    private func pick(_ choice: AppIconChoice) async {
        guard choice != current else { return }
        do {
            try await UIApplication.shared.setAlternateIconName(choice.assetName)
            Haptics.selection()
        } catch {
            failed = true
        }
        current = .current
    }
}

/// A picture of the icon, from the same mark and colours the real one is drawn from.
private struct AppIconTile: View {
    let choice: AppIconChoice
    /// The camel's violet on the dark icon (`violet-light` in design/tokens.json).
    private static let violetLight = Color(red: 0.608, green: 0.482, blue: 1.000)

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            ZStack {
                RoundedRectangle(cornerRadius: side * 0.2237, style: .continuous).fill(background)
                RoundedRectangle(cornerRadius: side * 0.2237, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
                ZStack {
                    LelvoMark(part: .camel).fill(camel)
                    LelvoMark(part: .cloud).fill(cloud)
                }
                .aspectRatio(LelvoMark.aspectRatio, contentMode: .fit)
                .frame(width: side * 0.625)
            }
            .frame(width: side, height: side)
        }
        .accessibilityHidden(true)
    }

    private var background: AnyShapeStyle {
        switch choice {
        case .violet: return AnyShapeStyle(Brand.gradient)
        case .midnight, .black: return AnyShapeStyle(Color.black)
        case .light: return AnyShapeStyle(Color.white)
        }
    }

    private var camel: Color {
        switch choice {
        case .violet, .black: return .white
        case .midnight: return Self.violetLight
        case .light: return Brand.violet
        }
    }

    private var cloud: Color { choice == .light ? Brand.violet : .white }
}
