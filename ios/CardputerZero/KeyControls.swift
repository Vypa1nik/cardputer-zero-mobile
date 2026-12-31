import ZeroKit
import SwiftUI

/// Keep the remote key down for the duration of a touch.
struct HoldKey<Label: View>: View {
    @Environment(ScreenLink.self) private var link
    let code: Int
    let name: LocalizedStringKey
    var repeats = false
    var prominent = false
    @ViewBuilder let label: Label

    /// Unlike onEnded, gesture state also resets when the system interrupts a touch.
    @GestureState private var touching = false
    @State private var size: CGSize = .zero

    var body: some View {
        label
            .font(.headline)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(prominent ? Theme.onAccent : .primary)
            .background(prominent ? Theme.accent : Theme.surface, in: .rect(cornerRadius: Theme.keyRadius))
            .brightness(touching ? 0.18 : 0)
            .scaleEffect(touching ? 0.95 : 1)
            .animation(.easeOut(duration: 0.08), value: touching)
            .contentShape(.rect)
            .background(GeometryReader { g in
                Color.clear.onChange(of: g.size, initial: true) { _, s in size = s }
            })
            .gesture(DragGesture(minimumDistance: 0).updating($touching) { value, state, _ in
                state = CGRect(origin: .zero, size: size).insetBy(dx: -12, dy: -12).contains(value.location)
            })
            .onChange(of: touching) { _, down in
                if down { link.keyDown(code, repeats: repeats) } else { link.keyUp(code) }
            }
            .onDisappear { link.keyUp(code) }
            .sensoryFeedback(.impact(weight: .light), trigger: touching) { _, down in down }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(name)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { link.tap(code) }
    }
}

struct DirectionPad: View {
    var body: some View {
        Grid(horizontalSpacing: Theme.keySpacing, verticalSpacing: Theme.keySpacing) {
            GridRow {
                Color.clear
                arrow(ZeroKey.up, "key.up", "chevron.up")
                Color.clear
            }
            GridRow {
                arrow(ZeroKey.left, "key.left", "chevron.left")
                HoldKey(code: ZeroKey.enter, name: "common.ok", prominent: true) { Text("common.ok") }
                arrow(ZeroKey.right, "key.right", "chevron.right")
            }
            GridRow {
                Color.clear
                arrow(ZeroKey.down, "key.down", "chevron.down")
                Color.clear
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func arrow(_ code: Int, _ name: LocalizedStringKey, _ icon: String) -> some View {
        HoldKey(code: code, name: name, repeats: true) { Image(systemName: icon) }
    }
}

/// Route iPhone keyboard input directly to Zero.
struct KeyboardCatcher: UIViewRepresentable {
    @Binding var active: Bool
    let onText: (String) -> Void
    let onDelete: () -> Void

    func makeUIView(context: Context) -> Catcher { Catcher() }

    func updateUIView(_ view: Catcher, context: Context) {
        view.onText = onText
        view.onDelete = onDelete
        view.onResign = { active = false }
        // Defer focus changes until after the view update.
        DispatchQueue.main.async {
            if active, !view.isFirstResponder { view.becomeFirstResponder() }
            if !active, view.isFirstResponder { _ = view.resignFirstResponder() }
        }
    }

    final class Catcher: UIView, UIKeyInput {
        var onText: (String) -> Void = { _ in }
        var onDelete: () -> Void = {}
        var onResign: () -> Void = {}

        var keyboardType: UIKeyboardType = .asciiCapable
        var keyboardAppearance: UIKeyboardAppearance = .dark
        var autocorrectionType: UITextAutocorrectionType = .no
        var autocapitalizationType: UITextAutocapitalizationType = .none
        var spellCheckingType: UITextSpellCheckingType = .no
        var smartQuotesType: UITextSmartQuotesType = .no
        var smartDashesType: UITextSmartDashesType = .no
        var smartInsertDeleteType: UITextSmartInsertDeleteType = .no

        override var canBecomeFirstResponder: Bool { true }
        var hasText: Bool { true }
        func insertText(_ text: String) { onText(text) }
        func deleteBackward() { onDelete() }

        override func resignFirstResponder() -> Bool {
            let done = super.resignFirstResponder()
            if done { DispatchQueue.main.async { self.onResign() } }
            return done
        }
    }
}
