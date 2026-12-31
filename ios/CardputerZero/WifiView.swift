import ZeroKit
import SwiftUI

/// Save Wi-Fi settings on Zero without persisting passwords on the phone.
struct WifiView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scene
    @State private var networks: [WifiNetwork]?
    @State private var error: ZeroError?
    @State private var ssid = ""
    @State private var password = ""
    /// Keep the admin password only while this view is open.
    @State private var admin = ""
    @State private var visible = false
    @State private var saving = false
    @State private var result: String?

    private var problem: String? { WifiSaver.problem(ssid: ssid, password: password) }

    var body: some View {
        Form {
            Section {
                TextField("wifi.name", text: $ssid)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                HStack {
                    Group {
                        if visible { TextField("wifi.password", text: $password) } else { SecureField("wifi.password", text: $password) }
                    }
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .privacySensitive()
                    Button { visible.toggle() } label: { Image(systemName: visible ? "eye.slash" : "eye") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(visible ? String(localized: "wifi.hide") : String(localized: "wifi.show"))
                }
                PasteButton(payloadType: String.self) { items in
                    let text = items.first?.trimmingCharacters(in: .newlines) ?? ""
                    Task { @MainActor in password = text }
                }
            } header: {
                Text("wifi.network")
            } footer: {
                if !ssid.isEmpty, let problem {
                    Text(problem).foregroundStyle(Theme.destructive)
                } else {
                    Text("wifi.pasteHint")
                }
            }
            Section {
                SecureField("common.zeroPassword", text: $admin).privacySensitive()
                Button { model.runOperation { await save() } } label: {
                    HStack {
                        Text("wifi.save")
                        if saving { Spacer(); ProgressView() }
                    }
                }
                .disabled(problem != nil || admin.isEmpty || saving)
            } header: {
                Text("wifi.confirm")
            } footer: {
                Text("wifi.adminHint")
            }
            Section("wifi.nearby") {
                if let networks {
                    if networks.isEmpty { Text("wifi.empty").foregroundStyle(.secondary) }
                    ForEach(networks) { row($0) }
                } else if let error {
                    ErrorBox(error: error) { model.runOperation { await load() } }
                } else {
                    ProgressView("wifi.scanning").frame(maxWidth: .infinity)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("wifi.title")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        // Keep a revealed password out of the app switcher snapshot.
        .onChange(of: scene) { _, phase in if phase != .active { visible = false } }
        .onDisappear {
            admin = ""
            password = ""
            visible = false
        }
        .alert("wifi.alert", isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil } }), presenting: result) { _ in
            Button("common.ok") {}
        } message: { Text($0) }
    }

    private func row(_ n: WifiNetwork) -> some View {
        Button { ssid = n.ssid } label: {
            HStack {
                Image(systemName: "wifi", variableValue: Double(n.signal) / 100)
                Text(n.ssid).foregroundStyle(Theme.text)
                Spacer()
                if n.inUse { Text("wifi.connected").foregroundStyle(.tint) } else if n.known { Text("wifi.known").foregroundStyle(.secondary) }
            }
        }
        .disabled(n.known || n.inUse)
    }

    private func load() async {
        guard model.isCurrent, !Task.isCancelled else { return }
        do {
            networks = try await model.client.wifiNetworks()
            error = nil
        } catch {
            if !Task.isCancelled, networks == nil { self.error = ZeroError(error) }
        }
    }

    private func save() async {
        guard problem == nil, !admin.isEmpty, !saving else { return }
        saving = true
        defer { saving = false }
        let name = ssid
        do {
            switch try await WifiSaver.save(ssid: name, password: password, admin: admin, with: model.client) {
            case .saved:
                result = String.localizedStringWithFormat(String(localized: "wifi.saved"), name)
                ssid = ""
                password = ""
                visible = false
                await load()
            case .known: result = String.localizedStringWithFormat(String(localized: "wifi.noChange"), name)
            case .denied:
                admin = ""
                result = String(localized: "wifi.denied")
            case .failed(let text): result = String.localizedStringWithFormat(String(localized: "wifi.failed"), text)
            }
        } catch { result = ZeroError(error).text }
    }
}
