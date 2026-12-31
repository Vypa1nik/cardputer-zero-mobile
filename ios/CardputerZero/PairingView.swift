import ZeroKit
import SwiftUI

struct PairingView: View {
    private enum Phase {
        case ready
        case starting
        case waiting(PairStart, until: Date)
        case failed(String)
    }

    @Environment(AppModel.self) private var model
    @Environment(ConnectionModel.self) private var connection
    @Environment(\.scenePhase) private var scene
    @State private var phase: Phase = .ready
    @State private var job: Task<Void, Never>?

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.sectionSpacing) {
                Image(systemName: "link.circle.fill")
                    .font(.system(size: 64))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                content
                if job != nil {
                    Button("common.cancel", role: .cancel, action: cancel)
                } else {
                    Button("pair.change") { model.tab = .zero }
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: Theme.setupWidth)
            .padding(Theme.sectionSpacing)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center)
        .background(Theme.background)
        .onDisappear(perform: cancel)
        .onChange(of: model.tab) { _, tab in if tab != .screen { cancel() } }
        .onChange(of: scene) { _, phase in if phase == .background { cancel() } }
    }

    @ViewBuilder private var content: some View {
        switch phase {
        case .ready:
            Text("pair.title").font(.title2.bold())
            Text(model.address.text).monospacedDigit().privacySensitive()
            Text("pair.intro").foregroundStyle(.secondary)
            startButton("common.pair")
        case .starting:
            ProgressView("common.connecting")
        case .waiting(let start, let until):
            Text(start.requiresCodeEntry ? String(localized: "pair.enter") : String(localized: "pair.compare"))
                .font(.title2.bold())
            if scene == .active {
                Text(start.code)
                    .font(.system(size: 56, weight: .bold, design: .monospaced))
                    .foregroundStyle(.tint)
                    .accessibilityLabel(String.localizedStringWithFormat(String(localized: "pair.code"), start.code.map(String.init).joined(separator: " ")))
                    .privacySensitive()
            }
            Text(start.requiresCodeEntry ? String(localized: "pair.typeHint") : String(localized: "pair.compareHint"))
                .foregroundStyle(.secondary)
            HStack(spacing: Theme.keySpacing) {
                Text("pair.remaining")
                Text(timerInterval: Date.now...max(until, .now), countsDown: true).monospacedDigit()
            }
            .font(.callout)
        case .failed(let text):
            Text("pair.failed").font(.title2.bold())
            Text(text).foregroundStyle(.secondary)
            startButton("common.retry")
        }
    }

    private func startButton(_ title: LocalizedStringKey) -> some View {
        Button {
            guard job == nil, model.isCurrent, scene == .active else { return }
            phase = .starting
            job = model.runOperation { await pair() }
        } label: {
            Text(title).font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent)
        .foregroundStyle(Theme.onAccent)
    }

    private func cancel() {
        job?.cancel()
        job = nil
        phase = .ready
    }

    private func pair() async {
        // A cancelled start may still finish. Give each attempt its own temporary
        // cookie owner, shared by that attempt’s start, status and cancel calls.
        let client = ZeroClient(address: model.address, credential: nil)
        defer { if !Task.isCancelled { job = nil } }
        do {
            try await client.verifyServer()
            try Task.checkCancellation()
            // Let start finish even on cancellation so we can release Zero’s keyboard by ID.
            let start = try await Task { try await client.pairStart() }.value
            defer { Task { await client.pairCancel(id: start.id) } }
            try Task.checkCancellation()
            let deadline = Date.now.addingTimeInterval(Double(start.expiresIn))
            phase = .waiting(start, until: deadline)
            while !Task.isCancelled, Date.now < deadline {
                try await Task.sleep(for: .seconds(1))
                let state: PairState, credential: ZeroCredential?
                do {
                    (state, credential) = try await client.pairStatus(id: start.id)
                } catch {
                    // A brief outage need not end an outstanding challenge.
                    guard ZeroError(error) == .unreachable, !Task.isCancelled else { throw error }
                    continue
                }
                try Task.checkCancellation()
                guard model.isCurrent, model.tab == .screen, scene != .background else { return }
                switch state {
                case .waiting: continue
                case .approved:
                    guard let credential else { throw ZeroError.badResponse }
                    try connection.paired(credential, from: model)
                case .denied: phase = .failed(String(localized: "pair.denied"))
                case .expired: phase = .failed(String(localized: "pair.expired"))
                case .unavailable: phase = .failed(String(localized: "pair.unavailable"))
                }
                return
            }
            if !Task.isCancelled { phase = .failed(String(localized: "pair.expired")) }
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return }
            phase = .failed((error as? KeychainError)?.localizedDescription ?? ZeroError(error).text)
        }
    }
}
