import SwiftUI
import LelvoCore

/// "Share as JPEG" with its sizes, for the More menus of the grid and the viewer.
struct ShareAsJPEGMenu: View {
    let share: (JPEGCopySize) -> Void

    var body: some View {
        Menu {
            ForEach(JPEGCopySize.allCases) { size in
                Button(size.title) { share(size) }
            }
        } label: {
            Label("Share as JPEG", systemImage: "photo")
        }
    }
}
