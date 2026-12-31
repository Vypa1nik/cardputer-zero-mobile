import SwiftUI

@main
struct CardputerZeroApp: App {
    var body: some Scene {
        WindowGroup {
            content
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
    }

    @ViewBuilder private var content: some View {
        #if DEBUG && targetEnvironment(simulator)
        if CommandLine.arguments.contains("demo") {
            OfflineDemo()
        } else {
            LiveApp()
        }
        #else
        LiveApp()
        #endif
    }
}

private struct LiveApp: View {
    @State private var connection = ConnectionModel()

    var body: some View {
        Group {
            if let session = connection.session {
                RootView()
                    .environment(session)
                    .id(ObjectIdentifier(session))
            } else {
                SetupView()
            }
        }
        .environment(connection)
    }
}
