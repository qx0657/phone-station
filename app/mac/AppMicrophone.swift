import CoreAudio
import Foundation

/// Reads the phone's standard-mode microphone from the local gateway and writes it to the virtual input.
final class AppMicrophoneRelay: NSObject, URLSessionWebSocketDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "phonestation.app-microphone")
    private var session: URLSession?
    private var socket: URLSessionWebSocketTask?
    private var parser = MicrophonePCM()

    func connect(token: String) {
        guard let url = AppMicrophoneChannel.endpoint(), !token.isEmpty else { return }
        socket?.cancel(with: .goingAway, reason: nil)
        session?.invalidateAndCancel()
        queue.sync { parser = MicrophonePCM() }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let next = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        let task = next.webSocketTask(with: request)
        session = next
        socket = task
        task.resume()
        receive(task)
    }

    private func receive(_ task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            guard let self, self.socket === task else { return }
            switch result {
            case let .success(message):
                if case let .data(data) = message {
                    self.queue.async { self.play(data, task: task) }
                }
                self.receive(task)
            case .failure:
                break
            }
        }
    }

    private func play(_ data: Data, task: URLSessionWebSocketTask) {
        let device = MicrophoneAudio.virtualDevice()
        guard device != AudioObjectID(kAudioObjectUnknown) else { return }
        do {
            for block in try parser.push(data) {
                if !MicrophoneAudio.write(block, to: device) {
                    task.cancel(with: .goingAway, reason: nil)
                    return
                }
            }
        } catch {
            task.cancel(with: .goingAway, reason: nil)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
