import Foundation
import Observation

/// Receives frames from the Zero, sends keystrokes and reconnects after a drop.
@MainActor @Observable
public final class ScreenLink {
    public enum State: Equatable {
        case idle
        case connecting
        case live
        /// Connected, but the Zero has not sent a frame yet.
        case noSignal
        case waiting(ZeroError, seconds: Int)
        case failed(ZeroError)
    }

    public private(set) var state: State = .idle
    private var hasBlackFrame = false
    /// The live frame is entirely black. Keys still work and can wake the display.
    public var isDisplayAsleep: Bool { state == .live && hasBlackFrame }
    /// A short notice, for example when the Zero keyboard lacks a character.
    public var notice: String?
    @ObservationIgnored public let buffer = FrameBuffer()
    /// Capture more frequently during motion. Disable only for benchmarks.
    @ObservationIgnored public var boost = true
    @ObservationIgnored private let activity = Activity()
    /// Total frames received, for benchmarks.
    public var received: Int { activity.received }

    @ObservationIgnored private var socket: URLSessionWebSocketTask?
    /// Keeps capture running until the primary connection receives its first frame.
    @ObservationIgnored private var waker: URLSessionWebSocketTask?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var ledger = KeyLedger()
    @ObservationIgnored private var backoff = Backoff()
    @ObservationIgnored private var pressedAt: [Int: ContinuousClock.Instant] = [:]
    @ObservationIgnored private var typing: [(code: Int, shift: Bool)] = []
    @ObservationIgnored private var typer: Task<Void, Never>?

    /// Apps on the Zero poll key states and may miss shorter presses.
    private static let minimumPress: Duration = .milliseconds(60)
    private static let repeatDelay: Duration = .milliseconds(400)
    private static let repeatInterval: Duration = .milliseconds(110)

    public init() {}

    // MARK: Connection

    public func start(_ client: ZeroClient) {
        stop()
        backoff.reset()
        let run = generation
        Task { await loop(client, run) }
    }

    /// Release held keys before closing the socket.
    public func stop() {
        generation += 1
        let closing = socket
        releaseAllKeys { closing?.cancel(with: .normalClosure, reason: nil) }
        socket = nil
        closeWaker()
        state = .idle
    }

    private func closeWaker() {
        waker?.cancel(with: .normalClosure, reason: nil)
        waker = nil
    }

    /// After the last viewer leaves, ZeroDesk 0.4.2 restarts its frame counter. A new viewer
    /// gets a stale high-numbered frame, then nothing until the counter catches up. Wake
    /// capture with the first connection and stream over a second, overlapping connection.
    private func wake(_ client: ZeroClient, _ run: Int) async -> (error: Error, ws: URLSessionWebSocketTask)? {
        let ws = client.webSocket("/ws/screen")
        socket = ws
        waker = ws
        ws.resume()
        let guardTask = Task { await watch(ws, run) }
        defer { guardTask.cancel() }
        do { _ = try await ws.receive() } catch { return (error, ws) }
        // Allow a fresh capture. The Zero takes one at least every 100 ms.
        try? await Task.sleep(for: .milliseconds(250))
        return nil
    }

