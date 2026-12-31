import ZeroKit
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(ConnectionModel.self) private var connection
    @Environment(\.scenePhase) private var phase

    private var activeTab: AppTab? {
        model.isCurrent && model.isPaired && phase != .background ? model.tab : nil
    }

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.tab) {
            ForEach(AppTab.enabled, id: \.self) { tab in
                tab.content
                    .tabItem { Label(tab.title, systemImage: tab.symbol) }
                    .tag(tab)
            }
        }
        .onChange(of: activeTab, initial: true) { _, selected in
            // Stop the previous stream before opening another shell or display.
            if selected != .screen { stopLink() }
            if selected != .terminal { model.terminal.stop() }
            if selected == .screen { model.link.start(model.client) }
            if selected == .terminal { model.terminal.start(model.client) }
        }
        .onChange(of: phase) { _, phase in
            // An interruption must release keys even without a trip to the background.
            if phase == .inactive { model.link.releaseAllKeys() }
        }
        .alert("store.title", isPresented: Binding(get: { model.store.result != nil }, set: { if !$0 { model.store.result = nil } }),
               presenting: model.store.result) { _ in Button("common.ok") {} } message: { Text($0) }
        .alert("common.error", isPresented: Binding(get: { connection.failure != nil }, set: { if !$0 { connection.failure = nil } }),
               presenting: connection.failure) { _ in Button("common.ok") {} } message: { Text($0) }
    }

    private func stopLink() {
        guard model.link.state != .idle else { return }
        // Allow key-up messages to leave before iOS suspends the app.
        let app = UIApplication.shared
        var id = UIBackgroundTaskIdentifier.invalid
        let end = {
            guard id != .invalid else { return }
            app.endBackgroundTask(id)
            id = .invalid
        }
        id = app.beginBackgroundTask(expirationHandler: end)
        model.link.stop()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: end)
    }
}
