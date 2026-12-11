import AppKit
import Foundation

@main enum ScreenPresentationTest {
    @MainActor static func main() {
        let embeddedRemote = ScreenSession.launchPlan(target: .embedded, hasRemote: true, hasNativeFrame: false)
        precondition(embeddedRemote.transport == .remote && embeddedRemote.presentation == .embedded && embeddedRemote.nativeInput,
                     "screen page remote mirror stays in the page")
        let detachedRemote = ScreenSession.launchPlan(target: .detached, hasRemote: true, hasNativeFrame: true)
        precondition(detachedRemote.transport == .remote && detachedRemote.presentation == .detached,
                     "menu and overview remote mirror open a window")
        let embeddedLocal = ScreenSession.launchPlan(target: .embedded, hasRemote: false, hasNativeFrame: true)
        precondition(embeddedLocal.transport == .localNative && embeddedLocal.presentation == .embedded && embeddedLocal.nativeInput,
                     "screen page local mirror stays in the page with native input")
        let detachedLocal = ScreenSession.launchPlan(target: .detached, hasRemote: false, hasNativeFrame: true)
        precondition(detachedLocal.transport == .localNative && detachedLocal.presentation == .detached,
                     "menu local mirror opens a window")
        let fallback = ScreenSession.launchPlan(target: .embedded, hasRemote: false, hasNativeFrame: false)
        precondition(fallback.transport == .scrcpy && fallback.presentation == .externalScrcpy,
                     "screen page without a frame source uses scrcpy")
        let menuFallback = ScreenSession.launchPlan(target: .detached, hasRemote: false, hasNativeFrame: false)
        precondition(menuFallback.presentation == .externalScrcpy, "menu without a frame source uses scrcpy")
        precondition(ScreenSession.launchPlan(target: .embedded, hasRemote: true, hasNativeFrame: true).transport == .remote,
                     "remote route wins over a local frame source")

        precondition(ScreenSession.workspaceCloseEffect(presentation: .embedded, isRecording: true) == .detach)
        precondition(ScreenSession.workspaceCloseEffect(presentation: .embedded, isRecording: false) == .stop)
        precondition(ScreenSession.workspaceCloseEffect(presentation: .detached, isRecording: true) == .keep)
        precondition(ScreenSession.workspaceCloseEffect(presentation: .externalScrcpy, isRecording: false) == .keep)
        precondition(ScreenSession.workspaceCloseEffect(presentation: .idle, isRecording: false) == .keep)

        let connecting = ScreenSession(feedback: StationFeedback())
        connecting.placeConnectingMirror(target: .embedded, recording: false)
        connecting.handleWorkspaceWindowClosed()
        precondition(connecting.presentation == .idle && !connecting.isMirroring && connecting.remoteHasEnded,
                     "closing the workspace during an in-page connect stops the stream")

        let connectingRecord = ScreenSession(feedback: StationFeedback())
        connectingRecord.placeConnectingMirror(target: .embedded, recording: true)
        connectingRecord.handleWorkspaceWindowClosed()
        precondition(connectingRecord.presentation == .detached && connectingRecord.isRecording && !connectingRecord.remoteHasEnded,
                     "closing the workspace during an in-page recording connect pops the mirror out")

        let connectingDetached = ScreenSession(feedback: StationFeedback())
        connectingDetached.placeConnectingMirror(target: .detached, recording: false)
        connectingDetached.handleWorkspaceWindowClosed()
        precondition(connectingDetached.presentation == .idle && connectingDetached.isConnecting && connectingDetached.isMirroring && !connectingDetached.remoteHasEnded,
                     "a detached connect keeps running when the workspace closes")

        let recording = ScreenSession(feedback: StationFeedback())
        recording.placeRunningMirror(presentation: .embedded, recording: true, remote: true)
        recording.handleWorkspaceWindowClosed()
        precondition(recording.presentation == .detached && recording.isRecording && recording.isMirroring,
                     "closing the workspace while recording pops the mirror out")
        precondition(!recording.remoteHasEnded, "pop-out does not stop the stream")

        let quiet = ScreenSession(feedback: StationFeedback())
        quiet.placeRunningMirror(presentation: .embedded, recording: false, remote: true)
        quiet.handleWorkspaceWindowClosed()
        precondition(quiet.presentation == .idle && !quiet.isMirroring && quiet.remoteHasEnded,
                     "closing the workspace stops an embedded mirror that is not recording")

        let detached = ScreenSession(feedback: StationFeedback())
        detached.placeRunningMirror(presentation: .detached, recording: true, remote: true)
        detached.handleWorkspaceWindowClosed()
        precondition(detached.presentation == .detached && detached.isRecording && !detached.remoteHasEnded,
                     "a detached window keeps running")

        let external = ScreenSession(feedback: StationFeedback())
        external.placeRunningMirror(presentation: .externalScrcpy, recording: true, remote: false)
        external.handleWorkspaceWindowClosed()
        precondition(external.presentation == .externalScrcpy && external.isRecording && external.isMirroring && !external.remoteHasEnded,
                     "scrcpy keeps running")

        let move = ScreenSession(feedback: StationFeedback())
        move.placeRunningMirror(presentation: .embedded, recording: true, remote: true)
        move.detachMirror()
        precondition(move.presentation == .detached && move.isRecording && !move.remoteHasEnded, "detach keeps the recording")
        move.attachMirror()
        precondition(move.presentation == .embedded && move.isRecording && !move.remoteHasEnded,
                     "attach returns to the page without stopping")
        move.detachMirror()
        precondition(move.presentation == .detached)
        move.detachMirror()
        precondition(move.presentation == .detached, "detach is only from the embedded presentation")

        let host = NSView(frame: NSRect(x: 0, y: 0, width: 120, height: 260))
        let screen = RemoteScreenSession()
        var hostEnded = false
        screen.onEnded = { _, _ in hostEnded = true }
        screen.ensureRendererView()
        screen.attachEmbeddedHost(host)
        screen.detachEmbeddedHost(host)
        precondition(screen.hostedRenderer?.superview == nil && !screen.hasEnded && !hostEnded, "dismantle only detaches")
        let next = NSView(frame: host.frame)
        screen.attachEmbeddedHost(next)
        precondition(screen.hostedRenderer?.superview === next && !hostEnded, "a new host shows the same renderer")

        print("ScreenPresentationTest passed")
    }
}
