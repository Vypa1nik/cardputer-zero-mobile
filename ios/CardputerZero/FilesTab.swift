import ZeroKit
import PhotosUI
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

struct FilesTab: View {
    @Environment(AppModel.self) private var model
    @State private var path: [String] = []

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if model.isPaired { FolderView(path: "") } else {
                    PairingRequired()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Theme.background)
                        .navigationTitle(AppTab.files.title)
                }
            }
            .navigationDestination(for: String.self) { FolderView(path: $0) }
        }
    }
}

/// Remove temporary preview and upload copies on launch.
enum LocalCopies {
    static let root = FileManager.default.temporaryDirectory.appending(component: "ZeroFiles")
    static func fresh() -> URL { root.appending(component: UUID().uuidString) }
    static func clean() { try? FileManager.default.removeItem(at: root) }
}

private struct PickedMedia: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { try copy($0) }
        FileRepresentation(importedContentType: .image) { try copy($0) }
    }

    private static func copy(_ received: ReceivedTransferredFile) throws -> PickedMedia {
        let folder = LocalCopies.fresh()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appending(component: received.file.lastPathComponent)
        try FileManager.default.copyItem(at: received.file, to: target)
        return PickedMedia(url: target)
    }
}

private struct ShareItem: Identifiable {
    let url: URL
    var id: URL { url }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct FolderView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("hiddenFiles") private var showHidden = false
    let path: String

    @State private var folder: ZeroFolder?
    @State private var error: ZeroError?
    @State private var message: String?

    @State private var job: Task<Void, Never>?
    @State private var busy = ""
    @State private var progress: Double?

    @State private var preview: URL?
    @State private var share: ShareItem?
    @State private var importing = false
    @State private var pickingPhotos = false
    @State private var photos: [PhotosPickerItem] = []

    @State private var name = ""
    @State private var naming = false
    @State private var renaming: ZeroFile?
    @State private var trashing: ZeroFile?

