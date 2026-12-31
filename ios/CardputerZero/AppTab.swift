import SwiftUI

/// Case order is tab order. Omit optional tabs from `enabled` to hide them.
/// Screen and Zero remain available for pairing and endpoint management.
enum AppTab: CaseIterable, Hashable {
    case screen, apps, files, terminal, zero

    static let enabled = allCases

    var title: String {
        switch self {
        case .screen: String(localized: "tab.screen")
        case .apps: String(localized: "tab.apps")
        case .files: String(localized: "tab.files")
        case .terminal: String(localized: "tab.terminal")
        case .zero: String(localized: "tab.zero")
        }
    }

    var symbol: String {
        switch self {
        case .screen: "display"
        case .apps: "square.grid.2x2"
        case .files: "folder"
        case .terminal: "terminal"
        case .zero: "cpu"
        }
    }

    @MainActor @ViewBuilder var content: some View {
        switch self {
        case .screen: ScreenTab()
        case .apps: AppsTab()
        case .files: FilesTab()
        case .terminal: TerminalTab()
        case .zero: ZeroTab()
        }
    }
}

enum ZeroPage: Hashable { case wifi, store, about }
