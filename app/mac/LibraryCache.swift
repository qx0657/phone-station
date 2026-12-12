import Foundation

extension WorkstationReadRoute {
    /// Pages keep their results per phone; the token and channel only decide how the next read travels.
    var cacheKey: LibraryCacheKey { LibraryCacheKey(endpoint: endpoint, device: device) }
}

/// Results of the Files, Photos, Apps and Cleanup pages, kept while the main window switches pages.
/// Each page shows its copy immediately on return and refreshes it quietly once it is older than its limit.
@MainActor
final class LibraryCache {
    /// Folders change often, so a revisit after 30 seconds rereads behind the shown list.
    let folders = LibraryStore<String, [PhoneEntry]>(maxAge: 30, capacity: 40)
    let trash = LibraryStore<String, [TrashRow]>(maxAge: 30)
    /// The installed app list changes rarely and its icons are expensive to fetch.
    let apps = LibraryStore<String, [PhoneApp]>(maxAge: 300)
    let appIcons = LibraryShelf<Data>(capacity: 1_500)
    /// A storage scan walks the whole phone. It runs on the first visit and then only when the user rescans.
    let storage = LibraryStore<String, StorageReport>(maxAge: nil)

    var appsScope = "user"
    var appsOrder = "name"
    var photoReview = false
    private(set) var photoAlbum = "all"
    private var photoModel: PhotoLibraryModel?
    private var photoOwner: LibraryCacheKey?

    /// The photo library keeps loaded pages, thumbnails and the last review for one phone.
    func photos(for owner: LibraryCacheKey) -> PhotoLibraryModel {
        if let photoModel, photoOwner == owner { return photoModel }
        photoModel?.cancel()
        let model = PhotoLibraryModel()
        photoModel = model
        photoOwner = owner
        photoAlbum = "all"
        return model
    }

    func rememberAlbum(_ album: String, owner: LibraryCacheKey) {
        if owner == photoOwner { photoAlbum = album }
    }

    /// A file moved, restored or trashed from one page also changes what the others show.
    func phoneFilesChanged(_ owner: LibraryCacheKey, except folder: String? = nil) {
        folders.expire(owner: owner, except: folder)
        trash.expire(owner: owner)
        photoModel.map { model in if photoOwner == owner { model.expire() } }
    }
}
