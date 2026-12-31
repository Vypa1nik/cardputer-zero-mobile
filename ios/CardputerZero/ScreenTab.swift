import ZeroKit
import SwiftUI

struct ScreenTab: View {
    @Environment(AppModel.self) private var model
    @State private var runningApp: String?
    @State private var askHome = false
    @State private var homeBusy = false

    private var link: ScreenLink { model.link }

    var body: some View {
        if model.isPaired {
            controls
        } else {
            PairingView()
        }
    }

    private var controls: some View {
        ScreenControls(link: link, homeBusy: homeBusy, onMenu: {
            model.runOperation { await menu() }
        }) { status }
        .confirmationDialog("apps.confirmQuit", isPresented: $askHome, titleVisibility: .visible) {
            Button("screen.quit", role: .destructive) { goHome() }
            Button("common.cancel", role: .cancel) {}
        } message: {
            Text(String.localizedStringWithFormat(String(localized: "apps.unsaved"), runningApp ?? String(localized: "apps.other")))
        }
    }

    // MARK: Connection

    @ViewBuilder private var status: some View {
        switch link.state {
        case .live:
            if link.isDisplayAsleep {
                Label("screen.asleep", systemImage: "moon.fill")
                    .font(.callout)
                    .multilineTextAlignment(.center)
                    .padding(Theme.inset)
                    .allowsHitTesting(false)
            }
        case .idle, .connecting:
            cover { ProgressView("common.connecting") }
        case .noSignal:
            cover { Text("screen.noSignal") }
        case .waiting(let error, let seconds):
            cover {
                Text(error.text)
                Text(String.localizedStringWithFormat(String(localized: "common.reconnect"), String(seconds))).foregroundStyle(.secondary).monospacedDigit()
                Button("common.retry") { link.start(model.client) }.buttonStyle(.bordered)
            }
        case .failed(let error):
            cover { ErrorBox(error: error) { link.start(model.client) } }
        }
    }

    private func cover<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: 10) { content() }
            .font(.callout)
            .multilineTextAlignment(.center)
            .minimumScaleFactor(0.6)
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.dimmer.opacity(0.8))
    }

    /// Returning to the menu stops the foreground app. Always confirm first.
    private func menu() async {
        homeBusy = true
        defer { homeBusy = false }
        do {
            let now = try await model.client.foreground()
            if now.appRunning {
                runningApp = now.name
                askHome = true
            } else {
                link.notice = String(localized: "screen.atMenu")
            }
        } catch { link.notice = ZeroError(error).text }
    }

    private func goHome() {
        model.runOperation {
            homeBusy = true
            defer { homeBusy = false }
            do { _ = try await model.client.home() } catch { link.notice = ZeroError(error).text }
        }
    }
}

/// The controls can render a local test pattern without a client or credentials.
struct ScreenControls<Status: View>: View {
    @Environment(\.verticalSizeClass) private var vertical
    @State private var typing = false
    let link: ScreenLink
    let homeBusy: Bool
    let onMenu: () -> Void
    @ViewBuilder let status: Status

    private var landscape: Bool { vertical == .compact }

    var body: some View {
        Group {
            if typing {
                VStack(spacing: 8) {
                    screen
                    typingRow.frame(height: 44)
                }
                .padding(.bottom, 8)
            } else if landscape {
                HStack(spacing: 10) {
                    DirectionPad().frame(width: 162)
                    screen
                    VStack(spacing: 8) { sideKeys }.frame(width: 64)
                }
                .padding(.vertical, 8)
            } else {
                VStack(spacing: 18) {
                    screen
                    HStack(spacing: 8) { sideKeys }
                        .frame(height: 52)
                        .padding(.horizontal, 12)
                    DirectionPad()
                        .frame(maxWidth: 300, maxHeight: 300)
                        .padding(.horizontal, 24)
                    Spacer(minLength: 0)
                }
                .padding(.top, 8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: landscape ? .center : .top)
        .background(Theme.background)
        .background {
            KeyboardCatcher(active: $typing, onText: link.type, onDelete: { link.tap(ZeroKey.backspace) })
                .frame(width: 1, height: 1)
                .accessibilityHidden(true)
        }
        .overlay(alignment: .bottom) { noticeView }
        .environment(link)
        .toolbar(landscape ? .hidden : .visible, for: .tabBar)
    }

    private var screen: some View {
        PixelScreen(buffer: link.buffer)
            .aspectRatio(Theme.screenAspect, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .overlay { status }
    }

    @ViewBuilder private var noticeView: some View {
        if let text = link.notice {
            Text(text)
                .font(.callout)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.thinMaterial, in: .capsule)
                .padding(.bottom, 12)
                .task(id: text) {
                    try? await Task.sleep(for: .seconds(2.5))
                    if !Task.isCancelled { link.notice = nil }
                }
        }
    }

    // MARK: Controls

    @ViewBuilder private var sideKeys: some View {
        HoldKey(code: ZeroKey.esc, name: "key.escape") { Text("key.esc") }
        HoldKey(code: ZeroKey.tab, name: "key.tab") { Text("key.tab") }
        plainKey("key.menu") { Text("key.menu") } action: { onMenu() }
            .disabled(homeBusy)
        plainKey("key.keyboard") { Image(systemName: "keyboard") } action: { typing = true }
    }

    private var typingRow: some View {
        HStack(spacing: Theme.keySpacing) {
            HoldKey(code: ZeroKey.esc, name: "key.escape") { Text("key.esc") }
            HoldKey(code: ZeroKey.tab, name: "key.tab") { Text("key.tab") }
            HoldKey(code: ZeroKey.left, name: "key.left", repeats: true) { Image(systemName: "chevron.left") }
            HoldKey(code: ZeroKey.up, name: "key.up", repeats: true) { Image(systemName: "chevron.up") }
            HoldKey(code: ZeroKey.down, name: "key.down", repeats: true) { Image(systemName: "chevron.down") }
            HoldKey(code: ZeroKey.right, name: "key.right", repeats: true) { Image(systemName: "chevron.right") }
            plainKey("key.hideKeyboard") { Image(systemName: "keyboard.chevron.compact.down") } action: { typing = false }
        }
        .padding(.horizontal, 8)
    }

    private func plainKey<L: View>(_ name: LocalizedStringKey, @ViewBuilder label: () -> L, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            label()
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.surface, in: .rect(cornerRadius: Theme.keyRadius))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
    }
}
