import Foundation

@main
enum FileShareTest {
    static func main() {
        precondition(FileShare.phoneDownload("photo.png") == "/storage/emulated/0/Download/手机工位/photo.png")
        precondition(FileShare.phoneDownload("..") == nil)
        precondition(FileShare.phoneDownload("a/b") == nil)
        precondition(FileShare.macName("/storage/emulated/0/Download/手机工位/photo.png") == "photo.png")
        precondition(FileShare.browseAllowed("/storage/emulated/0"))
        precondition(FileShare.browseAllowed("/storage/emulated/0/Download/手机工位"))
        precondition(!FileShare.browseAllowed("/storage/emulated/0/Android"))
        precondition(!FileShare.browseAllowed("/storage/emulated/0/Android/data/app"))
        precondition(!FileShare.browseAllowed("/storage/emulated/0/Android/obb/app"))
        precondition(!FileShare.browseAllowed("/storage/emulated/0/.phonestation-trash"))
        precondition(!FileShare.browseAllowed("/etc/passwd"))
        precondition(FileShare.firstDifference("a\nb", "a\nc") == "第 2 行不同")
        precondition(FileShare.macName("/storage/emulated/0/Android/data/secret") == nil)
        precondition(FileShare.macName("/tmp/a") == nil)
        precondition(FileShare.shareURL(endpoint: "http://127.0.0.1:18765/mcp")?.path == "/v2/share")
        precondition(FileShare.shareURL(endpoint: "notaurl") == nil)
        let wide = FileShare.uploadRequest(name: "wide.bin", size: 160 * 1024, endpoint: "http://127.0.0.1:18765/mcp", token: "t")
        precondition(wide?.value(forHTTPHeaderField: "Content-Length") == "163840")
        precondition(wide?.value(forHTTPHeaderField: "Phone-Station-Name") == "wide.bin")
        precondition(wide?.url?.path == "/v2/share")
        precondition(FileShare.uploadRequest(name: "wide.bin", size: FileShare.maxShareBytes + 1, endpoint: "http://127.0.0.1:18765/mcp", token: "t") == nil)
        precondition(FileShare.uploadRequest(name: "../x", size: 1, endpoint: "http://127.0.0.1:18765/mcp", token: "t") == nil)
        precondition(FileShare.maxShareBytes > 128 * 1024)
        print("FileShareTest ok")
    }
}
