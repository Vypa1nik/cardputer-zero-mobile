import XCTest
@testable import ZeroKit

final class FrameDecoderTests: XCTestCase {
    func message(type: UInt8 = 2, w: Int = 320, h: Int = 170, y0: Int = 0, n: Int = 170, fill: UInt16 = 0) -> Data {
        var d = Data([type])
        for v in [w, h, y0, n] { d.append(UInt8(v & 255)); d.append(UInt8(v >> 8)) }
        d.append(0)
        for _ in 0..<(n * w) { d.append(UInt8(fill & 255)); d.append(UInt8(fill >> 8)) }
        return d
    }

    func testFullFrame() throws {
        let fb = FrameBuffer()
        let msg = message(fill: 0xF800)
        XCTAssertEqual(msg.count, 108_810)
        let h = try fb.apply(msg)
        XCTAssertTrue(h.isFull)
        XCTAssertEqual(fb.pixel(x: 0, y: 0), 0xFF00_00FF)
        XCTAssertEqual(fb.pixel(x: 319, y: 169), 0xFF00_00FF)
    }

    func testBlackRequiresAnEntireReconstructedFrame() throws {
        let fb = FrameBuffer()
        XCTAssertFalse(fb.isBlack, "No frame is not a black frame")
        let black = message(w: 2, h: 3, n: 3)
        try fb.apply(black)
        XCTAssertTrue(fb.isBlack)
        XCTAssertNotNil(fb.takeImage())
        XCTAssertTrue(fb.isBlack, "Consuming the image must not change its content")

        var onePixel = message(w: 2, h: 3, y0: 2, n: 1)
        onePixel[onePixel.endIndex - 2] = 1
        try fb.apply(onePixel)
        XCTAssertFalse(fb.isBlack, "Even the dimmest blue pixel counts")
        try fb.apply(onePixel)
        try fb.apply(message(w: 2, h: 3, n: 2))
        XCTAssertFalse(fb.isBlack, "A black band must not hide a lit pixel in another row")
        XCTAssertThrowsError(try fb.apply(black.dropLast()))
        XCTAssertFalse(fb.isBlack)
        try fb.apply(message(w: 2, h: 3, y0: 2, n: 1))
        XCTAssertTrue(fb.isBlack)

        try fb.apply(message(w: 2, h: 3, n: 3, fill: 0xFFFF))
        XCTAssertFalse(fb.isBlack)
        try fb.apply(message(w: 1, h: 1, n: 1))
        XCTAssertTrue(fb.isBlack, "A resize replaces all previous pixels")
        fb.reset()
        XCTAssertFalse(fb.isBlack)
    }

    #if DEBUG
    @MainActor
    func testBlackDisplayRemainsLiveAndAcceptsInput() async {
        let link = ScreenLink()
        XCTAssertFalse(link.isDisplayAsleep)
        link.showDemo(message(w: 2, h: 2, n: 2))
        XCTAssertEqual(link.state, .live)
        XCTAssertTrue(link.isDisplayAsleep)
        link.type("€")
        XCTAssertEqual(link.notice, "The Zero keyboard doesn’t have a key for “€”.")
        link.showDemo(message(w: 2, h: 2, y0: 1, n: 1, fill: 1))
        XCTAssertFalse(link.isDisplayAsleep)
        link.showDemo(message(w: 2, h: 2, y0: 1, n: 1))
        XCTAssertTrue(link.isDisplayAsleep)
        link.stop()
        XCTAssertFalse(link.isDisplayAsleep)
    }
    #endif

    func testColours() {
        XCTAssertEqual(FrameBuffer.rgba(0x0000), 0xFF00_0000)
        XCTAssertEqual(FrameBuffer.rgba(0xFFFF), 0xFFFF_FFFF)
        XCTAssertEqual(FrameBuffer.rgba(0x07E0), 0xFF00_FF00)
        XCTAssertEqual(FrameBuffer.rgba(0x001F), 0xFFFF_0000)
    }

    func testBandChangesOnlyItsRows() throws {
        let fb = FrameBuffer()
        try fb.apply(message(fill: 0))
        try fb.apply(message(y0: 10, n: 3, fill: 0xFFFF))
        XCTAssertEqual(fb.pixel(x: 5, y: 9), 0xFF00_0000)
        XCTAssertEqual(fb.pixel(x: 0, y: 10), 0xFFFF_FFFF)
        XCTAssertEqual(fb.pixel(x: 319, y: 12), 0xFFFF_FFFF)
        XCTAssertEqual(fb.pixel(x: 0, y: 13), 0xFF00_0000)
    }

    func testLastRowBand() throws {
        let fb = FrameBuffer()
        try fb.apply(message())
        try fb.apply(message(y0: 169, n: 1, fill: 0xFFFF))
        XCTAssertEqual(fb.pixel(x: 319, y: 169), 0xFFFF_FFFF)
    }

    func testDamagedMessages() throws {
        let fb = FrameBuffer()
        try fb.apply(message(fill: 0x07E0))
        XCTAssertThrowsError(try fb.apply(Data())) { XCTAssertEqual($0 as? FrameError, .tooShort) }
        XCTAssertThrowsError(try fb.apply(Data([2, 0, 0]))) { XCTAssertEqual($0 as? FrameError, .tooShort) }
        XCTAssertThrowsError(try fb.apply(message(type: 1))) { XCTAssertEqual($0 as? FrameError, .unknownType(1)) }
        XCTAssertThrowsError(try fb.apply(message().dropLast())) {
            XCTAssertEqual($0 as? FrameError, .wrongLength(expected: 108_810, got: 108_809))
        }
        XCTAssertThrowsError(try fb.apply(message(y0: 169, n: 2))) { XCTAssertEqual($0 as? FrameError, .badGeometry) }
        XCTAssertThrowsError(try fb.apply(message(n: 0))) { XCTAssertEqual($0 as? FrameError, .badGeometry) }
        XCTAssertEqual(fb.pixel(x: 0, y: 0), 0xFF00_FF00, "A malformed message must not change the frame")
    }

    func testBandBeforeFullFrame() {
        XCTAssertThrowsError(try FrameBuffer().apply(message(y0: 1, n: 1))) {
            XCTAssertEqual($0 as? FrameError, .noBaseFrame)
        }
    }

    func testSlicedDataWithNonZeroStartIndex() throws {
        let sliced = (Data([9, 9, 9]) + message(fill: 0xFFFF)).dropFirst(3)
        let fb = FrameBuffer()
        try fb.apply(sliced)
        XCTAssertEqual(fb.pixel(x: 319, y: 169), 0xFFFF_FFFF)
    }

    func testImageOnlyWhenChanged() throws {
        let fb = FrameBuffer()
        XCTAssertNil(fb.takeImage())
        try fb.apply(message(fill: 0xF800))
        let image = try XCTUnwrap(fb.takeImage())
        XCTAssertEqual([image.width, image.height], [320, 170])
        let bytes = try XCTUnwrap(image.dataProvider?.data as Data?)
        XCTAssertEqual(Array(bytes.prefix(3)), [255, 0, 0], "RGB byte order")
        XCTAssertNil(fb.takeImage())
        fb.setNeedsImage()
        XCTAssertNotNil(fb.takeImage(), "A new view needs the last image after rotation")
        fb.reset()
        fb.setNeedsImage()
        XCTAssertNil(fb.takeImage())
    }
}
