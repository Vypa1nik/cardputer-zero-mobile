import ZeroKit
import SwiftUI

struct StoreView: View {
    private enum Filter: Hashable { case all, installed, updates, category(String) }

    @Environment(AppModel.self) private var model
    @State private var search = ""
    @State private var filter = Filter.all

    private var store: StoreModel { model.store }
    private var categories: [String] { Set((store.apps ?? []).flatMap(\.categories)).sorted() }
    private var shown: [StoreApp] {
        (store.apps ?? []).filter { app in
            let fits = switch filter {
            case .all: true
            case .installed: app.installed != nil
            case .updates: app.update
            case .category(let c): app.categories.contains(c)
            }
            return fits && (search.isEmpty || app.matches(search))
        }
    }

    var body: some View {
        Group {
            if store.apps != nil {
                List(shown) { app in
                    NavigationLink(value: app) { StoreRow(app: app, client: model.client) }
                        .listRowBackground(Color.clear)
                }
                .listStyle(.plain)
                .refreshable { await store.load(model.client, refresh: true) }
                .overlay { if shown.isEmpty { empty } }
            } else if let error = store.error {
                ErrorBox(error: error, text: StoreModel.text(error)) { model.runOperation { await store.load(model.client) } }
                    .padding(Theme.sectionSpacing)
                    .frame(maxHeight: .infinity)
            } else {
                ProgressView("store.loading").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Theme.background)
        .navigationTitle("store.title")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "store.search")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker("store.filter", selection: $filter) {
                        Text("store.all").tag(Filter.all)
                        Text("store.installed").tag(Filter.installed)
                        Text("store.updates").tag(Filter.updates)
                        Divider()
                        ForEach(categories, id: \.self) { Text($0).tag(Filter.category($0)) }
                    }
                } label: {
                    Image(systemName: filter == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                }
                .accessibilityLabel("store.filter")
            }
        }
        .task { if store.apps == nil { await store.load(model.client) } }
    }

    @ViewBuilder private var empty: some View {
        if !search.isEmpty {
            ContentUnavailableView("apps.noResults", systemImage: "magnifyingglass")
        } else if filter == .updates {
            ContentUnavailableView("store.current", systemImage: "checkmark.circle")
        } else {
            ContentUnavailableView("apps.empty", systemImage: "bag")
        }
    }
}

private struct StoreRow: View {
    let app: StoreApp
    let client: ZeroClient

