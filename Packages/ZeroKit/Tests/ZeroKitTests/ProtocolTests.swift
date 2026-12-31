import XCTest
@testable import ZeroKit

final class ProtocolTests: XCTestCase {
    let url = URL(string: "http://100.64.0.1:8686/api/sys")!

    func response(_ status: Int, _ type: String, _ extra: [String: String] = [:]) -> HTTPURLResponse {
        HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                        headerFields: extra.merging(["Content-Type": type]) { a, _ in a })!
    }

    func testWebPageWithStatus200IsRejected() {
        XCTAssertThrowsError(try ZeroClient.check(Data("<html>".utf8), response(200, "text/html; charset=utf-8"))) {
            XCTAssertEqual($0 as? ZeroError, .notJSON)
        }
    }

    func testUnauthorizedAndServerErrors() {
        XCTAssertThrowsError(try ZeroClient.check(Data(#"{"error":"unauthorized"}"#.utf8), response(401, "application/json"))) {
            XCTAssertEqual($0 as? ZeroError, .unauthorized)
        }
        XCTAssertThrowsError(try ZeroClient.check(Data(#"{"error":"no such app"}"#.utf8), response(404, "application/json"))) {
            XCTAssertEqual($0 as? ZeroError, .server(status: 404, message: "no such app"))
        }
        XCTAssertNoThrow(try ZeroClient.check(Data("{}".utf8), response(200, "application/json; charset=utf-8")))
    }

    func testCredentialKeepsWhateverNameServerUsed() {
        let value = UUID().uuidString
        for name in ["zd_token", "zd_session", "future"] {
            let c = ZeroCredential(response: response(200, "application/json",
                ["Set-Cookie": "\(name)=\(value); Path=/; Max-Age=31536000; HttpOnly; SameSite=Strict"]))
            XCTAssertEqual(c, ZeroCredential(name: name, value: value))
        }
        XCTAssertNil(ZeroCredential(response: response(200, "application/json")))
    }

    func testCredentialNeverPrintsItsValue() {
        let value = UUID().uuidString
        let c = ZeroCredential(name: "zd_token", value: value)
        var dumped = ""
        dump(c, to: &dumped)
        XCTAssertFalse("\(c) \(String(reflecting: c)) \(dumped)".contains(value))
    }

    func testSystemInfo() throws {
        let json = #"""
        {"hostname":"my-zero","os":"Debian","kernel":"6.12","uptimeSec":4210,"load":[0.1,0.2,0.3],
         "memTotalMB":416,"memAvailMB":120,"diskTotal":31000000000,"diskFree":16000000000,"tempC":59.1,
         "battery":{"capacity":"70","status":"Discharging","time_to_empty_now":"7200"},
         "addrs":[{"iface":"wlan0","addr":"192.0.2.1"}],"time":"2026-12-30T22:00:00Z"}
        """#
        let s = try JSONDecoder().decode(SystemInfo.self, from: Data(json.utf8))
        XCTAssertEqual(s.battery?["capacity"], "70")
        XCTAssertEqual(s.uptimeSec, 4210)
    }

    func testAppsAndWifi() throws {
        let apps = try JSONDecoder().decode([ZeroApp].self, from: Data(#"""
        [{"id":"gps","name":"GPS","terminal":false,"hasIcon":true,"icon":"/api/apps/icon?id=gps&v=1","iconOpaque":true},
         {"id":"kali","name":"Kali VPS","comment":"x","terminal":true,"hasIcon":false,"iconOpaque":false}]
        """#.utf8))
        XCTAssertEqual(apps.map(\.terminal), [false, true])
        XCTAssertNil(apps[1].icon)
        let nets = try JSONDecoder().decode([WifiNetwork].self, from: Data(#"[{"ssid":"Example","signal":80,"security":"WPA2","in_use":true,"known":true}]"#.utf8))
        XCTAssertTrue(nets[0].inUse)
        XCTAssertNotNil(WifiSaver.problem(ssid: "", password: "12345678"))
        XCTAssertNotNil(WifiSaver.problem(ssid: "a", password: "1234567"))
        XCTAssertNil(WifiSaver.problem(ssid: "a", password: ""))
        XCTAssertNil(WifiSaver.problem(ssid: "a", password: "12345678"))
    }

    func testForeground() throws {
        func read(_ s: String) throws -> Foreground { try JSONDecoder().decode(Foreground.self, from: Data(s.utf8)) }
        XCTAssertFalse(try read(#"{"launcher":true,"launcherUp":true}"#).appRunning)
        let app = try read(#"{"launcher":false,"launcherUp":true,"pid":812,"command":"/opt/gps/bin/gps --full"}"#)
        XCTAssertTrue(app.appRunning)
        XCTAssertEqual(app.name, "gps")
    }

    func testHTMLChallengeDoesNotCountAsAuthentication() {
        XCTAssertThrowsError(try ZeroClient.check(Data(), response(401, "text/html"))) {
            XCTAssertEqual($0 as? ZeroError, .notJSON)
        }
    }

    func testServerProbeRequiresARealJSONChallenge() {
        let error = Data(#"{"error":"unauthorized"}"#.utf8)
        XCTAssertNoThrow(try ZeroClient.verifyChallenge(error, response(401, "application/json; charset=utf-8")))
        for (status, type, body) in [(200, "application/json", error), (401, "text/html", error),
                                    (401, "application/json", Data("<html>".utf8)), (200, "text/html", Data())] {
            XCTAssertThrowsError(try ZeroClient.verifyChallenge(body, response(status, type)))
        }
    }

    func testCookieSelectionExcludesOwnerClearsAndExpiredSessions() {
        let v = UUID().uuidString
        for h in ["pair=\(v); Path=/api/pair/; HttpOnly", "old=; Path=/; Max-Age=0; HttpOnly",
                  "expired=\(v); Path=/; Expires=Wed, 21 Oct 2015 07:28:00 GMT; HttpOnly",
                  "other=\(v); Path=/; Domain=example.org; HttpOnly"] {
            XCTAssertNil(ZeroCredential(response: response(200, "application/json", ["Set-Cookie": h])))
        }
    }

    func testPairingVariantsWithRealHTTP() async throws {
        for (env, requiresEntry, name) in [("ZERO_MOCK_PORT", false, "zd_token"),
                                           ("ZERO_MOCK_BETA_PORT", true, "zd_session"),
                                           ("ZERO_MOCK_OK_PORT", false, "zd_session")] {
            guard let port = ProcessInfo.processInfo.environment[env].flatMap(Int.init) else {
                throw XCTSkip("Run Tools/test.sh to start all three fixtures")
            }
            let endpoint = ZeroAddress(host: "127.0.0.1", port: port)
            let guest = ZeroClient(address: endpoint, credential: nil)
            try await guest.verifyServer()
            let pair = try await guest.pairStart()
            XCTAssertEqual(pair.requiresCodeEntry, requiresEntry)
            for _ in 0..<2 {
                let (state, pending) = try await guest.pairStatus(id: pair.id)
                XCTAssertEqual(state, .waiting)
                XCTAssertNil(pending)
            }
            let (state, credential) = try await guest.pairStatus(id: pair.id)
            XCTAssertEqual(state, .approved)
            XCTAssertEqual(credential?.name, name)
            let paired = ZeroClient(address: endpoint, credential: try XCTUnwrap(credential))
            try await paired.verifyServer() // probe is always anonymous
            let info = try await paired.system()
            XCTAssertEqual(info.hostname, "my-zero")
            let (replay, repeatKey) = try await guest.pairStatus(id: pair.id)
            XCTAssertEqual(replay, .expired)
            XCTAssertNil(repeatKey)
            do {
                let _: SystemInfo = try await paired.get("/fixture/redirect")
                XCTFail("An authenticated request followed a redirect")
            } catch ZeroError.server(let status, _) { XCTAssertEqual(status, 302) }
        }
    }

    func testAddress() {
        XCTAssertEqual(ZeroAddress(" 100.64.0.1:8686 "), ZeroAddress("100.64.0.1"))
        XCTAssertEqual(ZeroAddress("100.64.0.0")?.port, 8686)
        XCTAssertEqual(ZeroAddress("100.127.255.255:65535")?.port, 65535)
        for host in ["100.63.255.255", "100.128.0.0", "100.64.0.256", "100.64.0.-1", "100.64.1",
                     "my-zero", "127.0.0.1", "192.0.2.1", "100.064.1.2", "100.64..1", "100.64.0.1:",
                     "100.64.0.1:+80", "100.64.0.1:0", "100.64.0.1:65536", "100.64.0.1@other",
                     "100.64.0.1/path", "100.64.0.1.example.org", "100.64.0.1#path"] {
            XCTAssertNil(ZeroAddress(host), host)
        }
        for bad in ["", "http://x", "a:b", "a:0", "a:70000", "a/b", "a:1:2"] { XCTAssertNil(ZeroAddress(bad), bad) }
        XCTAssertEqual(ZeroAddress("100.64.0.1")!.url("http", "/api/fs/list", query: ["path": "/a b+č&d"]).absoluteString,
                       "http://100.64.0.1:8686/api/fs/list?path=/a%20b%2B%C4%8D%26d")
    }

    func testKeys() {
        XCTAssertTrue(ZeroKey.stroke(for: "a")! == (30, false))
        XCTAssertTrue(ZeroKey.stroke(for: "Q")! == (16, true))
        XCTAssertTrue(ZeroKey.stroke(for: "0")! == (11, false))
        XCTAssertTrue(ZeroKey.stroke(for: ")")! == (11, true))
        XCTAssertTrue(ZeroKey.stroke(for: "m")! == (50, false))
        XCTAssertTrue(ZeroKey.stroke(for: "?")! == (53, true))
        XCTAssertTrue(ZeroKey.stroke(for: "\n")! == (28, false))
        XCTAssertNil(ZeroKey.stroke(for: "č"))
        for byte in UInt8(32)...126 {
            XCTAssertNotNil(ZeroKey.stroke(for: Character(UnicodeScalar(byte))), "missing character \(byte)")
        }
        XCTAssertEqual(KeyLedger.message(103, .down), #"{"t":"key","c":103,"v":1}"#)
    }

    func testKeyLedgerNeverLeavesKeyDown() {
        var k = KeyLedger()
        k.press(103)
        k.press(42)
        XCTAssertTrue(k.release(42))
        XCTAssertFalse(k.release(42))
        XCTAssertEqual(k.releaseAll(), [103])
        XCTAssertEqual(k.releaseAll(), [])
        XCTAssertEqual(k.releaseAfterReconnect().codes, [42, 103])
        let again = k.releaseAfterReconnect()
        XCTAssertEqual(again.codes, [42, 103], "keep pending releases until confirmation")
        k.press(30)
        k.confirm(again.mark)
        XCTAssertEqual(k.releaseAfterReconnect().codes, [30, 42, 103])
        k.confirm(k.releaseAfterReconnect().mark)
        XCTAssertEqual(k.releaseAfterReconnect().codes, [])
    }

    func testActivitySlowsDownOnBusyNetwork() {
        let a = Activity()
        let t = ContinuousClock.now
        XCTAssertNil(a.pulseInterval(t))
        a.frame(t)
        XCTAssertEqual(a.pulseInterval(t), .milliseconds(30))
        a.key(t)
        XCTAssertEqual(a.pulseInterval(t), .milliseconds(15))
        let ping = a.beginPing(t)!
        XCTAssertNil(a.beginPing(t + .seconds(1)), "one outstanding ping at a time")
        a.endPing(ping, t + .milliseconds(20))
        XCTAssertNotNil(a.pulseInterval(t + .milliseconds(20)))
        // With no reply, even new keystrokes must not trigger more pulses.
        let late = a.beginPing(t + .seconds(1))!
        a.key(t + .milliseconds(1200))
        XCTAssertNil(a.pulseInterval(t + .milliseconds(1200)))
        a.endPing(late, t + .milliseconds(1300))
        a.key(t + .milliseconds(4400))
        XCTAssertNotNil(a.pulseInterval(t + .milliseconds(4400)))
    }

    func testBackoff() {
        var b = Backoff()
        XCTAssertEqual((0..<6).map { _ in b.next() }, [1, 2, 4, 8, 10, 10])
        b.reset()
        XCTAssertEqual(b.next(), 1)
    }
}
