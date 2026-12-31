import CoreGraphics
import Foundation

public enum FrameError: Error, Equatable {
    case tooShort
    case unknownType(UInt8)
    case badGeometry
    case wrongLength(expected: Int, got: Int)
    /// A row band arrived before its base frame.
    case noBaseFrame
}

/// A /ws/screen message: a 10-byte header followed by RGB565 pixels, all little-endian.
public struct FrameHeader: Equatable {
    public static let size = 10
    /// Reject implausible dimensions before allocating the pixel buffer.
    static let maxSide = 4096

    public let width: Int
    public let height: Int
    public let firstRow: Int
    public let rowCount: Int

    public init(_ data: Data) throws {
        guard data.count >= Self.size else { throw FrameError.tooShort }
        let base = data.startIndex
        guard data[base] == 2 else { throw FrameError.unknownType(data[base]) }
        func u16(_ offset: Int) -> Int {
            Int(data[base + offset]) | Int(data[base + offset + 1]) << 8
        }
        width = u16(1)
        height = u16(3)
        firstRow = u16(5)
        rowCount = u16(7)
        guard width > 0, height > 0, rowCount > 0,
              width <= Self.maxSide, height <= Self.maxSide,
              firstRow + rowCount <= height
        else { throw FrameError.badGeometry }
        let expected = Self.size + rowCount * width * 2
        guard data.count == expected else {
            throw FrameError.wrongLength(expected: expected, got: data.count)
        }
    }

    public var isFull: Bool { firstRow == 0 && rowCount == height }
}

/// Reconstructs the Zero display off the main thread. The view calls
/// `takeImage()` at most once per display refresh.
public final class FrameBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var pixels: [UInt32] = []
    private var width = 0
    private var height = 0
    private var dirty = false
    private var nonBlackPixels = 0

    /// A missing frame is not a sleeping display.
    var isBlack: Bool { lock.withLock { !pixels.isEmpty && nonBlackPixels == 0 } }

    public init() {}

    @discardableResult
    public func apply(_ message: Data) throws -> FrameHeader {
        let header = try FrameHeader(message)
        lock.lock()
        defer { lock.unlock() }
        if header.width != width || header.height != height {
            guard header.isFull else { throw FrameError.noBaseFrame }
            width = header.width
            height = header.height
            pixels = [UInt32](repeating: 0xFF00_0000, count: width * height)
        }
        let start = header.firstRow * width
        let count = header.rowCount * width
        // Count only replaced pixels. A black band can leave other rows lit.
        let full = header.isFull
        var lit = full ? 0 : nonBlackPixels
        message.withUnsafeBytes { raw in
            pixels.withUnsafeMutableBufferPointer { out in
                for i in 0..<count {
                    let v = UInt16(littleEndian: raw.loadUnaligned(
                        fromByteOffset: FrameHeader.size + i * 2, as: UInt16.self))
                    if !full && out[start + i] != 0xFF00_0000 { lit -= 1 }
                    if v != 0 { lit += 1 }
                    out[start + i] = Self.rgba(v)
                }
            }
        }
        nonBlackPixels = lit
        dirty = true
        return header
    }

    /// Discard the previous connection's frame before accepting new bands.
    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        width = 0
        height = 0
        pixels = []
        nonBlackPixels = 0
        dirty = false
    }

    /// A new view (after rotation or switching tabs) needs the last image
    /// even if nothing on the Zero has changed.
    public func setNeedsImage() {
        lock.lock()
        defer { lock.unlock() }
        dirty = width > 0
    }

    /// Returns the latest image, or nil if nothing has changed since the last call.
    public func takeImage() -> CGImage? {
        lock.lock()
        guard dirty, width > 0 else { lock.unlock(); return nil }
        dirty = false
        let (w, h) = (width, height)
        let bytes = pixels.withUnsafeBytes { Data($0) }
        lock.unlock()
        guard let provider = CGDataProvider(data: bytes as CFData) else { return nil }
        return CGImage(
            width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    func pixel(x: Int, y: Int) -> UInt32 {
        lock.lock()
        defer { lock.unlock() }
        return pixels[y * width + x]
    }

    /// Expand RGB565 to R, G, B, X bytes in memory (0xXXBBGGRR on little-endian CPUs).
    static func rgba(_ v: UInt16) -> UInt32 {
        let r = UInt32(v >> 11) & 31
        let g = UInt32(v >> 5) & 63
        let b = UInt32(v) & 31
        return 0xFF00_0000 | ((b << 3 | b >> 2) << 16) | ((g << 2 | g >> 4) << 8) | (r << 3 | r >> 2)
    }
}