    var body: some View {
        HStack(spacing: 12) {
            StoreIcon(app: app, client: client, side: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.title).font(.headline).lineLimit(2)
                Text(app.summary).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                if app.update {
                    Text("store.available").font(.caption.bold()).foregroundStyle(.tint)
                } else if app.installed != nil {
                    Label("store.installed", systemImage: "checkmark").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct StoreDetail: View {
    @Environment(AppModel.self) private var model
    @State private var asking = false
    let app: StoreApp

    /// Display the refreshed catalog entry after installation.
    private var now: StoreApp { model.store.apps?.first { $0.id == app.id } ?? app }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top, spacing: 16) {
                    StoreIcon(app: app, client: model.client, side: 84)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(app.title).font(.title2.bold())
                        if !app.author.isEmpty { Text(app.author).foregroundStyle(.secondary) }
                    }
                }
                action
                if !app.screenshots.isEmpty {
                    ScrollView(.horizontal) {
                        HStack(spacing: 12) {
                            ForEach(app.screenshots, id: \.self) { path in
                                StoreImage(path: path, client: model.client, pixels: 960) { Theme.surface }
                                    .aspectRatio(Theme.screenAspect, contentMode: .fit)
                                    .frame(width: 280)
                                    .clipShape(.rect(cornerRadius: 10))
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                    .accessibilityHidden(true)
                }
                Text(app.description.isEmpty ? app.summary : app.description).textSelection(.enabled)
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    fact("about.version", app.version)
                    if let installed = now.installed { fact("store.onDevice", installed) }
                    if app.size > 0 { fact("store.size", app.size.formatted(.byteCount(style: .file))) }
                    fact("store.category", app.categories.joined(separator: ", "))
                    fact("store.permissions", app.permissions.map(StoreText.permission).joined(separator: ", "))
                    fact("store.license", app.license)
                    if let url = URL(string: app.source), url.scheme == "https" { Link("store.source", destination: url) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.inset)
        }
        .background(Theme.background)
        .navigationTitle(app.title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $asking) { InstallSheet(app: now) }
    }

    @ViewBuilder private var action: some View {
        if let job = model.store.job, job.id == app.id {
            InstallProgress(job: job)
        } else if now.isZeroDesk, now.installed == nil || now.update {
            Text("store.localOnly")
                .foregroundStyle(.secondary)
        } else if now.installed != nil, !now.update {
            Label("store.installed", systemImage: "checkmark.circle.fill").foregroundStyle(.tint)
        } else {
            Button { asking = true } label: {
                Text(now.update ? String(localized: "store.update") : String(localized: "store.install")).bold().foregroundStyle(Theme.onAccent).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(model.store.job != nil)
            if let job = model.store.job {
                Text(String.localizedStringWithFormat(String(localized: "store.wait"), job.title)).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func fact(_ name: LocalizedStringKey, _ value: String) -> some View {
        if !value.isEmpty {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top) {
                    Text(name).foregroundStyle(.secondary)
                    Spacer(minLength: 16)
                    Text(value)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).foregroundStyle(.secondary)
                    Text(value)
                }
            }
        }
    }
}

struct InstallProgress: View {
    let job: StoreModel.Job

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let fraction = job.log.fraction { ProgressView(value: fraction) } else { ProgressView().frame(maxWidth: .infinity) }
            if !job.accepted {
                Text("store.verifying")
            } else if job.log.step.isEmpty {
                Text("common.preparing")
            } else {
                Text(String.localizedStringWithFormat(String(localized: "store.step"), job.log.step))
            }
            Text("store.keepOpen")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

/// Require a fresh password for every installation.
private struct InstallSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var password = ""
    let app: StoreApp

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("common.zeroPassword", text: $password)
                        .focused($focused)
                        .submitLabel(.go)
                        .onSubmit(start)
                    Button(app.update ? String(localized: "store.update") : String(localized: "store.install"), action: start).disabled(password.isEmpty)
                } footer: {
                    Text("store.passwordHint")
                }
            }
            .navigationTitle(app.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("common.cancel") { dismiss() } } }
            .onAppear { focused = true }
            .onDisappear { password = "" }
        }
        .presentationDetents([.medium, .large])
    }

    private func start() {
        guard !password.isEmpty else { return }
        model.store.install(app, password: password, client: model.client)
        password = ""
        dismiss()
    }
}

private struct StoreIcon: View {
    let app: StoreApp
    let client: ZeroClient
    let side: CGFloat

    var body: some View {
        StoreImage(path: app.icon, client: client, pixels: 256) {
            ZStack {
                Theme.surface
                Text(app.title.prefix(1)).font(.title.bold()).foregroundStyle(.tint)
            }
        }
        .frame(width: side, height: side)
        .clipShape(.rect(cornerRadius: side * 0.22))
        .accessibilityHidden(true)
    }
}

/// Downsample artwork before caching it in long lists.
private struct StoreImage<Placeholder: View>: View {
    let path: String?
    let client: ZeroClient
    let pixels: CGFloat
    @ViewBuilder let placeholder: Placeholder
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image { Image(uiImage: image).resizable().scaledToFit() } else { placeholder }
        }
        .task(id: path) {
            guard let path else { return }
            let key = "\(client.address.text) \(Int(pixels)) \(path)" as NSString
            if let hit = StoreText.images.object(forKey: key) { image = hit; return }
            guard let data = try? await client.storeImage(path), let full = UIImage(data: data) else { return }
            let scale = min(1, pixels / max(full.size.width, full.size.height, 1))
            let size = CGSize(width: full.size.width * scale, height: full.size.height * scale)
            guard let small = await full.byPreparingThumbnail(ofSize: size) else { return }
            StoreText.images.setObject(small, forKey: key)
            image = small
        }
    }
}

enum StoreText {
    static let images = { let c = NSCache<NSString, UIImage>(); c.countLimit = 300; return c }()

    static func permission(_ name: String) -> String {
        switch name {
        case "network": String(localized: "permission.network")
        case "additional_hardware": String(localized: "permission.hardware")
        case "background_service": String(localized: "permission.background")
        case "microphone": String(localized: "permission.microphone")
        case "camera": String(localized: "permission.camera")
        case "imu": String(localized: "permission.motion")
        case "external_display": String(localized: "permission.display")
        default: name
        }
    }
}