    private var shown: [ZeroFile] {
        (folder?.entries ?? []).filter { showHidden || !$0.hidden }.sorted {
            $0.dir != $1.dir ? $0.dir : $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    private var title: String {
        path.isEmpty ? AppTab.files.title : path == "/" ? String(localized: "files.disk") : (path as NSString).lastPathComponent
    }

    var body: some View {
        List {
            if folder != nil {
                ForEach(shown) { row($0).listRowBackground(Theme.surface) }
            } else if let error {
                ErrorBox(error: error, text: error.fileText) { model.runOperation { await load() } }.listRowBackground(Color.clear)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .overlay {
            if folder == nil, error == nil { ProgressView("common.loading") }
            if folder != nil, shown.isEmpty { ContentUnavailableView("files.empty", systemImage: "folder") }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(path.isEmpty ? .large : .inline)
        .toolbar { menu }
        .safeAreaInset(edge: .bottom) { if job != nil { jobBar } }
        .task { await load() }
        .refreshable { await load() }
        .quickLookPreview($preview)
        .sheet(item: $share) { ShareSheet(url: $0.url).presentationDetents([.medium, .large]) }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): start(String(localized: "files.uploading")) { try await upload(urls) }
            case .failure(let e): message = e.localizedDescription
            }
        }
        .photosPicker(isPresented: $pickingPhotos, selection: $photos, maxSelectionCount: 20, matching: nil, preferredItemEncoding: .current)
        .onChange(of: photos) { _, items in
            guard !items.isEmpty else { return }
            photos = []
            start(String(localized: "common.preparing")) { try await upload(items) }
        }
        .alert(renaming == nil ? String(localized: "files.new") : String(localized: "files.rename"), isPresented: $naming) {
            TextField("files.name", text: $name).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("common.cancel", role: .cancel) {}
            Button(renaming == nil ? String(localized: "files.create") : String(localized: "files.rename")) { applyName() }
        }
        .confirmationDialog("files.confirmTrash", isPresented: Binding(get: { trashing != nil }, set: { if !$0 { trashing = nil } }),
                            titleVisibility: .visible, presenting: trashing) { file in
            Button("files.moveToTrash", role: .destructive) {
                start(String(localized: "files.trashing")) { try await model.client.trash(file) }
            }
            Button("common.cancel", role: .cancel) {}
        } message: { Text(String.localizedStringWithFormat(String(localized: "files.trashHint"), $0.name)) }
        .alert("tab.files", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } }), presenting: message) { _ in
            Button("common.ok") {}
        } message: { Text($0) }
    }

    private var menu: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Button("files.fromFiles", systemImage: "doc.badge.plus") { importing = true }
                Button("files.fromPhotos", systemImage: "photo.badge.plus") { pickingPhotos = true }
                Button("files.new", systemImage: "folder.badge.plus") {
                    renaming = nil
                    name = ""
                    naming = true
                }
                Divider()
                Toggle("files.hidden", systemImage: "eye", isOn: $showHidden)
                if path.isEmpty { NavigationLink(value: "/") { Label("files.disk", systemImage: "internaldrive") } }
            } label: { Image(systemName: "plus.circle") }
            .accessibilityLabel("files.menu")
            .disabled(folder == nil || job != nil)
        }
    }

    private var jobBar: some View {
        HStack(spacing: 12) {
            if let progress {
                ProgressView(value: progress) { Text(busy).font(.callout).lineLimit(1) }
            } else {
                ProgressView()
                Text(busy).font(.callout).lineLimit(1)
                Spacer()
            }
            Button("common.cancel") { job?.cancel() }.buttonStyle(.bordered)
        }
        .padding(14)
        .background(.thinMaterial)
    }

    @ViewBuilder private func row(_ file: ZeroFile) -> some View {
        Group {
            if file.dir {
                NavigationLink(value: file.path) { label(file) }
            } else {
                Button { open(file) } label: { label(file) }.disabled(job != nil)
            }
        }
        .contextMenu {
            if !file.dir {
                Button("files.open", systemImage: "eye") { open(file) }
                Button("files.share", systemImage: "square.and.arrow.up") {
                    start(String.localizedStringWithFormat(String(localized: "files.download"), file.name), reload: false) { share = ShareItem(url: try await model.client.download(file, into: LocalCopies.fresh())) }
                }
            }
            Button("files.rename", systemImage: "pencil") { rename(file) }
            Button("files.moveToTrash", systemImage: "trash", role: .destructive) { trashing = file }
        }
        .swipeActions {
            Button("files.trash", systemImage: "trash") { trashing = file }.tint(Theme.destructive)
            Button("files.rename", systemImage: "pencil") { rename(file) }.tint(Theme.secondaryAction)
        }
    }

    private func label(_ file: ZeroFile) -> some View {
        HStack(spacing: 12) {
            Image(systemName: file.dir ? "folder.fill" : icon(file.name))
                .foregroundStyle(file.dir ? Theme.accent : .secondary)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name).foregroundStyle(Theme.text).lineLimit(2)
                HStack(spacing: 6) {
                    if !file.dir { Text(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file)) }
                    if let date = file.modified { Text(date.formatted(date: .numeric, time: .shortened)) }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .opacity(file.hidden ? 0.6 : 1)
    }

    private func icon(_ name: String) -> String {
        guard let type = UTType(filenameExtension: (name as NSString).pathExtension) else { return "doc" }
        if type.conforms(to: .image) { return "photo" }
        if type.conforms(to: .audio) { return "music.note" }
        if type.conforms(to: .movie) { return "film" }
        if type.conforms(to: .archive) { return "archivebox" }
        return type.conforms(to: .text) ? "doc.text" : "doc"
    }

    // MARK: File operations

    private func load() async {
        guard model.isPaired, model.isCurrent else { return }
        do {
            folder = try await model.client.folder(path)
            error = nil
        } catch {
            if Task.isCancelled { return }
            if folder == nil { self.error = ZeroError(error) } else { message = ZeroError(error).fileText }
        }
    }

    /// One operation per folder at a time. Cancellation is not an error.
    private func start(_ text: String, reload: Bool = true, _ work: @escaping @MainActor () async throws -> Void) {
        guard model.isCurrent, job == nil else { return }
        busy = text
        progress = nil
        job = model.runOperation {
            do { try await work() } catch {
                if !Task.isCancelled { message = error is CocoaError ? error.localizedDescription : ZeroError(error).fileText }
            }
            job = nil
            if reload, model.isCurrent { await load() }
        }
    }

    private func open(_ file: ZeroFile) {
        start(String.localizedStringWithFormat(String(localized: "files.download"), file.name), reload: false) {
            let url = try await model.client.download(file, into: LocalCopies.fresh())
            guard !Task.isCancelled else { return }
            preview = Self.readable(url, size: file.size)
        }
    }

    /// Preview small UTF-8 files with unknown extensions as text.
    private static func readable(_ url: URL, size: Int64) -> URL {
        let type = UTType(filenameExtension: url.pathExtension)
        guard url.pathExtension.isEmpty || type == nil || type?.isDynamic == true, size < 1 << 20,
              let data = try? Data(contentsOf: url), !data.contains(0), String(data: data, encoding: .utf8) != nil else { return url }
        let copy = url.appendingPathExtension("txt")
        do { try data.write(to: copy); return copy } catch { return url }
    }

    private func rename(_ file: ZeroFile) {
        renaming = file
        name = file.name
        naming = true
    }

    private func applyName() {
        let new = name.trimmingCharacters(in: .whitespaces)
        if let problem = FileName.problem(new) { message = problem; return }
        if let file = renaming {
            if new != file.name { start(String(localized: "files.renaming")) { try await model.client.rename(file, to: new) } }
        } else if let here = folder?.path {
            start(String(localized: "files.creating")) { try await model.client.makeFolder(FileName.join(here, new)) }
        }
    }

    private func upload(_ urls: [URL]) async throws {
        // Refresh first to avoid overwriting a file added since the last listing.
        let here = try await model.client.folder(path)
        var taken = Set(here.entries.map(\.name))
        for url in urls {
            try Task.checkCancellation()
            let name = FileName.free(url.lastPathComponent, taken: taken)
            busy = String.localizedStringWithFormat(String(localized: "files.upload"), name)
            progress = 0
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            try await model.client.upload(url, as: name, to: here.path) { value in
                Task { @MainActor in if job != nil, model.isCurrent { progress = value } }
            }
            taken.insert(name)
        }
    }

    private func upload(_ items: [PhotosPickerItem]) async throws {
        for item in items {
            try Task.checkCancellation()
            guard let media = try await item.loadTransferable(type: PickedMedia.self) else {
                message = String(localized: "files.photoFailed")
                continue
            }
            defer { try? FileManager.default.removeItem(at: media.url.deletingLastPathComponent()) }
            try Task.checkCancellation()
            try await upload([media.url])
        }
    }
}
