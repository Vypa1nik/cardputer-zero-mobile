import SwiftUI

/// Shared SwiftUI and UIKit appearance. Keep the hardware screen unfiltered.
enum Theme {
    static let accent = Color(red: 1, green: 0x82 / 255, blue: 0x1B / 255)
    static let background = Color(red: 0.035, green: 0.035, blue: 0.045)
    static let surface = Color(red: 0.13, green: 0.13, blue: 0.15)
    static let onAccent = Color.black
    static let text = Color.white
    static let destructive = Color.red
    static let secondaryAction = Color.gray
    static let dimmer = Color.black
    static let pixelBackground = UIColor.black
    static let keyText = UIColor.white
    static let activeKeyText = UIColor.black
    static let terminalText = UIColor(white: 0.92, alpha: 1)
    static let terminalKey = UIColor(white: 0.3, alpha: 1)
    static let keyRadius: CGFloat = 14
    static let keySpacing: CGFloat = 6
    static let inset: CGFloat = 16
    static let sectionSpacing: CGFloat = 24
    static let setupWidth: CGFloat = 440
    static let screenAspect: CGFloat = 320.0 / 170.0
}