    private func loop(_ client: ZeroClient, _ run: Int) async {
        while run == generation {
            state = .connecting
            buffer.reset()
            activity.reset()
            var failure = await wake(client, run)
            guard run == generation else { return }
            if failure == nil {
                let ws = client.webSocket("/ws/screen")
                socket = ws
                ws.resume()
                let guardTask = Task { await watch(ws, run) }
                let boostTask = Task { [activity, boost] in if boost { await Self.pulse(ws, activity) } }
                failure = (await receive(ws, run), ws)
                guardTask.cancel()
                boostTask.cancel()
                ws.cancel()
            }
            guard run == generation, let (error, ws) = failure else { return }
            closeWaker()
            socket = nil
            cancelTyping()
            _ = ledger.releaseAll()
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

    /// Receive and decode frames off the main thread until the connection ends.
    private nonisolated func receive(_ ws: URLSessionWebSocketTask, _ run: Int) async -> Error {
        var lastBlack: Bool?
        do {
            while true {
                switch try await ws.receive() {
                case .data(let data):
                    // A malformed message ends the stream. Reconnect for a fresh base frame.
                    try buffer.apply(data)
                    activity.frame()
                    // Only the first frame and black/nonblack transitions need the main actor.
                    let black = buffer.isBlack
                    if black != lastBlack {
                        lastBlack = black
                        await updateDisplay(ws, run, black: black)
                    }
                case .string:
                    await inputRejected(run)
                @unknown default:
                    break
                }
            }
        } catch {
            return error
        }
    }

    private func updateDisplay(_ ws: URLSessionWebSocketTask, _ run: Int, black: Bool) {
        guard run == generation, ws === socket else { return }
        hasBlackFrame = black
        guard state != .live else { return }
        closeWaker()
        let (codes, mark) = ledger.releaseAfterReconnect()
        if !codes.isEmpty {
            for code in codes { send(code, .up) }
            // The server answers the ping after processing all preceding messages.
            ws.sendPing { [weak self] error in
                guard error == nil else { return }
                Task { @MainActor in self?.ledger.confirm(mark) }
            }
        }
        backoff.reset()
        state = .live
    }

    private func inputRejected(_ run: Int) {
        guard run == generation else { return }
        notice = ZeroKitStrings.text("screen.rejected")
    }

    /// Monitor connection setup, then check every ten seconds for a response.
    private func watch(_ ws: URLSessionWebSocketTask, _ run: Int) async {
        func alive() -> Bool { run == generation && ws === socket && !Task.isCancelled }
        try? await Task.sleep(for: .milliseconds(2500))
        if alive(), state == .connecting, ws.response != nil { state = .noSignal }
        try? await Task.sleep(for: .milliseconds(5500))
        if alive(), ws.response == nil { ws.cancel(); return }
        let pong = Flag()
        while alive() {
            pong.value = false
            ws.sendPing { error in if error == nil { pong.value = true } }
            try? await Task.sleep(for: .seconds(10))
            if alive(), !pong.value { ws.cancel(); return }
        }
    }

    /// During motion request around 60 frames per second after a key press, otherwise 30.
    /// Send no pulses when the screen is still.
    private nonisolated static func pulse(_ ws: URLSessionWebSocketTask, _ activity: Activity) async {
        while !Task.isCancelled {
            let pause = activity.pulseInterval()
            if pause != nil {
                ws.send(.string(KeyLedger.message(ZeroKey.pulse, .up))) { _ in }
                if let sent = activity.beginPing() {
                    ws.sendPing { error in if error == nil { activity.endPing(sent) } }
                }
            }
            try? await Task.sleep(for: pause ?? .milliseconds(25))
        }
    }

    // MARK: Keys

    public func keyDown(_ code: Int, repeats: Bool = false) {
        guard state == .live else { return }
        if ledger.isPressed(code) { finishRelease(code) }
        ledger.press(code)
        let stamp = ContinuousClock.now
        pressedAt[code] = stamp
        send(code, .down)
        guard repeats else { return }
        Task {
            try? await Task.sleep(for: Self.repeatDelay)
            while ledger.isPressed(code), pressedAt[code] == stamp {
                send(code, .hold)
                try? await Task.sleep(for: Self.repeatInterval)
            }
        }
    }

    public func keyUp(_ code: Int) {
        guard let stamp = pressedAt[code] else { return }
        let missing = Self.minimumPress - (ContinuousClock.now - stamp)
        guard missing > .zero else { return finishRelease(code) }
        Task {
            try? await Task.sleep(for: missing)
            if pressedAt[code] == stamp { finishRelease(code) }
        }
    }

    private func finishRelease(_ code: Int) {
        pressedAt[code] = nil
        if ledger.release(code) { send(code, .up) }
    }

    public func releaseAllKeys() { releaseAllKeys {} }

    private func releaseAllKeys(then done: @escaping @Sendable () -> Void) {
        cancelTyping()
        pressedAt.removeAll()
        let codes = ledger.releaseAll()
        guard let socket, let last = codes.last else { return done() }
        for code in codes.dropLast() { send(code, .up) }
        socket.send(.string(KeyLedger.message(last, .up))) { _ in done() }
    }

    /// Type one character at a time, using Shift for uppercase letters and symbols.
    public func type(_ text: String) {
        guard state == .live else { return }
        for ch in text {
            if let stroke = ZeroKey.stroke(for: ch) {
                typing.append(stroke)
            } else {
                notice = ZeroKitStrings.text("screen.unsupported", String(ch))
            }
        }
        startTyping()
    }

    public func tap(_ code: Int) {
        guard state == .live else { return }
        typing.append((code, false))
        startTyping()
    }

    private func startTyping() {
        guard typer == nil, !typing.isEmpty else { return }
        typer = Task {
            while !typing.isEmpty, !Task.isCancelled {
                let (code, shift) = typing.removeFirst()
                if shift { keyDown(ZeroKey.shift) }
                keyDown(code)
                try? await Task.sleep(for: Self.minimumPress)
                if Task.isCancelled { return }
                finishRelease(code)
                if shift { finishRelease(ZeroKey.shift) }
                try? await Task.sleep(for: .milliseconds(25))
            }
            if !Task.isCancelled { typer = nil }
        }
    }

    private func cancelTyping() {
        typer?.cancel()
        typer = nil
        typing.removeAll()
    }

    /// Send directly so URLSession preserves order across messages.
    private func send(_ code: Int, _ action: KeyAction) {
        activity.key()
        socket?.send(.string(KeyLedger.message(code, action))) { _ in }
    }

    #if DEBUG
    /// Display a sample frame without a Zero for layout previews.
    public func showDemo(_ frame: Data) {
        stop()
        guard (try? buffer.apply(frame)) != nil else { return }
        hasBlackFrame = buffer.isBlack
        state = .live
    }
    #endif
}

/// Tracks recent input, frame updates and whether the network is keeping up.
final class Activity: @unchecked Sendable {
    typealias Instant = ContinuousClock.Instant
    /// Ping replies queue behind frames, so slow replies indicate congestion.
    static let slowReply: Duration = .milliseconds(150)
    static let slowPause: Duration = .seconds(3)

    private let lock = NSLock()
    private var count = 0
    private var lastKey: Instant?
    private var lastFrame: Instant?
    private var pingSent: Instant?
    private var lastPing: Instant?
    private var slowUntil: Instant?

    func key(_ now: Instant = .now) { lock.withLock { lastKey = now } }
    func frame(_ now: Instant = .now) { lock.withLock { lastFrame = now; count += 1 } }
    var received: Int { lock.withLock { count } }

    /// Delay before the next pulse, or nil if no pulse is needed.
    func pulseInterval(_ now: Instant = .now) -> Duration? {
        lock.withLock {
            if let sent = pingSent, now - sent > Self.slowReply { slowUntil = now + Self.slowPause }
            if let slowUntil, now < slowUntil { return nil }
            if let lastKey, now - lastKey < .milliseconds(800) { return .milliseconds(15) }
            if let lastFrame, now - lastFrame < .milliseconds(250) { return .milliseconds(30) }
            return nil
        }
    }

    /// Allow only one outstanding ping and at most two per second.
    func beginPing(_ now: Instant = .now) -> Instant? {
        lock.withLock {
            if pingSent != nil { return nil }
            if let lastPing, now - lastPing < .milliseconds(500) { return nil }
            pingSent = now
            lastPing = now
            return now
        }
    }

    func endPing(_ sent: Instant, _ now: Instant = .now) {
        lock.withLock {
            guard pingSent == sent else { return }
            pingSent = nil
            if now - sent > Self.slowReply { slowUntil = now + Self.slowPause }
        }
    }

    /// Do not wait for an outstanding ping from a previous connection.
    func reset() { lock.withLock { lastKey = nil; lastFrame = nil; pingSent = nil; lastPing = nil; slowUntil = nil } }
}

final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = false
    var value: Bool {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
