import Foundation

public struct ZeroFile: Decodable, Identifiable, Hashable, Sendable {
    public let name: String
    public let path: String
    public let dir: Bool
    public let size: Int64
    public let modified: Date?
    public let hidden: Bool
    public var id: String { path }

    enum CodingKeys: String, CodingKey { case name, path, dir, size, modified, hidden }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        path = try c.decode(String.self, forKey: .path)
        dir = try c.decode(Bool.self, forKey: .dir)
        size = try c.decode(Int64.self, forKey: .size)
        hidden = try c.decodeIfPresent(Bool.self, forKey: .hidden) ?? false
        // Go may send up to nine fractional digits, which the formatter cannot parse.
        let text = try c.decodeIfPresent(String.self, forKey: .modified) ?? ""
        modified = ISO8601DateFormatter().date(from: text.replacing(#/\.\d+/#, with: ""))
    }
}

public struct ZeroFolder: Decodable, Sendable {
    public let path: String
    public let entries: [ZeroFile]
}

public enum FileName {
    /// Whether the name stays a single path component. Compare scalars because a
    /// combining mark after "/" hides it from a character search.
    static func isComponent(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.unicodeScalars.contains { $0 == "/" || $0.value == 0 }
    }

    /// Why the name is invalid, or nil if it can be used.
    public static func problem(_ name: String) -> String? {
        if name.isEmpty { return ZeroKitStrings.text("file.missingName") }
        if !isComponent(name) || name.unicodeScalars.contains(where: { $0.value < 32 }) {
            return ZeroKitStrings.text("file.invalidName")
        }
        return name.utf8.count > 240 ? ZeroKitStrings.text("file.longName") : nil
    }

    /// Uploads silently overwrite existing files. Pick an unused name: photo.jpg, photo 2.jpg.
    public static func free(_ name: String, taken: Set<String>) -> String {
        let clean = String(name.precomposedStringWithCanonicalMapping.unicodeScalars.map { $0 == "/" || $0.value < 32 ? "_" : Character($0) })
        guard taken.contains(clean) else { return clean }
        let dot = clean.lastIndex(of: ".").flatMap { $0 > clean.startIndex ? $0 : nil } ?? clean.endIndex
        var n = 2
        while taken.contains("\(clean[..<dot]) \(n)\(clean[dot...])") { n += 1 }
        return "\(clean[..<dot]) \(n)\(clean[dot...])"
    }

    public static func join(_ folder: String, _ name: String) -> String {
        folder == "/" ? "/" + name : folder + "/" + name
    }
}

public extension ZeroError {
    /// User-facing errors for file operations.
    var fileText: String {
        guard case .server(let status, let message) = self else { return text }
        switch status {
        case 403: return ZeroKitStrings.text("file.denied")
        case 404: return ZeroKitStrings.text("file.missing")
        case 409 where message.contains("trash"): return ZeroKitStrings.text("file.noTrash")
        case 409: return ZeroKitStrings.text("file.exists")
        default: return text
        }
    }
}

private final class UploadProgress: NSObject, URLSessionTaskDelegate, Sendable {
    let report: @Sendable (Double) -> Void
    init(_ report: @escaping @Sendable (Double) -> Void) { self.report = report }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        if totalBytesExpectedToSend > 0 { report(Double(totalBytesSent) / Double(totalBytesExpectedToSend)) }
    }
}

public extension ZeroClient {
    /// An empty path selects the home folder.
    func folder(_ path: String) async throws -> ZeroFolder { try await get("/api/fs/list", query: ["path": path]) }

    /// Download a file into the specified folder on the phone.
    func download(_ file: ZeroFile, into folder: URL) async throws -> URL {
        // The server chooses this name. Never let it point outside the folder.
        guard FileName.isComponent(file.name) else { throw ZeroError.badResponse }
        let url = address.url("http", "/api/fs/get", query: ["path": file.path, "download": "1"])
        let (tmp, response) = try await Self.transfers.download(for: request(url))
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard let http = response as? HTTPURLResponse else { throw ZeroError.badResponse }
        guard http.statusCode == 200 else {
            _ = try Self.check((try? Data(contentsOf: tmp)) ?? Data(), response)
            throw ZeroError.badResponse
        }
        // Without this header the response is a ZeroDesk web page, not a file.
        guard http.value(forHTTPHeaderField: "Content-Disposition") != nil else { throw ZeroError.notJSON }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appending(component: file.name)
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: tmp, to: target)
        return target
    }

    /// Use `FileName.free` for `name` because the server overwrites existing files.
    func upload(_ file: URL, as name: String, to folder: String, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        struct R: Decodable { let saved: [String]? }
        let boundary = "zero-" + UUID().uuidString
        let body = try Self.multipart(file, name: name, boundary: boundary)
        defer { try? FileManager.default.removeItem(at: body) }
        var r = request(address.url("http", "/api/fs/upload", query: ["dir": folder]))
        r.httpMethod = "POST"
        r.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await Self.transfers.upload(for: r, fromFile: body, delegate: UploadProgress(progress))
        _ = try Self.check(data, response)
        guard try JSONDecoder().decode(R.self, from: data).saved?.count == 1 else { throw ZeroError.badResponse }
    }

    func makeFolder(_ path: String) async throws { try await fileOp(["op": "mkdir", "path": path]) }

    func rename(_ file: ZeroFile, to name: String) async throws {
        let folder = (file.path as NSString).deletingLastPathComponent
        try await fileOp(["op": "rename", "path": file.path, "to": FileName.join(folder, name)])
    }

    /// Move to the trash. The app deliberately does not support permanent deletion.
    func trash(_ file: ZeroFile) async throws { try await fileOp(["op": "trash", "path": file.path]) }

    private func fileOp(_ body: [String: String]) async throws {
        struct R: Decodable {}
        _ = try await post("/api/fs/op", body: body, timeout: 30, as: R.self)
    }

    /// Assemble the request body on disk to avoid loading large files into memory.
    private static func multipart(_ file: URL, name: String, boundary: String) throws -> URL {
        let target = FileManager.default.temporaryDirectory.appending(component: boundary)
        FileManager.default.createFile(atPath: target.path, contents: nil)
        do {
            let input = try FileHandle(forReadingFrom: file), output = try FileHandle(forWritingTo: target)
            defer { try? input.close(); try? output.close() }
            let quoted = name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            try output.write(contentsOf: Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(quoted)\"\r\nContent-Type: application/octet-stream\r\n\r\n".utf8))
            while try autoreleasepool(invoking: {
                guard let part = try input.read(upToCount: 1 << 20), !part.isEmpty else { return false }
                try output.write(contentsOf: part)
                return true
            }) {}
            try output.write(contentsOf: Data("\r\n--\(boundary)--\r\n".utf8))
            return target
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw error
        }
    }
}
