import Foundation

@main
enum FileDropTest {
    static func main() {
        let current = "/storage/emulated/0/Download"
        let folder = current + "/盒"
        let parent = "/storage/emulated/0"
        precondition(FileDrop.destination(current: current, rowPath: nil, rowIsDirectory: false, rowIsParent: false) == current)
        precondition(FileDrop.destination(current: current, rowPath: folder, rowIsDirectory: true, rowIsParent: false) == folder)
        precondition(FileDrop.destination(current: current, rowPath: current + "/a.jpg", rowIsDirectory: false, rowIsParent: false) == current)
        precondition(FileDrop.destination(current: current, rowPath: parent, rowIsDirectory: true, rowIsParent: true) == parent)
        precondition(FileDrop.destination(current: "/storage/emulated/0/Android", rowPath: nil, rowIsDirectory: false, rowIsParent: false) == nil)
        precondition(FileDrop.uploadNames(["a.jpg", ".DS_Store", "._a.jpg", "b.part", ".sb-temp", "c.txt"]) == ["a.jpg", "c.txt"])
        precondition(FinderJunk.ignored(".DS_Store"))
        precondition(FinderJunk.ignored("._hidden"))
        precondition(FinderJunk.ignored("photo.jpg.download"))
        precondition(FinderJunk.ignored("photo.crdownload"))
        precondition(FinderJunk.ignored(".localized"))
        precondition(!FinderJunk.ignored("摩的师傅二维码.jpg"))
        let ordered = ["..", "盒", "a.jpg", "b.jpg"]
        precondition(FileDrop.draggedIDs(anchor: "a.jpg", selected: ["a.jpg", "b.jpg"], ordered: ordered) == ["a.jpg", "b.jpg"])
        precondition(FileDrop.draggedIDs(anchor: "盒", selected: ["a.jpg"], ordered: ordered) == ["盒"])
        precondition(FileDrop.draggedIDs(anchor: "..", selected: [".."], ordered: ordered).isEmpty)
        print("FileDropTest ok")
    }
}
