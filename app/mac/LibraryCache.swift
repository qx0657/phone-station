import Foundation

extension WorkstationReadRoute {
    /// Pages keep their results per phone; the token and channel only decide how the next read travels.
    var cacheKey: LibraryCacheKey { LibraryCacheKey(endpoint: endpoint, device: device) }
}

/// Folder lists and the trash list, kept while the main window switches pages.
/// Both reread after 30 seconds.
@MainActor
final class LibraryCache {
    /// Folders change often, so a revisit after 30 seconds rereads behind the shown list.
    let folders = LibraryStore<String, [PhoneEntry]>(maxAge: 30, capacity: 40)
    let trash = LibraryStore<String, [TrashRow]>(maxAge: 30)

    /// A file moved, restored or trashed also changes the other folder lists.
    func phoneFilesChanged(_ owner: LibraryCacheKey, except folder: String? = nil) {
        folders.expire(owner: owner, except: folder)
        trash.expire(owner: owner)
    }
}
