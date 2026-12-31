import Foundation
import Observation

/// Each connection opens a new shell on the Zero. Closing the connection ends it.
@MainActor @Observable
public final class TerminalLink {
    public enum State: Equatable {
        case idle
        case connecting
        case live
        case waiting(ZeroError, seconds: Int)
        case failed(ZeroError)
    }

    public private(set) var state: State = .idle
    /// Deliver any buffered output as soon as the view attaches.
    @ObservationIgnored public var onOutput: ((Data) -> Void)? {
        didSet {
            guard let onOutput, !early.isEmpty else { return }
            onOutput(early)
            early = Data()
        }
    }

    @ObservationIgnored private var early = Data()
    @ObservationIgnored private var socket: URLSessionWebSocketTask?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var backoff = Backoff()
    @ObservationIgnored private var size: (cols: Int, rows: Int)?
    @ObservationIgnored private var opened = false

    /// Reset the old shell’s alternate screen, mouse tracking, arrow keys and paste mode.
    static let leftovers = "\u{1b}[?1049l\u{1b}[?1000l\u{1b}[?1002l\u{1b}[?1003l\u{1b}[?1006l\u{1b}[?2004l\u{1b}[?1l\u{1b}[?25h\u{1b}[0m"

    public init() {}

    public func start(_ client: ZeroClient) {
        stop()
        backoff.reset()
        let run = generation
        Task { await loop(client, run) }
    }

    public func stop() {
        generation += 1
        socket?.cancel(with: .normalClosure, reason: nil)
        socket = nil
        state = .idle
    }

    /// Start with an empty terminal after pairing again.
    public func forgetSession() {
        stop()
        if opened { deliver(Data((Self.leftovers + "\u{1b}[2J\u{1b}[3J\u{1b}[H").utf8)) }
        opened = false
    }

    /// URLSession preserves message order.
    public func send(_ data: Data) {
        guard state == .live else { return }
        socket?.send(.data(data)) { _ in }
    }

    public func resize(cols: Int, rows: Int) {
        guard cols > 0, rows > 0, cols < 1000, rows < 1000 else { return }
        size = (cols, rows)
        sendSize()
    }

    private func sendSize() {
        guard let size else { return }
        socket?.send(.string("{\"t\":\"resize\",\"cols\":\(size.cols),\"rows\":\(size.rows)}")) { _ in }
    }

    private func deliver(_ data: Data) {
        if let onOutput { onOutput(data) } else { early.append(data) }
    }

    private func loop(_ client: ZeroClient, _ run: Int) async {
        while run == generation {
            state = .connecting
            let ws = client.webSocket("/ws/term")
            socket = ws
            ws.resume()
            sendSize()
            let guardTask = Task { await watch(ws, run) }
            let error = await receive(ws, run)
            guardTask.cancel()
            ws.cancel()
            guard run == generation else { return }
            socket = nil
            let reason = ZeroClient.socketError(error, ws)
            if reason == .unauthorized || reason == .blockedByATS {
                state = .failed(reason)
                return
            }
            for left in stride(from: backoff.next(), to: 0, by: -1) {
                state = .waiting(reason, seconds: left)
                try? await Task.sleep(for: .seconds(1))
                guard run == generation else { return }
            }
        }
    }

    private func receive(_ ws: URLSessionWebSocketTask, _ run: Int) async -> Error {
        do {
            while true {
                let message = try await ws.receive()
                guard run == generation else { return CancellationError() }
                if state != .live { becameLive() }
                switch message {
                case .data(let data): deliver(data)
                case .string(let text): deliver(Data(text.utf8))
                @unknown default: break
                }
            }
        } catch {
            return error
        }
    }

    private func becameLive() {
        if opened {
            let banner = ZeroKitStrings.text("terminal.newShell")
            deliver(Data((Self.leftovers + "\r\n\u{1b}[2m— \(banner) —\u{1b}[0m\r\n").utf8))
        }
        opened = true
        backoff.reset()
        state = .live
    }

    /// Allow eight seconds to connect, then check the connection every ten seconds.
    private func watch(_ ws: URLSessionWebSocketTask, _ run: Int) async {
        func alive() -> Bool { run == generation && ws === socket && !Task.isCancelled }
        try? await Task.sleep(for: .seconds(8))
        if alive(), ws.response == nil { ws.cancel(); return }
        let pong = Flag()
        while alive() {
            pong.value = false
            ws.sendPing { error in if error == nil { pong.value = true } }
            try? await Task.sleep(for: .seconds(10))
            if alive(), !pong.value { ws.cancel(); return }
        }
    }
}
