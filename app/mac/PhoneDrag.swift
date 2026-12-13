import AppKit
import CoreTransferable
import Foundation
import UniformTypeIdentifiers

struct PhoneDragItem: Codable, Transferable, Equatable {
    var path: String
    var name: String
    var directory: Bool
    /// Every phone path in this drag. A multi-selection is repeated on each row so one delivered item still moves the group.
    var group: [String]

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .phoneStationFile)
        FileRepresentation(contentType: .data, exporting: { item in
            SentTransferredFile(try await PhoneDragExporter.export(item))
        }, importing: { _ in
            throw CocoaError(.fileReadUnsupportedScheme)
        })
    }
}

extension UTType {
    static let phoneStationFile = UTType(importedAs: "com.phonestation.phone-file", conformingTo: .data)
}

/// Turns a phone path into a temporary file when Finder asks for the dropped bytes.
@MainActor
enum PhoneDragExporter {
    static var pull: ((PhoneDragItem) async throws -> URL)?
    /// Temporary file path to the phone item that produced it. An in-app drop of that file is a move, not an upload.
    static var exported: [String: PhoneDragItem] = [:]

    static func export(_ item: PhoneDragItem) async throws -> URL {
        guard let pull else { throw CocoaError(.fileReadNoPermission) }
        let url = try await pull(item)
        exported[url.path] = item
        return url
    }

    static func provider(_ item: PhoneDragItem) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = item.name
        if let data = try? JSONEncoder().encode(item) {
            provider.registerDataRepresentation(forTypeIdentifier: UTType.phoneStationFile.identifier, visibility: .all) { completion in
                completion(data, nil)
                return nil
            }
        }
        guard !item.directory else { return provider }
        provider.registerFileRepresentation(forTypeIdentifier: UTType.data.identifier, fileOptions: [], visibility: .all) { completion in
            let progress = Progress(totalUnitCount: 1)
            Task {
                do {
                    let url = try await export(item)
                    completion(url, true, nil)
                } catch {
                    completion(nil, false, error)
                }
            }
            return progress
        }
        return provider
    }
}
