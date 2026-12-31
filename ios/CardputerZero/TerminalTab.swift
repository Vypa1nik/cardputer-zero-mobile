import ZeroKit
import SwiftTerm
import SwiftUI

struct TerminalTab: View {
    @Environment(AppModel.self) private var model
    @State private var keyboard = false

    private var link: TerminalLink { model.terminal }

    var body: some View {
        NavigationStack {
            Group {
                if model.isPaired {
                    TerminalScreen(link: link, keyboard: $keyboard)
                        .padding(.horizontal, 6)
                        .overlay { status }
                } else {
                    PairingRequired()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(Theme.background)
            .navigationTitle(AppTab.terminal.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { keyboard.toggle() } label: {
                        Image(systemName: keyboard ? "keyboard.chevron.compact.down" : "keyboard")
                    }
                    .accessibilityLabel(keyboard ? String(localized: "key.hideKeyboard") : String(localized: "key.showKeyboard"))
                    .disabled(!model.isPaired)
                }
            }
        }
    }

    @ViewBuilder private var status: some View {
        switch link.state {
        case .live: EmptyView()
        case .idle, .connecting: cover { ProgressView("common.connecting") }
        case .waiting(let error, let seconds):
            cover {
                ErrorBox(error: error) { link.start(model.client) }
                Text(String.localizedStringWithFormat(String(localized: "common.reconnect"), String(seconds))).foregroundStyle(.secondary).monospacedDigit()
            }
        case .failed(let error): cover { ErrorBox(error: error) { link.start(model.client) } }
        }
    }

    private func cover<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: 4) { content() }
            .padding(Theme.sectionSpacing)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background.opacity(0.85))
    }
}

/// SwiftTerm attached to the active Zero session.
private struct TerminalScreen: UIViewRepresentable {
    @Environment(\.dynamicTypeSize) private var typeSize
    let link: TerminalLink
    @Binding var keyboard: Bool

    private static func font() -> UIFont {
        UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .monospacedSystemFont(ofSize: 12, weight: .regular), maximumPointSize: 24)
    }

    func makeCoordinator() -> Coordinator { Coordinator(link) }

    func makeUIView(context: Context) -> ZeroTerminal {
        let view = ZeroTerminal(frame: CGRect(x: 0, y: 0, width: 380, height: 500), font: Self.font())
        view.nativeBackgroundColor = UIColor(Theme.background)
        view.nativeForegroundColor = Theme.terminalText
        view.caretColor = UIColor(Theme.accent)
        view.keyboardAppearance = .dark
        view.inputAccessoryView = KeyRow(view)
        view.terminalDelegate = context.coordinator
        view.focusChanged = { focused in
            // Update focus outside the current view update.
            DispatchQueue.main.async { if keyboard != focused { keyboard = focused } }
        }
        link.onOutput = { [weak view] data in view?.feed(byteArray: [UInt8](data)[...]) }
        return view
    }

    func updateUIView(_ view: ZeroTerminal, context: Context) {
        let font = Self.font()
        if view.font.pointSize != font.pointSize { view.font = font }
        if keyboard != view.isFirstResponder {
            DispatchQueue.main.async {
                if keyboard { _ = view.becomeFirstResponder() } else { _ = view.resignFirstResponder() }
            }
        }
    }

    static func dismantleUIView(_ view: ZeroTerminal, coordinator: Coordinator) { coordinator.link.onOutput = nil }

    @MainActor final class Coordinator: NSObject, @preconcurrency TerminalViewDelegate {
        let link: TerminalLink
        init(_ link: TerminalLink) { self.link = link }

        func send(source: TerminalView, data: ArraySlice<UInt8>) { link.send(Data(data)) }
        func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) { link.resize(cols: newCols, rows: newRows) }
        func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
            guard let url = URL(string: link), ["http", "https"].contains(url.scheme?.lowercased()) else { return }
            UIApplication.shared.open(url)
        }
        func setTerminalTitle(source: TerminalView, title: String) {}
        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
        func scrolled(source: TerminalView, position: Double) {}
        /// Never let a remote process overwrite the local clipboard.
        func clipboardCopy(source: TerminalView, content: Data) {}
        func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
    }
}

