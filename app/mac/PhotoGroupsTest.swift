import Foundation

@main
enum PhotoGroupsTest {
    static func main() {
        let albums = [
            PhotoAlbumRef(id: "all", name: "全部", count: 99),
            PhotoAlbumRef(id: "DCIM/Camera", name: "相机", count: 2),
            PhotoAlbumRef(id: "DCIM/100MEDIA", name: "Camera", count: 1),
            PhotoAlbumRef(id: "Pictures/Screenshots", name: "截图", count: 1),
            PhotoAlbumRef(id: "Pictures/Shots", name: "截屏", count: 1),
            PhotoAlbumRef(id: "Pictures/Screenshots", name: "Screenshots", count: 0),
            PhotoAlbumRef(id: "tencent/MicroMsg/pictures", name: "pictures", count: 2),
            PhotoAlbumRef(id: "Download/WeiXin", name: "WeiXin", count: 1),
            PhotoAlbumRef(id: "Download/wechat", name: "wechat", count: 1),
            PhotoAlbumRef(id: "Pictures/微信", name: "微信", count: 1),
            PhotoAlbumRef(id: "Pictures/Trip", name: "Trip", count: 5),
            PhotoAlbumRef(id: "Pictures/Notes", name: "Notes", count: 3),
            PhotoAlbumRef(id: "Empty/Gone", name: "空", count: 0),
            PhotoAlbumRef(id: "", name: "", count: 2)
        ]
        let plans = PhotoGroups.plan(albums)
        let titles = plans.map(\.title)
        precondition(titles == ["相机", "截图", "微信", "Trip", "Notes", "手机存储"], titles.joined(separator: ","))
        precondition(!titles.contains("全部") && !titles.contains("空"), "empty and all stay hidden")
        precondition(plans.first { $0.id == "camera" }?.count == 3, "camera albums merge")
        precondition(plans.first { $0.id == "camera" }?.albums.count == 2, "camera keeps both albums")
        precondition(plans.first { $0.id == "screenshots" }?.count == 2, "screenshot names merge")
        precondition(plans.first { $0.id == "wechat" }?.count == 5, "wechat path and name merge")
        precondition(plans.first { $0.title == "Trip" }?.count == 5, "other album keeps its phone name")
        precondition(plans.first { $0.title == "Notes" }?.count == 3)
        precondition(plans.first { $0.id == "storage" }?.count == 2, "empty album id is phone storage")

        let tied = PhotoGroups.plan([
            PhotoAlbumRef(id: "Pictures/beta", name: "beta", count: 4),
            PhotoAlbumRef(id: "Pictures/alpha", name: "alpha", count: 4)
        ])
        precondition(tied.map(\.title) == ["alpha", "beta"], "same count uses the album name")

        let cameraVideo = PhotoSourceItem(path: "/storage/emulated/0/DCIM/Camera/clip.mp4", name: "clip.mp4", kind: "video", modified: 3_000, album: "DCIM/Camera", albumName: "相机")
        let cameraPhoto = PhotoSourceItem(path: "/storage/emulated/0/DCIM/Camera/older.jpg", name: "older.jpg", kind: "photo", modified: 1_000, album: "DCIM/Camera", albumName: "相机")
        let shot = PhotoSourceItem(path: "/storage/emulated/0/Pictures/Screenshots/shot.png", name: "shot.png", kind: "photo", modified: 4_000, album: "Pictures/Screenshots", albumName: "截图")
        let chat = PhotoSourceItem(path: "/storage/emulated/0/tencent/MicroMsg/pictures/a.jpg", name: "a.jpg", kind: "photo", modified: 2_000, album: "tencent/MicroMsg/pictures", albumName: "pictures")
        let sameTime = PhotoSourceItem(path: "/storage/emulated/0/DCIM/Camera/b.jpg", name: "b.jpg", kind: "photo", modified: 3_000, album: "DCIM/Camera", albumName: "相机")
        let sections = PhotoGroups.sections([cameraPhoto, shot, chat, cameraVideo, sameTime])
        precondition(sections.map(\.title) == ["相机", "截图", "微信"], sections.map(\.title).joined(separator: ","))
        let camera = sections[0]
        precondition(camera.items.map(\.path) == [sameTime.path, cameraVideo.path, cameraPhoto.path], camera.items.map(\.name).joined(separator: ","))
        precondition(camera.items.contains { $0.kind == "video" && $0.path == cameraVideo.path }, "video stays in the camera group")
        precondition(camera.items.last?.path == cameraPhoto.path, "older photo follows")
        precondition(PhotoGroups.newer(3_000, "b", than: 3_000, "a") == false)
        precondition(PhotoGroups.newer(3_000, "a", than: 1_000, "z"))

        precondition(PhotoDuration.label(ms: 0) == nil)
        precondition(PhotoDuration.label(ms: -5) == nil)
        precondition(PhotoDuration.label(ms: 1_500) == "0:01")
        precondition(PhotoDuration.label(ms: 65_000) == "1:05")
        precondition(PhotoDuration.label(ms: 3_661_000) == "1:01:01")

        let existing = [cameraVideo, cameraPhoto]
        let timed = PhotoRead.retain(existing, error: URLError(.timedOut))
        precondition(timed.items == existing, "timeout keeps the items already read")
        precondition(!timed.decision.replacesPage && !timed.decision.finished)
        precondition(timed.decision.message == "读取超时，已保留刚才的照片和视频。")
        let chinese = PhotoRead.retain(existing, error: SampleError(message: "请求读取超时"))
        precondition(chinese.items == existing && !chinese.decision.replacesPage && !chinese.decision.finished)
        precondition(chinese.decision.message == "读取超时，已保留刚才的照片和视频。")
        let hard = PhotoRead.retain(existing, error: SampleError(message: "读取失败"))
        precondition(hard.items == existing && !hard.decision.replacesPage && hard.decision.message == "读取失败")
        let emptyTimeout = PhotoRead.retain([PhotoSourceItem](), error: URLError(.timedOut))
        precondition(emptyTimeout.items.isEmpty && !emptyTimeout.decision.replacesPage && !emptyTimeout.decision.finished)
        precondition(emptyTimeout.decision.message == "读取超时，可以再试。")
        let emptyHard = PhotoRead.retain([PhotoSourceItem](), error: SampleError(message: "读取失败"))
        precondition(emptyHard.decision.replacesPage && !emptyHard.decision.finished && emptyHard.decision.message == "读取失败")
        let failed = PhotoRead.retain(existing, error: SampleError(message: "failed"))
        precondition(failed.items == existing && !failed.decision.replacesPage && !failed.decision.finished)
        precondition(!failed.decision.message.lowercased().contains("failed"))
        precondition(failed.decision.message == "读取照片和视频没有完成。")
        let failedEmpty = PhotoRead.retain([PhotoSourceItem](), error: SampleError(message: "FAILED"))
        precondition(failedEmpty.items.isEmpty && failedEmpty.decision.replacesPage)
        precondition(!failedEmpty.decision.message.lowercased().contains("failed"))
        let denied = PhotoRead.retain([PhotoSourceItem](), error: SampleError(message: "Permission Denial"))
        precondition(denied.decision.replacesPage && denied.decision.message == "没有读取照片和视频的权限。")
        precondition(!denied.decision.message.lowercased().contains("permission"))
        precondition(!denied.decision.message.lowercased().contains("failed"))
        let deniedRefresh = PhotoRead.retain(existing, error: SampleError(message: "Permission Denial"))
        precondition(deniedRefresh.items == existing && !deniedRefresh.decision.replacesPage)
        precondition(deniedRefresh.decision.message.contains("权限"))
        precondition(PhotoRead.permissionAction == "查看连接与权限")
        precondition(PhotoRead.emptyTitle(searching: false) == "没有照片或视频")
        precondition(PhotoRead.emptyTitle(searching: true) == "没有匹配的照片或视频")
        let later = PhotoScreen.failure(existing, error: SampleError(message: "failed"))
        precondition(later.items == existing && !later.outcome.replacesPage, "a later album failure keeps the first page")
        precondition(later.outcome.message == "读取照片和视频没有完成。")
        precondition(!later.outcome.message.lowercased().contains("failed"), "later failure stays Chinese")
        let first = PhotoScreen.failure([PhotoSourceItem](), error: SampleError(message: "failed"))
        precondition(first.items.isEmpty && first.outcome.replacesPage, "an empty first failure replaces the page")
        precondition(first.outcome.message == "读取照片和视频没有完成。")
        precondition(!first.outcome.message.lowercased().contains("failed"), "empty failure stays Chinese")

        precondition(PhotoFold.columns(width: 0) == 1)
        precondition(PhotoFold.columns(width: 124) == 1)
        precondition(PhotoFold.columns(width: 125) == 1)
        precondition(PhotoFold.columns(width: 259) == 1)
        precondition(PhotoFold.columns(width: 260) == 2)
        precondition(PhotoFold.columns(width: 800) == 6)
        precondition(PhotoFold.collapsedCount(columns: 6) == 12)
        precondition(PhotoFold.visibleCount(loaded: 40, expanded: false, columns: 6) == 12, "a folded group keeps two rows")
        precondition(PhotoFold.visibleCount(loaded: 4, expanded: false, columns: 6) == 4, "a short group stays whole")
        precondition(PhotoFold.visibleCount(loaded: 40, expanded: true, columns: 6) == 40, "an open group shows what is loaded")
        precondition(!PhotoFold.canExpand(loaded: 4, total: 4, hasMore: false, columns: 6))
        precondition(PhotoFold.canExpand(loaded: 4, total: 20, hasMore: false, columns: 6), "the title count still offers the rest")
        precondition(PhotoFold.canExpand(loaded: 4, total: 4, hasMore: true, columns: 6))
        precondition(PhotoFold.toggle(nil, "camera") == "camera")
        precondition(PhotoFold.toggle("camera", "camera") == nil, "the open group closes")
        precondition(PhotoFold.toggle("camera", "wechat") == "wechat", "one group stays open")
        print("PhotoGroupsTest ok")
    }
}

private struct SampleError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}
