import Foundation

enum CleanMode: String, Codable, Sendable { case standard, enhanced }
enum CleanPhase: String, Codable, Sendable {
    case preview, running, complete, partial, failed, unknown
}
enum CleanStepPhase: String, Codable, Sendable {
    case pending, running, complete, failed, unknown, skipped
}
struct CleanTarget: Codable, Equatable, Sendable {
    let package: String
    let estimatedBytes: Int64
    let own: Bool
}
struct CleanOffer: Decodable, Sendable {
    let v: Int
    let state: CleanPhase
    let mode: CleanMode
    let previewId: String
    let batchId: String
    let expiresAtMs: Int64
    let undoable: Bool
    let targets: [CleanTarget]
}
struct CleanStep: Decodable, Equatable, Sendable {
    let package: String
    let estimatedBytes: Int64
    let state: CleanStepPhase
    let code: String?
}
struct CleanReceipt: Decodable, Sendable {
    let v: Int
    let state: CleanPhase
    let mode: CleanMode
    let batchId: String
    let revision: Int64
    let updatedAtMs: Int64
    let items: [CleanStep]
}
enum CleanCommand: Sendable {
    case preview(CleanMode)
    case execute(offer: CleanOffer, packages: [String], confirmed: Bool)
    case status(batchId: String)
}
enum CleanResponse: Sendable {
    case preview(CleanOffer)
    case receipt(CleanReceipt)
}
@MainActor protocol CleanServing {
    func perform(_ command: CleanCommand, ticket: OperationTicket) async throws -> CleanResponse
}

struct CleanRefusal: Equatable, Sendable {
    let message: String
    let code: String
    let batchId: String?
}

enum CleanDecoding {
    static func offer(_ text: String) -> CleanOffer? {
        guard let object = CleanJSON.object(text), object["error"] == nil else { return nil }
        guard int(object["v"]) == 2, phase(object["state"]) == .preview, let mode = mode(object["mode"]),
              let previewId = id(object["previewId"]), let batchId = id(object["batchId"]),
              let expires = int64(object["expiresAtMs"]), let undoable = object["undoable"]?.boolValue,
              let rows = object["targets"]?.arrayValue, (1...64).contains(rows.count) else { return nil }
        var targets: [CleanTarget] = []
        var seen: Set<String> = []
        var total: Int64 = 0
        for row in rows {
            guard let fields = row.objectValue, let package = packageName(fields["package"]),
                  let bytes = int64(fields["estimatedBytes"]), let own = fields["own"]?.boolValue,
                  seen.insert(package).inserted, total <= Int64.max - bytes else { return nil }
            total += bytes
            targets.append(CleanTarget(package: package, estimatedBytes: bytes, own: own))
        }
        return CleanOffer(v: 2, state: .preview, mode: mode, previewId: previewId, batchId: batchId,
                          expiresAtMs: expires, undoable: undoable, targets: targets)
    }

    static func receipt(_ text: String) -> CleanReceipt? {
        guard let object = CleanJSON.object(text), object["error"] == nil else { return nil }
        guard int(object["v"]) == 2, let state = phase(object["state"]), state != .preview, let mode = mode(object["mode"]),
              let batchId = id(object["batchId"]), let revision = int64(object["revision"]), revision >= 1,
              let updated = int64(object["updatedAtMs"]), let rows = object["items"]?.arrayValue,
              (1...64).contains(rows.count) else { return nil }
        var items: [CleanStep] = []
        var seen: Set<String> = []
        for row in rows {
            guard let fields = row.objectValue, let package = packageName(fields["package"]),
                  let bytes = int64(fields["estimatedBytes"]), let step = stepPhase(fields["state"]),
                  seen.insert(package).inserted else { return nil }
            let code = fields["code"]?.stringValue
            if step == .failed || step == .unknown || step == .skipped {
                guard let code, !code.isEmpty, code == code.lowercased() else { return nil }
            }
            items.append(CleanStep(package: package, estimatedBytes: bytes, state: step, code: code))
        }
        guard consistent(state, items) else { return nil }
        return CleanReceipt(v: 2, state: state, mode: mode, batchId: batchId, revision: revision,
                            updatedAtMs: updated, items: items)
    }

