import AppKit
import Foundation
import SwiftUI
import Vision

@MainActor
final class PhotoLibraryModel: ObservableObject {
    @Published var albums: [PhotoAlbum] = []
    @Published var album = "all"
    @Published var items: [PhotoTile] = []
    @Published var query = ""
    @Published var notice = ""
    @Published var confirmPath: String?
    @Published var shown = 0
}

struct PhotoAlbum: Identifiable {
    let id: String
    let name: String
    let count: Int
}

struct PhotoTile: Identifiable {
    let path: String
    let name: String
    let kind: String
    let modified: Int64
    var png: Data?
    var sample: [UInt8]?
    var hint = ""
    var text = ""
    var id: String { path }
}

struct PhotosPage: View {
    @ObservedObject var station: Station
    @ObservedObject var model: PhotoLibraryModel

    private var ready: Bool {
        station.mcp.requestAvailable && !station.mcp.endpoint.isEmpty && !station.mcp.token.isEmpty
    }

    private var visible: [PhotoTile] {
        let query = model.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return model.items }
        return model.items.filter {
            $0.name.localizedCaseInsensitiveContains(query) || $0.text.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button(StationL10n.text("刷新")) { Task { await reload(reset: true) } }
                    .buttonStyle(.plain)
                    .stationFont(size: 13)
                    .foregroundStyle(.secondary)
                TextField(StationL10n.text("搜索名称或文字"), text: $model.query).textFieldStyle(.roundedBorder)
            }
            Text(StationL10n.text("照片按时间排列。缩略图由手机生成。相似和模糊在这台 Mac 上计算，文字只用于搜索。这些都不能当作删除依据。删除会进入回收站。还没有在这台手机上验证。"))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(model.albums) { album in
                        let chosen = model.album == album.id
                        Button("\(album.name) \(album.count)") {
                            model.album = album.id
                            Task { await reload(reset: true) }
                        }
                        .buttonStyle(.plain)
                        .stationFont(size: 12, weight: chosen ? .medium : .regular)
                        .foregroundStyle(chosen ? Color.primary : Color.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.primary.opacity(chosen ? 0.10 : 0.04))
                        }
                    }
                }
            }
            if visible.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "photo")
                        .font(.system(size: 22, weight: .regular))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                    Text(StationL10n.text(model.notice.isEmpty ? "这个相册里没有照片或视频" : model.notice))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 108), spacing: 12)], spacing: 12) {
                        ForEach(visible) { tile in
                            tileView(tile)
                        }
                    }
                }
                if model.shown < model.items.count {
                    Button(StationL10n.text("再取 36 张缩略图")) { Task { await loadThumbs(from: model.shown) } }
                        .buttonStyle(.bordered)
                }
            }
            if !model.notice.isEmpty, !visible.isEmpty {
                Text(model.notice).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 4)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task { await reload(reset: false) }
    }

    private func tileView(_ tile: PhotoTile) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Group {
                if let png = tile.png, let image = NSImage(data: png) {
                    Image(nsImage: image).resizable().scaledToFill()
                } else {
                    Rectangle().fill(Color.secondary.opacity(0.15))
                }
            }
            .frame(width: 96, height: 96)
            .clipped()
            Text(tile.name).font(.caption).lineLimit(1)
            if !tile.hint.isEmpty {
                Text(tile.hint).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            }
            Button(StationL10n.text(model.confirmPath == tile.path ? "再点一次，移入回收站" : "移入回收站")) {
                if model.confirmPath == tile.path {
                    Task { await delete(tile.path) }
                } else {
                    model.confirmPath = tile.path
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .frame(width: 108, alignment: .leading)
    }

    private func reload(reset: Bool) async {
        guard ready else {
            model.notice = StationL10n.text("连上手机后可以看照片")
            return
        }
        if reset { model.shown = 0 }
        do {
            let albums = try await call("media_albums", [:], 60)
            model.albums = ((albums["albums"] as? [[String: Any]]) ?? []).map { row in
                PhotoAlbum(id: row["id"] as? String ?? "", name: row["name"] as? String ?? "",
                            count: (row["count"] as? NSNumber)?.intValue ?? 0)
            }
            var args: [String: Any] = [:]
            if model.album != "all" { args["album"] = model.album }
            let listed = try await call("media_items", args, 60)
            let previous = Dictionary(uniqueKeysWithValues: model.items.map { ($0.path, $0) })
            model.items = ((listed["items"] as? [[String: Any]]) ?? []).compactMap { row in
                guard let path = row["path"] as? String, let name = row["name"] as? String else { return nil }
                let kept = previous[path]
                return PhotoTile(path: path, name: name, kind: row["kind"] as? String ?? kept?.kind ?? "",
                                  modified: (row["modified"] as? NSNumber)?.int64Value ?? kept?.modified ?? 0,
                                  png: kept?.png, sample: kept?.sample, hint: kept?.hint ?? "", text: kept?.text ?? "")
            }
            let count = (listed["count"] as? NSNumber)?.intValue ?? model.items.count
            model.notice = count > model.items.count
                ? StationL10n.text("列表已截断。Android 目录和回收站不在这里。")
                : StationL10n.text("Android 目录和回收站不在这里。")
            await loadThumbs(from: model.shown)
        } catch {
            model.notice = error.localizedDescription
        }
    }

    private func loadThumbs(from start: Int) async {
        let end = min(model.items.count, start + 36)
        guard start < end else { return }
        let endpoint = station.mcp.endpoint
        let token = station.mcp.token
        var index = start
        while index < end {
            let batch = index..<min(end, index + 4)
            index = batch.upperBound
            await withTaskGroup(of: (Int, Data?, String).self) { group in
                for item in batch {
                    let path = model.items[item].path
                    group.addTask {
                        await PhotoFetch.thumbnail(endpoint: endpoint, token: token, path: path, index: item)
                    }
                }
                for await result in group {
                    guard result.0 < model.items.count else { continue }
                    model.items[result.0].png = result.1
                    model.items[result.0].text = String(result.2.prefix(80))
                    if let data = result.1, let sample = PhotoPixels.sample(data) {
                        model.items[result.0].sample = sample
                        if PhotoSignals.blurry(sample, width: 16, height: 16) {
                            append(StationL10n.text("可能模糊"), at: result.0)
                        }
                    }
                }
            }
        }
        markSimilar()
        model.shown = end
    }

    private func markSimilar() {
        for index in model.items.indices {
            guard let left = model.items[index].sample else { continue }
            for other in model.items.indices where other > index {
                guard let right = model.items[other].sample, PhotoSignals.similar(left, right) else { continue }
                append(StationL10n.text("可能相似"), at: index)
                append(StationL10n.text("可能相似"), at: other)
            }
        }
    }

    private func append(_ hint: String, at index: Int) {
        if model.items[index].hint.contains(hint) { return }
        model.items[index].hint = model.items[index].hint.isEmpty ? hint : model.items[index].hint + " · " + hint
    }

    private func delete(_ path: String) async {
        guard PhotoSignals.allowsDelete(reason: "user") else { return }
        model.confirmPath = nil
        do {
            let result = try await call("media_delete", ["path": path], 30)
            let id = result["id"] as? String ?? ""
            model.notice = id.isEmpty
                ? StationL10n.text("已移入回收站。")
                : StationL10n.format("已移入回收站，编号 {0}。可以在文件页的最近删除里恢复。", id)
            await reload(reset: false)
        } catch {
            model.notice = error.localizedDescription
        }
    }

    private func call(_ name: String, _ arguments: [String: Any], _ timeout: TimeInterval) async throws -> [String: Any] {
        let data = try await ClipboardRPC.call(endpoint: station.mcp.endpoint, token: station.mcp.token,
                                                name: name, arguments: arguments, timeout: timeout)
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }
}

