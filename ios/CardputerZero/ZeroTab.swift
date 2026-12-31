import SwiftUI
import ZeroKit

struct ZeroTab: View {
    @Environment(AppModel.self) private var model
    @Environment(ConnectionModel.self) private var connection
    @State private var askForget = false

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.zeroPath) {
            Form {
                if model.isPaired {
                    StatusSection()
                    Section {
                        NavigationLink(value: ZeroPage.store) { Label("store.title", systemImage: "bag") }
                        if let job = model.store.job { InstallProgress(job: job) }
                        NavigationLink(value: ZeroPage.wifi) { Label("wifi.title", systemImage: "wifi") }
                    }
                }
                Section("zero.pairing") {
                    if model.isPaired {
                        Label("zero.paired", systemImage: "checkmark.circle.fill").foregroundStyle(.tint)
                        Button("zero.forgetPairing", role: .destructive) { askForget = true }
                            .disabled(model.store.job != nil)
                    } else {
                        Button("zero.goPair") { model.tab = .screen }
                    }
                }
                Section("zero.address") {
                    AddressEntry(current: model.address)
                        .disabled(model.store.job != nil)
                }
                Section {
                    NavigationLink(value: ZeroPage.about) { Label("about.title", systemImage: "info.circle") }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle(AppTab.zero.title)
            .navigationDestination(for: ZeroPage.self) { page in
                switch page {
                case .wifi: WifiView()
                case .store: StoreView()
                case .about: AboutView()
                }
            }
            .navigationDestination(for: StoreApp.self) { StoreDetail(app: $0) }
            .confirmationDialog("zero.confirmForget", isPresented: $askForget, titleVisibility: .visible) {
                Button("zero.forget", role: .destructive) { connection.forgetPairing(from: model) }
                Button("common.cancel", role: .cancel) {}
            } message: {
                Text("zero.forgetHint")
            }
        }
    }
}