    static func refusal(_ text: String) -> CleanRefusal? {
        guard let object = CleanJSON.object(text), let message = object["error"]?.stringValue, !message.isEmpty,
              let code = object["code"]?.stringValue, !code.isEmpty else { return nil }
        let batch = object["batchId"].flatMap(id)
        if object["batchId"] != nil && batch == nil { return nil }
        return CleanRefusal(message: message, code: code, batchId: batch)
    }

    static func consistent(_ state: CleanPhase, _ items: [CleanStep]) -> Bool {
        let unknown = items.contains { $0.state == .unknown }
        let complete = items.allSatisfy { $0.state == .complete }
        let anyComplete = items.contains { $0.state == .complete }
        if unknown { return state == .unknown }
        if complete { return state == .complete }
        if anyComplete { return state == .partial }
        return state == .failed
    }

    static func legacySuccessID(_ text: String) -> String? {
        guard let object = CleanJSON.object(text), object["error"] == nil, let id = object["id"]?.stringValue,
              id.range(of: #"^[0-9a-fA-F]{32}$"#, options: .regularExpression) != nil else { return nil }
        return id
    }

    /// V1 preview rows are display-only. They never become a V2 offer.
    static func legacyPackages(_ text: String) -> [CleanTarget] {
        guard let object = CleanJSON.object(text), object["error"] == nil, let rows = object["packages"]?.arrayValue else { return [] }
        var items: [CleanTarget] = []
        for row in rows {
            guard let fields = row.objectValue, let package = packageName(fields["package"]),
                  let bytes = int64(fields["bytes"]), bytes > 0 else { continue }
            items.append(CleanTarget(package: package, estimatedBytes: bytes, own: fields["own"]?.boolValue ?? false))
        }
        return items
    }

    private static func int(_ node: JSONNode?) -> Int? {
        guard let value = int64(node), value <= Int64(Int.max) else { return nil }
        return Int(value)
    }

    private static func int64(_ node: JSONNode?) -> Int64? {
        guard let lex = node?.numberLexeme, lex.range(of: #"^(0|[1-9][0-9]*)$"#, options: .regularExpression) != nil else { return nil }
        return Int64(lex)
    }

    private static func id(_ node: JSONNode?) -> String? {
        guard let value = node?.stringValue, value.range(of: #"^[0-9a-f]{32}$"#, options: .regularExpression) != nil else { return nil }
        return value
    }

    private static func packageName(_ node: JSONNode?) -> String? {
        guard let value = node?.stringValue, value.range(of: #"^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$"#, options: .regularExpression) != nil else { return nil }
        return value
    }

    private static func mode(_ node: JSONNode?) -> CleanMode? {
        guard let raw = node?.stringValue else { return nil }
        return CleanMode(rawValue: raw)
    }

    private static func phase(_ node: JSONNode?) -> CleanPhase? {
        guard let raw = node?.stringValue else { return nil }
        return CleanPhase(rawValue: raw)
    }

    private static func stepPhase(_ node: JSONNode?) -> CleanStepPhase? {
        guard let raw = node?.stringValue else { return nil }
        return CleanStepPhase(rawValue: raw)
    }
}

extension JSONNode {
    var numberLexeme: String? { if case .number(let value) = kind { return value }; return nil }
}

/// One JSON object. Duplicate keys are rejected. Unknown keys stay available to the caller.
enum CleanJSON {
    static func object(_ text: String) -> [String: JSONNode]? {
        var parser = Parser(Array(text))
        guard let value = parser.value(), parser.skip(), parser.done, case .object(let fields) = value.kind else { return nil }
        return fields
    }

    private struct Parser {
        let chars: [Character]
        var index = 0
        var done: Bool { index == chars.count }
        init(_ chars: [Character]) { self.chars = chars }

        mutating func value() -> JSONNode? {
            guard skip(), index < chars.count else { return nil }
            switch chars[index] {
            case "{": return object()
            case "[": return array()
            case "\"": return string().map { JSONNode(kind: .string($0)) }
            case "t": return literal("true") ? JSONNode(kind: .bool(true)) : nil
            case "f": return literal("false") ? JSONNode(kind: .bool(false)) : nil
            case "n": return literal("null") ? JSONNode(kind: .null) : nil
            default: return number()
            }
        }

        mutating func object() -> JSONNode? {
            guard eat("{") else { return nil }
            var fields: [String: JSONNode] = [:]
            guard skip() else { return nil }
            if eat("}") { return JSONNode(kind: .object(fields)) }
            while true {
                guard skip(), let key = string(), !fields.keys.contains(key) else { return nil }
                guard skip(), eat(":"), let item = value() else { return nil }
                fields[key] = item
                guard skip() else { return nil }
                if eat("}") { return JSONNode(kind: .object(fields)) }
                guard eat(",") else { return nil }
            }
        }

        mutating func array() -> JSONNode? {
            guard eat("[") else { return nil }
            var items: [JSONNode] = []
            guard skip() else { return nil }
            if eat("]") { return JSONNode(kind: .array(items)) }
            while true {
                guard let item = value() else { return nil }
                items.append(item)
                guard skip() else { return nil }
                if eat("]") { return JSONNode(kind: .array(items)) }
                guard eat(",") else { return nil }
            }
        }

        mutating func string() -> String? {
            guard eat("\"") else { return nil }
            var out = ""
            while index < chars.count {
                let char = chars[index]
                index += 1
                if char == "\"" { return out }
                if char != "\\" { out.append(char); continue }
                guard index < chars.count else { return nil }
                let escaped = chars[index]
                index += 1
                switch escaped {
                case "\"", "\\", "/": out.append(escaped)
                case "b": out.append("\u{08}")
                case "f": out.append("\u{0c}")
                case "n": out.append("\n")
                case "r": out.append("\r")
                case "t": out.append("\t")
                case "u":
                    guard index + 4 <= chars.count, let scalar = UInt32(String(chars[index..<index + 4]), radix: 16),
                          let unicode = UnicodeScalar(scalar) else { return nil }
                    index += 4
                    out.append(Character(unicode))
                default: return nil
                }
            }
            return nil
        }

        mutating func number() -> JSONNode? {
            let start = index
            if eat("-"), index >= chars.count { return nil }
            guard index < chars.count, chars[index].isNumber else { return nil }
            while index < chars.count, chars[index].isNumber { index += 1 }
            if index < chars.count, chars[index] == "." {
                index += 1
                guard index < chars.count, chars[index].isNumber else { return nil }
                while index < chars.count, chars[index].isNumber { index += 1 }
            }
            if index < chars.count, chars[index] == "e" || chars[index] == "E" {
                index += 1
                if index < chars.count, chars[index] == "+" || chars[index] == "-" { index += 1 }
                guard index < chars.count, chars[index].isNumber else { return nil }
                while index < chars.count, chars[index].isNumber { index += 1 }
            }
            return JSONNode(kind: .number(String(chars[start..<index])))
        }

        mutating func literal(_ word: String) -> Bool {
            let token = Array(word)
            guard index + token.count <= chars.count, Array(chars[index..<index + token.count]) == token else { return false }
            index += token.count
            return true
        }

        mutating func eat(_ token: Character) -> Bool {
            guard index < chars.count, chars[index] == token else { return false }
            index += 1
            return true
        }

        mutating func skip() -> Bool {
            while index < chars.count, " \n\r\t".contains(chars[index]) { index += 1 }
            return true
        }
    }
}
