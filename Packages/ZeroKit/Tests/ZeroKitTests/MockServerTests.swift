import XCTest
@testable import ZeroKit

/// End-to-end tests against Tools/mock_zero.py, run by Tools/test.sh.
@MainActor
final class MockServerTests: XCTestCase {
    var address: ZeroAddress!
    var log = ""

    override func setUp() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let port = env["ZERO_MOCK_PORT"].flatMap(Int.init), let path = env["ZERO_MOCK_LOG"] else {
            throw XCTSkip("Run with Tools/test.sh")
        }
        address = ZeroAddress(host: "127.0.0.1", port: port)
        log = path
    }

    func events() -> [String] {
        ((try? String(contentsOfFile: log, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    func wait(_ what: String, seconds: Double = 5, until ok: @escaping @MainActor () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !ok() {
            if Date() > end { XCTFail("Timed out waiting for: \(what)"); throw CancellationError() }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    var paired: ZeroClient {
        ZeroClient(address: address, credential: ZeroCredential(name: "zd_token", value: ProcessInfo.processInfo.environment["ZERO_MOCK_KEY"]!))
    }

    func testPairingDeliversWorkingCredential() async throws {
        let guest = ZeroClient(address: address, credential: nil)
        let start = try await guest.pairStart()
        XCTAssertEqual(start.code, "0427")
        var got: ZeroCredential?
        var states: [PairState] = []
        for _ in 0..<3 {
            let (state, credential) = try await guest.pairStatus(id: start.id)
            states.append(state)
            got = credential
        }
        XCTAssertEqual(states, [.waiting, .waiting, .approved])
        let stopped = try await ZeroClient(address: address, credential: XCTUnwrap(got)).home()
        XCTAssertFalse(stopped)
        await guest.pairCancel(id: start.id)
        XCTAssertTrue(events().contains("pair-cancel id=abc"))
    }

    func testWifiIsSavedAndPasswordNeverEchoed() async throws {
        func file(_ ext: String) -> String { (try? String(contentsOfFile: log + ext, encoding: .utf8)) ?? "" }
        let password = #"h'e"s $l`o\ 1"#
        let admin = #"secrét 'horse" staple"#
        let first = try await WifiSaver.save(ssid: "Studio: \"5G\"", password: password, admin: admin, with: paired)
        XCTAssertEqual(first, .saved)
        let open = try await WifiSaver.save(ssid: "Café", password: "", admin: admin, with: paired)
        XCTAssertEqual(open, .saved)
        let known = try await WifiSaver.save(ssid: "Known café", password: password, admin: admin, with: paired)
        XCTAssertEqual(known, .known)
        let commands = file(".nmcli").split(separator: "\n").map(String.init)
        XCTAssertTrue(commands == [
            "[connection][add][type][wifi][ifname][*][con-name][Studio: \"5G\"][ssid][Studio: \"5G\"][wifi-sec.key-mgmt][wpa-psk][wifi-sec.psk][\(password)]",
            "[connection][add][type][wifi][ifname][*][con-name][Café][ssid][Café]",
        ], "Unexpected Wi-Fi configuration arguments")
        XCTAssertTrue(file(".term").contains("ZERO-SAVED"))
        XCTAssertFalse(file(".term").contains(password))
        XCTAssertFalse(file(".term").contains(Data(password.utf8).base64EncodedString()))
        let wrong = try await WifiSaver.save(ssid: "Other", password: password, admin: "wrong", with: paired)
        XCTAssertEqual(wrong, .denied)
        for secret in [password, admin] {
            for ext in [".term", ".nmcli.sudo"] {
                XCTAssertFalse(file(ext).contains(secret), ext)
                XCTAssertFalse(file(ext).contains(Data(secret.utf8).base64EncodedString()), ext)
            }
        }
        XCTAssertTrue(file(".nmcli.sudo").contains("ZERO-DATA"))
        guard case .failed(let message) = try await WifiSaver.save(ssid: "Other", password: "forbidden1", admin: admin, with: paired) else { return XCTFail() }
        XCTAssertTrue(message.contains("Insufficient privileges"))
        XCTAssertFalse(message.contains("forbidden1"))
    }

    func testFilesRoundTrip() async throws {
        let c = paired
        let home = try await c.folder("")
        XCTAssertEqual(home.path, "/home/pi")
        let dir = FileName.join(home.path, "Résumé; +&")
        try await c.makeFolder(dir)
        let local = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        var bytes = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        bytes.append(Data("\r\n--zero-\r\n".utf8))
        try bytes.write(to: local)
        let name = #"étu"de; \ 1+.bin"#
        try await c.upload(local, as: name, to: dir)
        let first = try await c.folder(dir).entries.first
        var file = try XCTUnwrap(first)
        XCTAssertEqual(file.name, name)
        let back = try await c.download(file, into: local.appendingPathExtension("d"))
        XCTAssertEqual(try Data(contentsOf: back), bytes)
        XCTAssertEqual(back.lastPathComponent, name)

        try await c.rename(file, to: "café.bin")
        do { _ = try await c.download(file, into: local.appendingPathExtension("d")); XCTFail() } catch {
            XCTAssertEqual(ZeroError(error).fileText, "This item is no longer on the Zero.")
        }
        do { try await c.makeFolder(dir); XCTFail() } catch {
            XCTAssertEqual(ZeroError(error).fileText, "An item with this name already exists.")
        }
        let second = try await c.folder(dir).entries.first
        file = try XCTUnwrap(second)
        XCTAssertEqual(file.name, "café.bin")
        try await c.trash(file)
        let left = try await c.folder(dir).entries
        XCTAssertTrue(left.isEmpty)
        XCTAssertFalse(events().contains("fs delete"))
    }

    /// A combining mark after "/" forms one character, but the path still splits there.
    func testNameCheckSeesSlashBeforeCombiningMark() {
        XCTAssertNotNil(FileName.problem("../\u{301}x"))
        XCTAssertNotNil(FileName.problem("a/\u{301}b"))
        XCTAssertNil(FileName.problem("re\u{301}sume\u{301}.txt"))
    }

    /// A hostile server controls the listed name. It must never leave the chosen folder.
    func testDownloadRejectsNamesOutsideTheFolder() async throws {
        let c = paired
        let base = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let inner = base.appending(component: "inner")
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        let victim = inner.appending(component: "victim.txt")
        let source = base.appending(component: "source.txt")
        try Data("hostile".utf8).write(to: source)
        let remote = "name-\(UUID().uuidString).txt"
        try await c.upload(source, as: remote, to: "/home/pi")
        for name in ["", ".", "..", "../victim.txt", "../../escaped.txt", "../\u{301}escaped.txt", "a/b", "a\0b"] {
            try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
            try Data("keep".utf8).write(to: victim)
            let json = try JSONSerialization.data(withJSONObject: ["name": name, "path": "/home/pi/" + remote, "dir": false, "size": 7])
            let file = try JSONDecoder().decode(ZeroFile.self, from: json)
            do {
                _ = try await c.download(file, into: inner.appending(component: "download"))
                XCTFail("Accepted \(name.debugDescription)")
            } catch { XCTAssertEqual(ZeroError(error), .badResponse, name.debugDescription) }
            XCTAssertEqual(try? Data(contentsOf: victim), Data("keep".utf8), "Damaged by \(name.debugDescription)")
        }
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: base.path)), ["inner", "source.txt"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: inner.path), ["victim.txt"])
    }

    func testWebPageInsteadOfJSON() async {
        do {
            let _: SystemInfo = try await paired.get("/api/neznama")
            XCTFail("Expected a non-JSON response error")
        } catch { XCTAssertEqual(ZeroError(error), .notJSON) }
    }

    func testUnauthorizedSocketStopsRetrying() async throws {
        let link = ScreenLink()
        link.start(ZeroClient(address: address, credential: nil))
        try await wait("access denied") { link.state == .failed(.unauthorized) }
    }

    func testUnreachableRetries() async throws {
        let link = ScreenLink()
        link.start(ZeroClient(address: ZeroAddress(host: "127.0.0.1", port: 9), credential: nil))
        try await wait("initial retry delay") { link.state == .waiting(.unreachable, seconds: 1) }
        try await wait("longer retry delay") { link.state == .waiting(.unreachable, seconds: 2) }
        link.stop()
        XCTAssertEqual(link.state, .idle)
    }

    func testKeysTypingReconnectAndClose() async throws {
        let link = ScreenLink()
        let before = events().count
        func new() -> [String] { events().dropFirst(before).filter { $0 != "pulse" && $0 != "ping" } }
        link.start(paired)
        try await wait("first frame") { link.state == .live }
        XCTAssertNotNil(link.buffer.takeImage())

        link.keyDown(ZeroKey.right)
        link.keyUp(ZeroKey.right)
        try await wait("key release") { new().contains("key 106 0") }
        link.type("aB")
        try await wait("typing") { new().contains("key 42 0") }
        XCTAssertEqual(new().filter { $0.hasPrefix("key") }, [
            "key 106 1", "key 106 0", "key 30 1", "key 30 0",
            "key 42 1", "key 48 1", "key 48 0", "key 42 0",
        ])
        try await wait("row band") { link.buffer.takeImage() != nil }

        link.keyDown(ZeroKey.down, repeats: true)
        try await wait("key repeat") { new().contains("key 108 2") }
        // The server drops the connection while the arrow key is still held.
        link.keyDown(68)
        try await wait("disconnect") { link.state == .waiting(.unreachable, seconds: 1) }
        XCTAssertFalse(new().contains("key 108 0"))
        try await wait("reconnect") { link.state == .live }
        try await wait("key release after reconnect") { new().contains("key 108 0") }

        link.keyDown(ZeroKey.left, repeats: true)
        link.stop()
        try await wait("socket close") { new().last == "close" }
        XCTAssertEqual(new().suffix(3), ["key 105 1", "key 105 0", "close"], "Release the key before closing the socket")
    }

    /// ZeroDesk restarts its frame counter when the last viewer leaves. Reopening must not freeze the display.
    func testPictureMovesAfterEveryReopen() async throws {
        let link = ScreenLink()
        for round in 1...4 {
            link.start(paired)
            try await wait("first frame \(round)") { link.state == .live }
            _ = link.buffer.takeImage()
            link.tap(ZeroKey.right)
            try await wait("screen update \(round)", seconds: 2) { link.buffer.takeImage() != nil }
            link.stop()
            try await Task.sleep(for: .milliseconds(200))
        }
    }

    func testPulsesOnlyWhileSomethingMoves() async throws {
        let link = ScreenLink()
        let before = events().count
        func pulses() -> Int { events().dropFirst(before).filter { $0 == "pulse" }.count }
        link.start(paired)
        try await wait("first frame") { link.state == .live }
        try await Task.sleep(for: .milliseconds(600))
        let quiet = pulses()
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(pulses(), quiet, "An idle display must not trigger pulses")
        link.tap(ZeroKey.right)
        // ProtocolTests checks the exact intervals. A count per second here would only measure the machine.
        try await wait("pulses after a key") { pulses() > quiet }
        try await Task.sleep(for: .milliseconds(1400))
        let after = pulses()
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(pulses(), after)
        link.stop()
    }

    func testTerminalSizeOutputAndNewShellAfterExit() async throws {
        let link = TerminalLink()
        let out = Output()
        link.resize(cols: 61, rows: 23)
        link.start(paired)
        try await wait("terminal") { link.state == .live }
        // The view attaches after the first output arrives. No bytes should be lost.
        link.onOutput = { out.data.append($0) }
        XCTAssertFalse(out.data.isEmpty)
        link.send(Data("stty size; echo ž-$((40+2))\n".utf8))
        try await wait("terminal output") { out.text.contains("23 61") && out.text.contains("ž-42") }
        link.resize(cols: 40, rows: 12)
        link.send(Data("stty size\n".utf8))
        try await wait("resize") { out.text.contains("12 40") }

        link.send(Data("exit\n".utf8))
        try await wait("shell exit") { link.state != .live }
        try await wait("new shell") { link.state == .live }
        XCTAssertTrue(out.text.contains("New shell"))
        link.send(Data("stty size; echo x-$((1+1))\n".utf8))
        try await wait("new shell response") { out.text.contains("x-2") }
        link.stop()
        XCTAssertEqual(link.state, .idle)
    }

    func testStoreCatalogSurvivesMissingFields() async throws {
        let apps = try await paired.store()
        XCTAssertEqual(apps.map(\.id), ["a1", "a2"])
        XCTAssertEqual(apps[0].permissions, ["network"])
        XCTAssertNil(apps[0].installed)
        XCTAssertTrue(apps[0].matches("wawyc"))
        XCTAssertEqual(apps[1].installed, "0.4.2")
        XCTAssertTrue(apps[1].update && apps[1].isZeroDesk)
        XCTAssertNil(apps[1].icon)
    }

    func testInstallReportsProgressAndEveryOutcome() async throws {
        let password = "secrét \"horse\\"
        var seen: [Double] = []
        try await paired.install(id: "ok", password: password) { if let f = $0.fraction { seen.append(f) } }
        XCTAssertEqual(seen, seen.sorted())
        XCTAssertEqual(seen.last, 1)
        XCTAssertTrue(seen.contains(0.2))

        func failure(_ id: String, _ password: String) async -> Error? {
            do { try await paired.install(id: id, password: password) { _ in }; return nil } catch { return error }
        }
        let bad = await failure("bad", password), cut = await failure("cut", password)
        let wrong = await failure("ok", "wrong"), busy = await failure("busy", password), missing = await failure("none", "")
        XCTAssertEqual(bad as? InstallError, .failed("E: Unable to locate package libfoo"))
        XCTAssertEqual(cut as? InstallError, .interrupted)
        XCTAssertEqual(wrong as? InstallError, .wrongPassword)
        XCTAssertEqual(busy as? InstallError, .busy)
        XCTAssertEqual(missing as? ZeroError, .server(status: 404, message: "no such app"))
    }

    /// The server knows the password it was sent, so its error text can contain it.
    func testInstallErrorsNeverShowThePassword() async {
        let password = "secrét \"horse\\"
        for id in ["echo", "echo500"] {
            do {
                try await paired.install(id: id, password: password) { _ in }
                XCTFail("\(id) must fail")
            } catch {
                let text = (error as? InstallError)?.text ?? ZeroError(error).text
                XCTAssertTrue(text.contains("sudo: •••"), "Keep the rest of the error for \(id)")
                XCTAssertFalse(text.contains("horse"), "Password shown for \(id)")
            }
        }
    }

    func testOversizedReplyIsRejected() async {
        struct Empty: Decodable {}
        do {
            _ = try await paired.get("/fixture/huge", as: Empty.self)
            XCTFail("An oversized reply must fail")
        } catch { XCTAssertEqual(ZeroError(error), .badResponse) }
        XCTAssertFalse(events().contains("huge sent"), "Stop reading instead of buffering everything")
    }

    /// The session timeout alone only limits the silence between packets.
    func testSlowReplyHasATotalTimeLimit() async {
        struct Empty: Decodable {}
        let start = ContinuousClock.now
        do {
            _ = try await paired.get("/fixture/slow", as: Empty.self)
            XCTFail("A trickled reply must time out")
        } catch { XCTAssertEqual(ZeroError(error), .unreachable) }
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(35))
    }

    func testTerminalWithoutKeyFailsWithoutRetry() async throws {
        let link = TerminalLink()
        link.start(ZeroClient(address: address, credential: nil))
        try await wait("access denied") { link.state == .failed(.unauthorized) }
    }

    /// An idle display sends no updates. The primary connection must stay open.
    func testQuietConnectionStaysOpen() async throws {
        guard ProcessInfo.processInfo.environment["ZERO_SLOW"] != nil else { throw XCTSkip("Requires ZERO_SLOW=1") }
        let link = ScreenLink()
        let before = events().count
        link.start(paired)
        try await wait("first frame") { link.state == .live }
        let startup = events().dropFirst(before)
        XCTAssertEqual(startup.filter { $0.hasPrefix("open") }.count, 2, "Expected the wake and primary sockets")
        for _ in 0..<75 {
            try await Task.sleep(for: .seconds(1))
            XCTAssertEqual(link.state, .live)
        }
        let new = events().dropFirst(before)
        XCTAssertFalse(new.dropFirst(startup.count).contains { $0.hasPrefix("open") }, "Unexpected reconnect while idle")
        XCTAssertGreaterThanOrEqual(new.filter { $0 == "ping" }.count, 6)
        link.stop()
    }
}

private final class Output {
    var data = Data()
    var text: String { String(decoding: data, as: UTF8.self) }
}
