#if DEBUG && targetEnvironment(simulator)
import ZeroKit
import SwiftUI

/// Standalone screenshot surface. Never create LiveApp, a client or a pairing prompt.
struct OfflineDemo: View {
    @State private var link = ScreenLink()
    @State private var selection = AppTab.screen

    var body: some View {
        TabView(selection: $selection) {
            ForEach(AppTab.enabled, id: \.self) { tab in
                page(tab)
                    .tabItem { Label(tab.title, systemImage: tab.symbol) }
                    .tag(tab)
            }
        }
        .task {
            link.showDemo(Self.testPattern())
            if CommandLine.arguments.contains("land") {
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled else { return }
                let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene
                scene?.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { _ in }
            }
        }
    }

    @ViewBuilder private func page(_ tab: AppTab) -> some View {
        switch tab {
        case .screen:
            ScreenControls(link: link, homeBusy: false, onMenu: {}) { EmptyView() }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        case .zero:
            NavigationStack { AboutView() }
        default:
            ContentUnavailableView {
                Label(tab.title, systemImage: tab.symbol)
            } description: {
                Text("demo.offline")
            }
        }
    }

    private static func testPattern() -> Data {
        var frame = Data([2, 64, 1, 170, 0, 0, 0, 170, 0, 0])
        for y in 0..<170 {
            for x in 0..<320 {
                let edge = x == 0 || y == 0 || x == 319 || y == 169
                let c: UInt16 = edge ? 0xFFFF : (x / 8 + y / 8) % 2 == 0 ? 0x18E3 : UInt16(x / 10) << 11 | UInt16(y / 3) << 5
                frame.append(UInt8(c & 255))
                frame.append(UInt8(c >> 8))
            }
        }
        return frame
    }
}
#endif
