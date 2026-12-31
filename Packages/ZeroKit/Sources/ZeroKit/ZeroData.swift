import Foundation

/// Package messages use a separate table from the host app and network errors.
enum ZeroKitStrings {
    static func text(_ key: String, _ argument: String? = nil) -> String {
        let format = Bundle.module.localizedString(forKey: key, value: nil, table: "ZeroKit")
        guard let argument else { return format }
        return String.localizedStringWithFormat(format, argument)
    }
}

/// An app in the Zero launcher.
public struct ZeroApp: Decodable, Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let terminal: Bool
    public let hasIcon: Bool
    public let icon: String?
    public let iconOpaque: Bool
}

public struct WifiNetwork: Decodable, Identifiable, Hashable, Sendable {
    public let ssid: String
    public let signal: Int
    public let security: String
    public let inUse: Bool
    public let known: Bool
    public var id: String { ssid }

    enum CodingKeys: String, CodingKey { case ssid, signal, security, known, inUse = "in_use" }
}

public extension SystemInfo {
    var batteryPercent: Int? { battery?["capacity"].flatMap { Int($0) } }
    var charging: Bool { ["Charging", "Full"].contains(battery?["status"] ?? "") }
    /// Estimated battery life in seconds, available only while discharging.
    var batterySeconds: Int? {
        guard battery?["status"] == "Discharging", let s = battery?["time_to_empty_now"].flatMap({ Int($0) }), s > 0 else { return nil }
        return s
    }
}

public extension ZeroClient {
    func apps() async throws -> [ZeroApp] { try await get("/api/apps") }

    /// The server stops the current app first. This can take up to ten seconds.
    func open(_ app: ZeroApp) async throws {
        struct R: Decodable {}
        _ = try await post("/api/apps/open", body: ["id": app.id], timeout: 25, as: R.self)
    }

    /// Networks within range of the Zero.
    func wifiNetworks() async throws -> [WifiNetwork] { try await get("/api/wifi/networks") }
}
