import Foundation

/// A screen may show more than one confirmed path. Actual operations still use their own capability checks.
struct WorkstationConnection {
    enum Phase { case online, checking, offline, paused }

    let phase: Phase
    let routes: [String]

    init(paused: Bool, local: String?, direct: Bool, remote: Bool, checking: Bool,
         remoteChecking: Bool, remoteExpected: Bool) {
        if paused {
            phase = .paused
            routes = []
            return
        }
        var confirmed = [local, direct ? "局域网" : nil, remote ? "远程" : nil].compactMap { $0 }
        phase = !confirmed.isEmpty ? .online : checking || remoteChecking ? .checking : .offline
        if !remote && remoteChecking { confirmed.append("远程确认中") }
        else if !remote && remoteExpected { confirmed.append("远程未连接") }
        routes = confirmed
    }

    var title: String {
        switch phase {
        case .online: return "已连接"
        case .checking: return "确认连接中"
        case .offline: return "未连接"
        case .paused: return "已暂停"
        }
    }

    var summary: String {
        ([title] + routes).map { StationL10n.text($0) }.joined(separator: " · ")
    }
}

struct WorkstationReadRoute: Equatable {
    let available: Bool
    let endpoint: String
    let token: String
    let device: String?
    let channel: String
}

extension Station {
    var workstationReadRoute: WorkstationReadRoute {
        WorkstationReadRoute(available: mcp.requestAvailable && !isPhonePaused && !mcp.endpoint.isEmpty && !mcp.token.isEmpty,
                             endpoint: mcp.endpoint, token: mcp.token, device: link.serial, channel: mcp.channel)
    }

    var workstationConnection: WorkstationConnection {
        let prefs = connectionPreferences
        let local: String? = link.serial != nil ? link.transport : (mcp.localOnline && prefs?.localMcp != false ? "本地" : nil)
        let remoteEnabled = prefs?.remote != false
        return WorkstationConnection(paused: isPhonePaused, local: local, direct: mcp.directOnline,
                                     remote: remoteEnabled && mcp.remoteOnline, checking: link.isChecking || link.isReconnecting,
                                     remoteChecking: remoteEnabled && mcp.remoteChecking, remoteExpected: remoteEnabled && mcp.remoteConfigured == true)
    }

    var workstationDeviceName: String {
        if link.serial != nil || link.isUnverified { return link.headline }
        switch workstationConnection.phase {
        case .online:
            if let model = remoteControls.currentModel, !model.isEmpty {
                return model == "PGT-AN20" ? "荣耀 PGT-AN20" : model
            }
            return link.remoteConnected ? link.headline : "已配对手机"
        case .paused: return "手机工位已暂停"
        case .checking: return "正在连接手机…"
        case .offline: return "手机未连接"
        }
    }
}
