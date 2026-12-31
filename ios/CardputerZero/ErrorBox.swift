import ZeroKit
import SwiftUI

struct PairingRequired: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ContentUnavailableView {
            Label("common.pairFirst", systemImage: "link")
        } actions: {
            Button("common.pair") { model.tab = .screen }.buttonStyle(.bordered)
        }
    }
}

/// Offer a new pairing instead of an endless retry with a rejected key.
struct ErrorBox: View {
    @Environment(AppModel.self) private var model
    @Environment(ConnectionModel.self) private var connection
    let error: ZeroError
    var text: String?
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Text(text ?? error.text).multilineTextAlignment(.center)
            if error == .unauthorized {
                Button("common.pairAgain") { connection.forgetPairing(from: model) }
                    .buttonStyle(.bordered)
            } else {
                Button("common.retry", action: retry).buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }
}
