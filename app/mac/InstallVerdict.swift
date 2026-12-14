import Foundation

/// 安装命令的原始回复。成功与否不走 Decodable：0.0、指数和字符串必须在原始词法上拒绝。
struct InstallReply: Decodable, Sendable {
    let exitCode: Int32?
    let timedOut: Bool
    let stderr: String?
    let stdout: String?
    let outputIncomplete: Bool?
    let outputTruncated: Bool?
}

enum InstallVerdict: Equatable, Sendable {
    case succeeded
    case failed(exitCode: Int32, detail: String)
    case unverified(OperationCode)

    /// 已发出后连接中断。没有可核对的回复，不能当成成功，也不能由判定器再发一次。
    static func afterInterrupt() -> InstallVerdict {
        .unverified(.unknown)
    }

    static func judge(_ data: Data) -> InstallVerdict {
        guard let text = String(data: data, encoding: .utf8),
              let object = JSONParser(text).parse()?.objectValue else {
            return .unverified(.badReply)
        }
        if let timed = object["timedOut"] {
            guard let flag = timed.boolValue else { return .unverified(.badReply) }
            if flag { return .unverified(.timedOut) }
        } else {
            return .unverified(.badReply)
        }
        guard let exit = object["exitCode"]?.integerValue else {
            return .unverified(.badReply)
        }
        if exit != 0 {
            return .failed(exitCode: Int32(exit), detail: detail(object))
        }
        return .succeeded
    }

    private static func detail(_ object: [String: JSONNode]) -> String {
        let err = cleaned(object["stderr"]?.stringValue)
        if !err.isEmpty { return String(err.prefix(180)) }
        let out = cleaned(object["stdout"]?.stringValue)
        if !out.isEmpty { return String(out.prefix(180)) }
        return "安装失败"
    }

    private static func cleaned(_ raw: String?) -> String {
        let scalars = (raw ?? "").unicodeScalars.filter { scalar in
            let value = scalar.value
            return value >= 0x20 && value != 0x7F && !(0x80...0x9F).contains(value)
        }
        return String(String.UnicodeScalarView(scalars))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