final class ZeroTerminal: TerminalView {
    var focusChanged: ((Bool) -> Void)?

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        focusChanged?(isFirstResponder)
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        focusChanged?(isFirstResponder)
        return ok
    }
}

/// Accessory row for ESC, Tab, Ctrl and the arrow keys.
private final class KeyRow: UIInputView, UIInputViewAudioFeedback {
    private weak var terminal: TerminalView?
    private let control = UIButton(type: .system)
    private var timer: Timer?
    var enableInputClicksWhenVisible: Bool { true }

    init(_ terminal: TerminalView) {
        self.terminal = terminal
        super.init(frame: CGRect(x: 0, y: 0, width: 380, height: 50), inputViewStyle: .keyboard)
        autoresizingMask = .flexibleWidth
        let escape = key(UIButton(type: .system), String(localized: "key.esc")) { $0.send([0x1B]) }
        let tab = key(UIButton(type: .system), String(localized: "key.tab")) { $0.send([0x09]) }
        _ = key(control, String(localized: "key.control")) { $0.controlModifier.toggle() }
        control.accessibilityHint = String(localized: "key.controlHint")
        let keys = [escape, tab, control,
                    arrow("arrow.left", String(localized: "key.left"), "D"), arrow("arrow.down", String(localized: "key.down"), "B"),
                    arrow("arrow.up", String(localized: "key.up"), "A"), arrow("arrow.right", String(localized: "key.right"), "C")]
        let stack = UIStackView(arrangedSubviews: keys)
        stack.distribution = .fillEqually
        stack.spacing = Theme.keySpacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: Theme.keySpacing),
            stack.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -Theme.keySpacing),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            stack.heightAnchor.constraint(equalToConstant: 44),
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(showControl), name: .terminalViewControlModifierReset, object: terminal)
        showControl()
    }

    required init?(coder: NSCoder) { nil }

    private func key(_ button: UIButton, _ title: String, _ press: @escaping (TerminalView) -> Void) -> UIButton {
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 16, weight: .medium)
        button.setTitleColor(Theme.keyText, for: .normal)
        button.tintColor = Theme.keyText
        button.backgroundColor = Theme.terminalKey
        button.layer.cornerRadius = 8
        button.addAction(UIAction { [weak self] _ in
            guard let self, let terminal else { return }
            UIDevice.current.playInputClick()
            press(terminal)
            showControl()
        }, for: .touchDown)
        return button
    }

    /// Repeat while held.
    private func arrow(_ symbol: String, _ label: String, _ letter: Character) -> UIButton {
        let send: (TerminalView) -> Void = {
            $0.send(txt: "\u{1b}" + ($0.getTerminal().applicationCursor ? "O" : "[") + String(letter))
        }
        let button = key(UIButton(type: .system), "") { [weak self] terminal in
            send(terminal)
            self?.timer?.invalidate()
            let started = Date()
            self?.timer = .scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak terminal] timer in
                guard let terminal else { return timer.invalidate() }
                if Date().timeIntervalSince(started) > 0.4 { send(terminal) }
            }
        }
        button.setImage(UIImage(systemName: symbol), for: .normal)
        button.accessibilityLabel = label
        button.addAction(UIAction { [weak self] _ in self?.timer?.invalidate() },
                         for: [.touchUpInside, .touchUpOutside, .touchCancel])
        return button
    }

    override func willMove(toWindow window: UIWindow?) {
        super.willMove(toWindow: window)
        if window == nil { timer?.invalidate() }
    }

    @objc private func showControl() {
        let on = terminal?.controlModifier ?? false
        control.backgroundColor = on ? UIColor(Theme.accent) : Theme.terminalKey
        control.setTitleColor(on ? Theme.activeKeyText : Theme.keyText, for: .normal)
        control.accessibilityTraits = on ? [.button, .selected] : .button
    }
}
