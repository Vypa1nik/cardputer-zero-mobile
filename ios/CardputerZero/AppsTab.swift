import ZeroKit
import SwiftUI

struct AppsTab: View {
    @Environment(AppModel.self) private var model
    @State private var apps: [ZeroApp]?
    @State private var error: ZeroError?
    @State private var search = ""
    @State private var opening: ZeroApp?
    @State private var replace: ZeroApp?
    @State private var running = ""
    @State private var message: String?

    private var shown: [ZeroApp] {
        let all = apps ?? []
        return search.isEmpty ? all : all.filter { $0.name.localizedStandardContains(search) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if !model.isPaired {
                    PairingRequired()
                } else if apps != nil {
                    if shown.isEmpty {
                        if search.isEmpty {
                            ContentUnavailableView("apps.empty", systemImage: "square.grid.2x2")
                        } else {
                            ContentUnavailableView("apps.noResults", systemImage: "magnifyingglass")
                        }
                    }
                    grid
                } else if let error {
                    ErrorBox(error: error) { model.runOperation { await load() } }.padding(Theme.sectionSpacing)
                } else {
                    ProgressView("common.loading").padding(.top, 80)
                }
            }
            .background(Theme.background)
            .navigationTitle(AppTab.apps.title)
            .searchable(text: $search, prompt: "apps.search")
            .refreshable { await load() }
        }
        .task { if model.isPaired { await load() } }
        .confirmationDialog("apps.confirmQuit", isPresented: Binding(get: { replace != nil }, set: { if !$0 { replace = nil } }),
                            titleVisibility: .visible, presenting: replace) { app in
            Button(String.localizedStringWithFormat(String(localized: "apps.quitLaunch"), app.name), role: .destructive) { model.runOperation { await open(app) } }
            Button("common.cancel", role: .cancel) {}
        } message: { _ in
            Text(String.localizedStringWithFormat(String(localized: "apps.unsaved"), running))
        }
        .alert("apps.notStarted", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } }), presenting: message) { _ in
            Button("apps.showScreen") { model.tab = .screen }
            Button("common.close", role: .cancel) {}
        } message: { Text($0) }
    }

    private var grid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 12, alignment: .top)], spacing: 20) {
            ForEach(shown) { app in
                Button { model.runOperation { await tap(app) } } label: {
                    VStack(spacing: 8) {
                        AppIcon(app: app, client: model.client)
                            .overlay { if opening == app { ProgressView().padding(10).background(Theme.dimmer.opacity(0.7), in: .circle) } }
                        Text(app.name)
                            .font(.caption)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(app.name)
            }
        }
        .padding(Theme.inset)
        .disabled(opening != nil)
    }

    private func load() async {
        guard model.isPaired, model.isCurrent else { return }
        do {
            apps = try await model.client.apps()
            error = nil
        } catch {
            if Task.isCancelled { return }
            if apps == nil { self.error = ZeroError(error) } else { message = ZeroError(error).text }
        }
    }

    private func tap(_ app: ZeroApp) async {
        guard opening == nil else { return }
        if app.terminal {
            message = String.localizedStringWithFormat(String(localized: "apps.terminal"), app.name)
            return
        }
        opening = app
        do {
            let now = try await model.client.foreground()
            opening = nil
            guard model.isCurrent else { return }
            if now.launcher { await open(app) } else {
                running = now.name ?? String(localized: "apps.other")
                replace = app
            }
        } catch {
            opening = nil
            message = ZeroError(error).text
        }
    }

    private func open(_ app: ZeroApp) async {
        guard model.isCurrent else { return }
        opening = app
        defer { opening = nil }
        do {
            try await model.client.open(app)
            guard model.isCurrent else { return }
            model.tab = .screen
        } catch {
            let e = ZeroError(error)
            if case .server(_, let text) = e, text.contains("administrator") {
                message = String.localizedStringWithFormat(String(localized: "apps.admin"), app.name)
            } else { message = e.text }
        }
    }
}

private struct AppIcon: View {
    private static let cache = NSCache<NSString, UIImage>()
    let app: ZeroApp
    let client: ZeroClient
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16).fill(Theme.surface)
            if let image {
                Image(uiImage: image).resizable().scaledToFit().padding(app.iconOpaque ? 0 : 8)
            } else if app.terminal {
                Image(systemName: "terminal").font(.title).foregroundStyle(.tint)
            } else {
                Text(app.name.prefix(1)).font(.title.bold()).foregroundStyle(.tint)
            }
        }
        .frame(width: 68, height: 68)
        .clipShape(.rect(cornerRadius: 16))
        .task(id: app.icon) {
            guard let path = app.icon else { return }
            let key = "\(client.address.text) \(path)" as NSString
            if let hit = Self.cache.object(forKey: key) { image = hit; return }
            guard let data = try? await client.image(path), let loaded = UIImage(data: data) else { return }
            Self.cache.setObject(loaded, forKey: key)
            image = loaded
        }
    }
}
