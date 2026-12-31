import ZeroKit
import SwiftUI

/// Render crisp pixels at most once per display refresh.
struct PixelScreen: UIViewRepresentable {
    let buffer: FrameBuffer

    func makeUIView(context: Context) -> PixelView { PixelView(buffer: buffer) }
    func updateUIView(_ view: PixelView, context: Context) {}
}

final class PixelView: UIView {
    private let buffer: FrameBuffer
    private var display: CADisplayLink?

    init(buffer: FrameBuffer) {
        self.buffer = buffer
        super.init(frame: .zero)
        backgroundColor = Theme.pixelBackground
        layer.magnificationFilter = .nearest
        layer.minificationFilter = .nearest
        layer.contentsGravity = .resize
        isAccessibilityElement = true
        accessibilityLabel = String(localized: "screen.live")
        accessibilityTraits = .image
    }

    required init?(coder: NSCoder) { nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        display?.invalidate()
        display = nil
        guard window != nil else { return }
        buffer.setNeedsImage()
        // Invalidate when detached: CADisplayLink retains its target.
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        display = link
    }

    @objc private func tick() {
        guard let image = buffer.takeImage() else { return }
            CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contents = image
        CATransaction.commit()
    }
}
