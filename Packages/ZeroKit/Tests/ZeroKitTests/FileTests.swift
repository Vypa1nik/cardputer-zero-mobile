import XCTest
@testable import ZeroKit

final class FileTests: XCTestCase {
    func testListDecoding() throws {
        let json = #"{"path":"/home/pi","entries":[{"name":".cache","path":"/home/pi/.cache","dir":true,"size":4096,"modified":"2026-12-31T02:38:11.123456789+01:00","hidden":true},{"name":"a.txt","path":"/home/pi/a.txt","dir":false,"size":5000000000,"modified":"2026-12-31T01:38:11Z"}]}"#
        let folder = try JSONDecoder().decode(ZeroFolder.self, from: Data(json.utf8))
        XCTAssertEqual(folder.entries.map(\.hidden), [true, false])
        XCTAssertEqual(folder.entries[1].size, 5_000_000_000)
        XCTAssertNotNil(folder.entries[0].modified)
        XCTAssertEqual(folder.entries[0].modified, folder.entries[1].modified)
    }

    func testSemicolonAndPlusSurviveInQuery() {
        let url = ZeroAddress("100.64.0.1")!.url("http", "/api/fs/list", query: ["path": "/a;b+c&d=e#f"])
        XCTAssertEqual(url.query(percentEncoded: true), "path=/a%3Bb%2Bc%26d%3De%23f")
    }

    func testFreeName() {
        XCTAssertEqual(FileName.free("photo.jpg", taken: []), "photo.jpg")
        XCTAssertEqual(FileName.free("photo.jpg", taken: ["photo.jpg", "photo 2.jpg"]), "photo 3.jpg")
        XCTAssertEqual(FileName.free(".profile", taken: [".profile"]), ".profile 2")
        XCTAssertEqual(FileName.free("a/b\n", taken: []), "a_b_")
        XCTAssertEqual(Array(FileName.free("a\u{301}", taken: []).unicodeScalars).count, 1)
    }

    func testFileMessages() {
        XCTAssertEqual(FileName.problem(""), "Enter a name.")
        XCTAssertEqual(FileName.problem(String(repeating: "a", count: 241)), "The name is too long.")
        XCTAssertEqual(ZeroError.server(status: 404, message: "").fileText, "This item is no longer on the Zero.")
        XCTAssertEqual(ZeroError.server(status: 409, message: "").fileText, "An item with this name already exists.")
        XCTAssertEqual(ZeroError.server(status: 409, message: "trash").fileText,
                       "Items on this drive can’t be moved to the trash. Nothing was deleted.")
    }

    func testNameProblem() {
        XCTAssertNil(FileName.problem("Café.txt"))
        for bad in ["", ".", "..", "a/b", "a\nb"] { XCTAssertNotNil(FileName.problem(bad), bad) }
        XCTAssertEqual(FileName.join("/", "a"), "/a")
        XCTAssertEqual(FileName.join("/x", "a"), "/x/a")
    }
}

final class PackageMessageTests: XCTestCase {
    func testInstallerMessages() {
        var log = InstallLog()
        log.add("[download] 50")
        XCTAssertEqual(log.step, "Downloading")
        log.add("Reading package lists")
        XCTAssertEqual(log.step, "Checking dependencies")
        log.add("dlstatus:pkg:50:progress")
        XCTAssertEqual(log.step, "Downloading dependencies")
        log.add("pmstatus:pkg:50:progress")
        XCTAssertEqual(log.step, "Installing")
        XCTAssertEqual(InstallError.failed("stopped at 50%").text, "Zero couldn’t install the app: stopped at 50%")
    }

    func testNetworkNameValidation() {
        XCTAssertEqual(WifiSaver.problem(ssid: "", password: ""), "Enter a network name.")
        XCTAssertNil(WifiSaver.problem(ssid: String(repeating: "é", count: 16), password: ""))
        XCTAssertEqual(WifiSaver.problem(ssid: String(repeating: "é", count: 17), password: ""),
                       "Network names can be up to 32 bytes long.")
    }
}
