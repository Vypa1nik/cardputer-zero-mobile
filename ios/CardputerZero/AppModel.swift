import Foundation
import ZeroKit
import Observation
import SwiftUI

/// The selected endpoint is the only connection setting kept in defaults.
@MainActor @Observable
final class ConnectionModel {
    private static let addressKey = "address"
    private(set) var session: AppModel?
    var failure: String?

    init() { LocalCopies.clean() }

    var rememberedAddress: ZeroAddress? {
        UserDefaults.standard.string(forKey: Self.addressKey).flatMap { ZeroAddress($0) }
    }

    func connect(to address: ZeroAddress) async throws {
        try Task.checkCancellation()
        let previous = session
        let guest = ZeroClient(address: address, credential: nil)
        try await guest.verifyServer()
        try Task.checkCancellation()
        guard session === previous else { throw CancellationError() }
        let credential = try KeychainStore.load(address)
        UserDefaults.standard.set(address.text, forKey: Self.addressKey)
        replace(with: AppModel(address: address, credential: credential))
    }

    func paired(_ credential: ZeroCredential, from source: AppModel) throws {
        try Task.checkCancellation()
        guard source === session, !source.isPaired else { throw CancellationError() }
        try KeychainStore.save(credential, for: source.address)
        replace(with: AppModel(address: source.address, credential: credential))
    }

    func forgetPairing(from source: AppModel) {
        guard source === session else { return }
        do {
            try KeychainStore.delete(source.address)
            replace(with: AppModel(address: source.address, credential: nil))
        } catch { failure = error.localizedDescription }
    }

    private func replace(with model: AppModel) {
        session?.stop()
        session = model
    }
}

/// A tab tree belongs to exactly one endpoint and authentication state. Even a
/// delayed callback from a dismissed view cannot pick up another device’s key.
@MainActor @Observable
final class AppModel {
    let client: ZeroClient
    var address: ZeroAddress { client.address }
    var isPaired: Bool { client.credential != nil }
    var tab: AppTab = .screen
    let link = ScreenLink()
    let terminal = TerminalLink()
    let store = StoreModel()
    var zeroPath = NavigationPath()
    private(set) var isCurrent = true

    fileprivate init(address: ZeroAddress, credential: ZeroCredential?) {
        client = ZeroClient(address: address, credential: credential)
    }

    // Keep transfers alive across tab changes, but never across sessions.
    @ObservationIgnored private var operations: [UUID: Task<Void, Never>] = [:]

    @discardableResult
    func runOperation(_ operation: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let id = UUID()
        let task = Task {
            defer { operations[id] = nil }
            guard isCurrent, !Task.isCancelled else { return }
            await operation()
        }
        operations[id] = task
        return task
    }

    fileprivate func stop() {
        isCurrent = false
        for task in operations.values { task.cancel() }
        operations.removeAll()
        link.stop()
        terminal.forgetSession()
        store.reset()
    }
}
