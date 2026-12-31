import ZeroKit
import SwiftUI

struct SetupView: View {
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
                    Text(AppInfo.name).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                    VStack(alignment: .leading, spacing: 12) {
                        Label("setup.install", systemImage: "1.circle")
                        Label("setup.network", systemImage: "2.circle")
                        Label("setup.enter", systemImage: "3.circle")
                        Label("setup.confirm", systemImage: "4.circle")
                    }
                    .foregroundStyle(.secondary)
                    AddressEntry()
                    NavigationLink { AboutView() } label: { Label("about.title", systemImage: "info.circle") }
                }
                .frame(maxWidth: Theme.setupWidth, alignment: .leading)
                .padding(Theme.sectionSpacing)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.background)
        }
    }
}

/// The same validation and guest check apply to initial setup, resume and device changes.
struct AddressEntry: View {
    @Environment(ConnectionModel.self) private var connection
    @Environment(\.scenePhase) private var scene
    @FocusState private var focused: Bool
    @State private var text = ""
    @State private var problem: String?
    @State private var job: Task<Void, Never>?
    @State private var initialized = false
    var current: ZeroAddress?

    private var candidate: ZeroAddress? { ZeroAddress(text) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("setup.address", text: $text)
                .keyboardType(.numbersAndPunctuation)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .submitLabel(.go)
                .onSubmit(connect)
                .disabled(job != nil)
                .onChange(of: text) { problem = nil }
            if !text.isEmpty && candidate == nil {
                Text("setup.invalid").font(.callout).foregroundStyle(Theme.destructive)
            } else if let problem {
                Text(problem).font(.callout).foregroundStyle(Theme.destructive)
            } else {
                Text("setup.hint").font(.footnote).foregroundStyle(.secondary)
            }
            if job != nil {
                HStack {
                    ProgressView("setup.checking")
                    Spacer()
                    Button("common.cancel", role: .cancel, action: cancel).buttonStyle(.borderless)
                }
            } else if current == nil || candidate != current {
                Button(action: connect) {
                    Text(problem == nil ? String(localized: "setup.connect") : String(localized: "common.retry"))
                        .font(.headline).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .foregroundStyle(Theme.onAccent)
                .disabled(candidate == nil)
            }
        }
        .onAppear {
            guard !initialized else { return }
            initialized = true
            text = (current ?? connection.rememberedAddress)?.text ?? ""
            if current == nil, !text.isEmpty { connect() }
        }
        .onDisappear(perform: cancel)
        .onChange(of: scene) { _, phase in if phase == .background { cancel() } }
    }

    private func cancel() {
        job?.cancel()
        job = nil
    }

    private func connect() {
        guard let candidate, current != candidate, job == nil, scene != .background else { return }
        focused = false
        problem = nil
        job = Task {
            defer { if !Task.isCancelled { job = nil } }
            do {
                try await connection.connect(to: candidate)
            } catch {
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                problem = (error as? KeychainError)?.localizedDescription ?? ZeroError(error).text
            }
        }
    }
}
