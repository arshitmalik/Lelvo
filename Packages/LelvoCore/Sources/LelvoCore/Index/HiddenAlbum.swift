import Foundation

/// The photos hidden in Photos that are in the backup, for the Hidden album.
public enum HiddenAlbum {
    /// Newest first. `shownInPhotos`: photos of this device that aren't hidden there (any more). They're already in the
    /// library, so they don't belong here. Locked Folder keeps its own photos.
    public static func items(in backup: [MediaItem], shownInPhotos: Set<String>) -> [MediaItem] {
        backup
            .filter { item in
                item.status == .backedUp && item.hidden == true && item.locked != true
                    && !(item.localIdentifier.map(shownInPhotos.contains) ?? false)
            }
            .sorted { ($0.creationDate ?? .distantPast, $0.id) > ($1.creationDate ?? .distantPast, $1.id) }
    }
}
