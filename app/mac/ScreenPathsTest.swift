import AppKit
import Foundation

@main enum ScreenPathsTest {
    @MainActor static func main() throws {
        let remote = ScreenSession.launchPlan(target: .embedded, hasRemote: true, hasNativeFrame: false)
        precondition(remote.transport == .remote && remote.presentation == .embedded && remote.nativeInput,
                     "remote shell path keeps input")
        let menu = ScreenSession.launchPlan(target: .detached, hasRemote: true, hasNativeFrame: false, remoteInput: false)
        precondition(menu.transport == .remote && menu.presentation == .detached && !menu.nativeInput,
                     "menu bar projection is view only")
        let local = ScreenSession.launchPlan(target: .embedded, hasRemote: false, hasNativeFrame: true, remoteInput: false)
        precondition(local.transport == .localNative && local.nativeInput,
                     "local adb frame source stays native and controllable")
        let script = ScreenSession.launchPlan(target: .detached, hasRemote: false, hasNativeFrame: false)
        precondition(script.transport == .scrcpy && script.presentation == .externalScrcpy && !script.nativeInput,
                     "no remote and no frame source stays on scrcpy")

        precondition(ScreenControlCopy.allowsRemoteInput(nil) && ScreenControlCopy.allowsRemoteInput("shell"))
        precondition(!ScreenControlCopy.allowsRemoteInput("projection"))
        precondition(ScreenControlCopy.readyDetail("projection").contains("只看画面"))
        precondition(ScreenControlCopy.inputHint("shell") == "支持鼠标与键盘操控")
        precondition(ScreenControlCopy.connectingDetail(readOnly: true).contains("只看画面"))
        let permission = ScreenControlCopy.gate("远程「投屏与操控」未授权，请在手机「权限与检查 → 远程访问范围」中允许。", scopes: ["screen"])
        precondition(permission?.destination == .authorize && permission?.action == "去授权")
        let relay = ScreenControlCopy.gate("请先连接远程中继")
        precondition(relay?.destination == .connection && relay?.action == "连接设置")
        let files = ScreenControlCopy.gate("请在手机权限页允许所有文件访问")
        precondition(files?.destination == .features)
        let model = ScreenControlCopy.gate("当前机型尚未验证，远程设备操作未启用。")
        precondition(model?.action == nil && model?.destination == .note)

        precondition(!RemoteScreenSession.recordingStopsOnSizeChange(recording: false, previousWidth: 720, previousHeight: 1600, nextWidth: 1600, nextHeight: 720))
        precondition(RemoteScreenSession.recordingStopsOnSizeChange(recording: true, previousWidth: 720, previousHeight: 1600, nextWidth: 1600, nextHeight: 720))
        precondition(!RemoteScreenSession.recordingStopsOnSizeChange(recording: true, previousWidth: 720, previousHeight: 1600, nextWidth: 720, nextHeight: 1600))

        let session = RemoteScreenSession()
        session.acceptsInput = false
        session.sendNavigationKey(4)
        precondition(session.rejectedInput == 2 && !session.hasEnded && !session.isNativeInputSupported,
                     "projection input is dropped without ending the mirror")
        let audioOff = try ScreenPacket(Data([2, 0, 0, 0, 0]))
        precondition(audioOff.channel == 2 && ScreenPacket.number(audioOff.payload) == 0,
                     "audio off lets a video-only recording start")
        try session.receive(audioOff)
        var sessionPacket = Data(count: 13)
        sessionPacket[0] = 1
        sessionPacket[1] = 0x80
        sessionPacket[8] = 2
        sessionPacket[12] = 2
        try session.receive(ScreenPacket(sessionPacket))
        print("screen paths ok")
    }
}
