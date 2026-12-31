import ZeroKit
import SwiftUI

/// The catalog and install outlive the detail page, but not the session.
@MainActor @Observable
final class StoreModel {
    struct Job: Equatable {
        let id: String
        let title: String
        var log = InstallLog()
        /// Zero accepted the password and started work.
        var accepted = false
    }

    private(set) var apps: [StoreApp]?
    private(set) var error: ZeroError?
    private(set) var job: Job?
    /// Show each install result once.
    var result: String?
    @ObservationIgnored private var active = true
    @ObservationIgnored private var installTask: Task<Void, Never>?

    /// Discard this store when switching endpoints or pairing again.
    func reset() {
        active = false
        installTask?.cancel()
        installTask = nil
        result = nil
        job = nil
        apps = nil
        error = nil
    }

    func load(_ client: ZeroClient, refresh: Bool = false) async {
        guard active, !Task.isCancelled else { return }
        if apps == nil { error = nil }
        do {
            let list = try await client.store(refresh: refresh)
            guard active, !Task.isCancelled else { return }
            apps = list.sorted { ($0.update ? 1 : 0, $0.updated) > ($1.update ? 1 : 0, $1.updated) }
            error = nil
        } catch {
            guard active, !Task.isCancelled else { return }
            if apps == nil { self.error = ZeroError(error) } else { result = Self.text(ZeroError(error)) }
        }
    }

    func install(_ app: StoreApp, password: String, client: ZeroClient) {
        guard active, job == nil, !app.isZeroDesk, !password.isEmpty else { return }
        job = Job(id: app.id, title: app.title)
        UIApplication.shared.isIdleTimerDisabled = true
        // Request background time for a short installation.
        let background = UIApplication.shared.beginBackgroundTask()
        installTask = Task {
            defer {
                UIApplication.shared.isIdleTimerDisabled = false
                if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
                installTask = nil
            }
            guard active, !Task.isCancelled else { return }
            var text: String
            do {
                try await client.install(id: app.id, password: password) { [weak self] log in
                    self?.job?.accepted = true
                    self?.job?.log = log
                }
                text = String.localizedStringWithFormat(String(localized: "store.success"), app.title)
            } catch let e as InstallError { text = e.text } catch { text = Self.text(ZeroError(error)) }
            await load(client)
            guard active, !Task.isCancelled else { return }
            job = nil
            result = text
        }
    }

    static func text(_ error: ZeroError) -> String {
        if case .server(502, let why) = error { return String.localizedStringWithFormat(String(localized: "store.unreachable"), why) }
        return error.text
    }
}