enum PhotoFetch {
    static func thumbnail(endpoint: String, token: String, path: String, index: Int) async -> (Int, Data?, String) {
        do {
            let data = try await ClipboardRPC.call(endpoint: endpoint, token: token, name: "media_thumbnail",
                                                    arguments: ["path": path], timeout: 25)
            let page = (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            guard let encoded = page["png"] as? String, let png = Data(base64Encoded: encoded) else {
                return (index, nil, "")
            }
            return (index, png, PhotoText.recognize(png))
        } catch {
            return (index, nil, "")
        }
    }
}

enum PhotoPixels {
    static func sample(_ data: Data, edge: Int = 16) -> [UInt8]? {
        guard let rep = NSBitmapImageRep(data: data), rep.pixelsWide > 0, rep.pixelsHigh > 0 else { return nil }
        var rgb = [UInt8](repeating: 0, count: edge * edge * 3)
        for y in 0..<edge {
            for x in 0..<edge {
                let sx = min(rep.pixelsWide - 1, x * rep.pixelsWide / edge)
                let sy = min(rep.pixelsHigh - 1, y * rep.pixelsHigh / edge)
                let color = (rep.colorAt(x: sx, y: sy) ?? .black).usingColorSpace(.sRGB) ?? .black
                var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
                color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
                let index = (y * edge + x) * 3
                rgb[index] = UInt8(max(0, min(255, Int(red * 255))))
                rgb[index + 1] = UInt8(max(0, min(255, Int(green * 255))))
                rgb[index + 2] = UInt8(max(0, min(255, Int(blue * 255))))
            }
        }
        return rgb
    }
}

enum PhotoText {
    static func recognize(_ data: Data) -> String {
        guard let rep = NSBitmapImageRep(data: data), let image = rep.cgImage else { return "" }
        let request = VNRecognizeTextRequest()
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage: image).perform([request])
        let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
        return String(text.prefix(80))
    }
}
