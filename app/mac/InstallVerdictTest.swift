import Foundation

@main
enum InstallVerdictTest {
    static func main() {
        let appendix = [
            #"{"exitCode":0,"timedOut":false}"#,
            #"{"exitCode":1}"#,
            #"{}"#,
            #"{"exitCode":null,"timedOut":true}"#,
            #"{"exitCode":0,"timedOut":true}"#,
            #"{"exitCode":false}"#,
        ]
        var successes = 0
        for (index, line) in appendix.enumerated() {
            let verdict = InstallVerdict.judge(Data(line.utf8))
            if index == 0 {
                precondition(verdict == .succeeded, line)
                successes += 1
            } else {
                precondition(verdict != .succeeded, line)
            }
        }
        precondition(successes == 1, "appendix B")

        if case .failed(let code, let detail) = judge(#"{"exitCode":7,"timedOut":false,"stderr":"拒绝","stdout":"忽略"}"#) {
            precondition(code == 7 && detail == "拒绝")
        } else { preconditionFailure("nonzero") }

        precondition(judge(#"{"exitCode":0}"#) == .unverified(.badReply), "missing timedOut")
        precondition(judge(#"{"exitCode":1}"#) == .unverified(.badReply), "nonzero without timedOut")
        for sample in [
            #"{"exitCode":0.0,"timedOut":false}"#,
            #"{"exitCode":1e1,"timedOut":false}"#,
            #"{"exitCode":1e0,"timedOut":false}"#,
            #"{"exitCode":"0","timedOut":false}"#,
            #"{"exitCode":256,"timedOut":false}"#,
            #"{"exitCode":9223372036854775808,"timedOut":false}"#,
            #"{"exitCode":-1,"timedOut":false}"#,
            #"{"exitCode":false,"timedOut":false}"#,
            #"{"exitCode":null,"timedOut":false}"#,
            #"{"timedOut":false}"#,
            #"{"exitCode":0,"timedOut":"false"}"#,
            "[]",
            "null",
            "{",
            "",
        ] {
            precondition(judge(sample) == .unverified(.badReply), sample)
        }
        precondition(judge(#"{"exitCode":0,"timedOut":true}"#) == .unverified(.timedOut))
        precondition(judge(#"{"exitCode":0.0,"timedOut":true}"#) == .unverified(.timedOut), "timeout wins")
        precondition(judge(#"{"exitCode":1,"timedOut":true,"stderr":"失败"}"#) == .unverified(.timedOut))

        let long = String(repeating: "测", count: 400)
        let capped = #"{"exitCode":2,"timedOut":false,"stderr":""# + long + #"","stdout":"no"}"#
        if case .failed(let code, let detail) = judge(capped) {
            precondition(code == 2 && detail.count == 180 && detail == String(repeating: "测", count: 180))
        } else { preconditionFailure("cap") }

        if case .failed(let code, let detail) = judge(#"{"exitCode":3,"timedOut":false,"stderr":"\u0001\n失败\t","stdout":"ignored"}"#) {
            precondition(code == 3 && detail == "失败")
        } else { preconditionFailure("controls") }
        if case .failed(let code, let detail) = judge(#"{"exitCode":4,"timedOut":false,"stderr":"  \n","stdout":"磁盘满"}"#) {
            precondition(code == 4 && detail == "磁盘满")
        } else { preconditionFailure("stdout") }
        if case .failed(let code, let detail) = judge(#"{"exitCode":5,"timedOut":false,"outputTruncated":true}"#) {
            precondition(code == 5 && detail == "安装失败")
        } else { preconditionFailure("fallback") }

        precondition(judge(#"{"exitCode":0,"timedOut":false,"outputTruncated":true,"stdout":""}"#) == .succeeded)
        precondition(judge(#"{"exitCode":0,"timedOut":false,"outputIncomplete":true}"#) == .succeeded)
        precondition(InstallVerdict.afterInterrupt() == .unverified(.unknown))
        print("InstallVerdictTest ok")
    }

    private static func judge(_ text: String) -> InstallVerdict {
        InstallVerdict.judge(Data(text.utf8))
    }
}
