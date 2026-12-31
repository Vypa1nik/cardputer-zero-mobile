import Foundation

public enum WifiResult: Equatable, Sendable {
    case saved
    /// The Zero already knows this network. Leave its settings unchanged.
    case known
    /// The password was rejected or the account lacks administrator privileges.
    case denied
    case failed(String)
}

/// Save a network without switching to it, even when it is out of range.
/// ZeroDesk can only connect immediately, which would drop the current network.
/// Use nmcli in the Zero terminal instead. This requires administrator privileges.
public enum WifiSaver {
    /// Read the network name and password from stdin because sudo logs command arguments.
    private static let root = #"""
    IFS= read -r m
    [ "$m" = ZERO-DATA ] || { IFS= read -r m; }
    IFS= read -r s; IFS= read -r p
    s=$(printf %s "$s" | base64 -d); p=$(printf %s "$p" | base64 -d)
    if nmcli connection show id "$s" >/dev/null 2>&1; then printf "ZERO-%s\n" KNOWN; exit; fi
    if [ -n "$p" ]; then set -- wifi-sec.key-mgmt wpa-psk wifi-sec.psk "$p"; else set --; fi
    if e=$(nmcli connection add type wifi ifname "*" con-name "$s" ssid "$s" "$@" 2>&1); then printf "ZERO-%s\n" SAVED
    else printf "ZERO-%s %s\n" FAILED "$(printf %s "$e" | tr "\n" " ")"; fi
    """#

    /// Verify the password once. `-k` prevents sudo from caching the authorization.
    private static let outer = """
    stty -echo
    printf "ZERO-%s\\n" READY
    IFS= read -r w; IFS= read -r s; IFS= read -r p
    w=$(printf %s "$w" | base64 -d)
    if printf "%s\\n" "$w" | sudo -S -k -p "" true >/dev/null 2>&1; then
    printf "%s\\nZERO-DATA\\n%s\\n%s\\n" "$w" "$s" "$p" | sudo -S -k -p "" sh -c '\(root)' 2>/dev/null || printf "ZERO-%s\\n" FAILED
    else printf "ZERO-%s\\n" DENIED; fi
    stty echo
    """

    /// The leading space suppresses shell history. Send chunks to avoid terminal input truncation.
    static let loader = #" sh -c 'stty -echo; printf "ZERO-%s\n" GO; a=; while IFS= read -r l && [ "$l" != . ]; do a=$a$l; printf "ZERO-%s\n" MORE; done; eval "$(printf %s "$a" | base64 -d)"'; exit"# + "\n"

    static var parts: [String] {
        let all = Array(Data(outer.utf8).base64EncodedString())
        return stride(from: 0, to: all.count, by: 400).map { String(all[$0..<min($0 + 400, all.count)]) }
    }

    /// Why the network name or password is invalid, or nil if both are valid.
    public static func problem(ssid: String, password: String) -> String? {
        if ssid.isEmpty { return ZeroKitStrings.text("wifi.missingName") }
        if ssid.utf8.count > 32 { return ZeroKitStrings.text("wifi.longName") }
        if password.isEmpty { return nil }
        let hex = password.utf8.count == 64 && password.allSatisfy(\.isHexDigit)
        if !hex, !(8...63).contains(password.utf8.count) { return ZeroKitStrings.text("wifi.passwordLength") }
        return nil
    }

    public static func save(ssid: String, password: String, admin: String, with client: ZeroClient) async throws -> WifiResult {
        if let problem = problem(ssid: ssid, password: password) { return .failed(problem) }
        let ws = client.webSocket("/ws/term")
        ws.resume()
        let limit = Task {
            try await Task.sleep(for: .seconds(30))
            ws.cancel()
        }
        defer {
            limit.cancel()
            ws.cancel(with: .normalClosure, reason: nil)
        }
        do {
            var output = Data()
            try await read(ws, &output) { !$0.isEmpty }
            try await ws.send(.data(Data(loader.utf8)))
            try await read(ws, &output) { $0.contains("ZERO-GO") }
            for part in parts {
                output = Data()
                try await ws.send(.data(Data((part + "\n").utf8)))
                try await read(ws, &output) { $0.contains("ZERO-MORE") }
            }
            try await ws.send(.data(Data(".\n".utf8)))
            try await read(ws, &output) { $0.contains("ZERO-READY") }
            output = Data()
            let secret = [admin, ssid, password].map { Data($0.utf8).base64EncodedString() + "\n" }.joined()
            try await ws.send(.data(Data(secret.utf8)))
            try await read(ws, &output) { result($0, hiding: password) != nil }
            return result(String(decoding: output, as: UTF8.self), hiding: password) ?? .failed(ZeroKitStrings.text("wifi.noDetails"))
        } catch { throw ZeroClient.socketError(error, ws) }
    }

    private static func read(_ ws: URLSessionWebSocketTask, _ output: inout Data, until done: (String) -> Bool) async throws {
        while !done(String(decoding: output, as: UTF8.self)) {
            switch try await ws.receive() {
            case .data(let d): output.append(d)
            case .string(let s): output.append(Data(s.utf8))
            @unknown default: break
            }
        }
    }

    /// Wait for a complete line and redact the password from any error message.
    static func result(_ output: String, hiding password: String) -> WifiResult? {
        let text = output.replacingOccurrences(of: "\r\n", with: "\n")
        guard let start = text.range(of: "ZERO-"), let end = text[start.upperBound...].firstIndex(of: "\n") else { return nil }
        let line = text[start.upperBound..<end]
        if line == "SAVED" { return .saved }
        if line == "KNOWN" { return .known }
        if line == "DENIED" { return .denied }
        guard line.hasPrefix("FAILED") else { return nil }
        var message = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
        if !password.isEmpty { message = message.replacingOccurrences(of: password, with: "•••") }
        return .failed(message)
    }
}
