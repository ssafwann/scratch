import AppKit
import SwiftUI

struct TaskTextField: View {
    let placeholder: String
    @Binding var text: String
    let palette: NotePalette
    var autofocus = false
    var singleLine = false
    var fontSize: CGFloat = 13
    var isEnabled = true
    var focusRequest = 0
    var cancel: (() -> Void)?
    let submit: () -> Void

    @State private var isFocused = false

    var body: some View {
        Editor(text: $text, palette: palette, label: placeholder, autofocus: autofocus, singleLine: singleLine, fontSize: fontSize,
               isEnabled: isEnabled, focusRequest: focusRequest,
               onFocusChange: { isFocused = $0 }, cancel: cancel, submit: submit)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(placeholder)
                        .font(.system(size: fontSize, weight: singleLine ? .semibold : .regular))
                        .foregroundStyle(palette.composerTint)
                        .padding(.top, 1)
                        .padding(.leading, isFocused ? TaskEditor.caretWidth + 2 : 0)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }
}

private struct Editor: NSViewRepresentable {
    @Binding var text: String
    let palette: NotePalette
    let label: String
    let autofocus: Bool
    let singleLine: Bool
    let fontSize: CGFloat
    let isEnabled: Bool
    let focusRequest: Int
    let onFocusChange: (Bool) -> Void
    let cancel: (() -> Void)?
    let submit: () -> Void

    private var font: NSFont { .systemFont(ofSize: fontSize, weight: singleLine ? .semibold : .regular) }

    func makeNSView(context: Context) -> NSScrollView {
        let editor = TaskEditor()
        editor.isRichText = false
        editor.importsGraphics = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticLinkDetectionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.font = font
        editor.singleLine = singleLine
        editor.drawsBackground = false
        editor.textContainerInset = .zero
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainer?.widthTracksTextView = true
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.setAccessibilityLabel(label)
        editor.delegate = context.coordinator
        editor.autofocus = autofocus

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.documentView = editor
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? TaskEditor else { return }
        context.coordinator.text = $text
        editor.submit = submit
        editor.cancel = cancel
        editor.onFocusChange = onFocusChange
        if !isEnabled, editor.window?.firstResponder === editor {
            editor.window?.makeFirstResponder(nil)
        }
        editor.isEditable = isEnabled
        editor.isSelectable = isEnabled
        editor.textColor = NSColor(palette.ink)
        editor.insertionPointColor = NSColor(palette.accent)
        if editor.string != text {
            editor.string = text
        }
        if context.coordinator.focusRequest != focusRequest {
            context.coordinator.focusRequest = focusRequest
            editor.requestFocus()
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0 else { return nil }
        if singleLine { return CGSize(width: width, height: 17) }
        // A trailing newline adds an empty line. Include it in the measurement.
        let measuredText = text.hasSuffix("\n") ? text + " " : text
        let bounds = (measuredText as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font]
        )
        let editor = nsView.documentView as? NSTextView
        let lineHeight = editor?.layoutManager?.defaultLineHeight(for: font) ?? fontSize + 3
        return CGSize(width: width, height: min(max(ceil(bounds.height) + 2, 19), ceil(lineHeight) * 4 + 2))
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, focusRequest: focusRequest)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        var focusRequest: Int

        init(text: Binding<String>, focusRequest: Int) {
            self.text = text
            self.focusRequest = focusRequest
        }

        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView else { return }
            text.wrappedValue = editor.string
        }
    }
}

private final class TaskEditor: NSTextView {
    static let caretWidth: CGFloat = 2

    var autofocus = false
    var singleLine = false
    var onFocusChange: ((Bool) -> Void)?
    var submit: (() -> Void)?
    var cancel: (() -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if autofocus { requestFocus() }
    }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        reportFocusChange()
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        reportFocusChange()
        return true
    }

    private func reportFocusChange() {
        // Report after AppKit completes the responder change.
        Task { @MainActor [weak self] in
            guard let self else { return }
            onFocusChange?(window?.firstResponder === self)
        }
    }

    override func drawInsertionPoint(in rect: NSRect, color: NSColor, turnedOn flag: Bool) {
        var caretRect = rect
        caretRect.size.width = Self.caretWidth
        super.drawInsertionPoint(in: caretRect, color: insertionPointColor, turnedOn: flag)
    }

    func requestFocus() {
        Task { @MainActor [weak self] in
            guard let self, isEditable, window?.isKeyWindow == true else { return }
            if window?.makeFirstResponder(self) == true, singleLine { moveToEndOfDocument(nil) }
        }
    }

    override func keyDown(with event: NSEvent) {
        if !hasMarkedText(), let key = event.charactersIgnoringModifiers, key == "\r" || key == "\u{3}" {
            if event.modifierFlags.contains(.shift), !singleLine {
                insertText("\n", replacementRange: selectedRange())
            } else {
                submit?()
            }
            return
        }
        if !hasMarkedText(), event.charactersIgnoringModifiers == "\u{1b}", let cancel {
            cancel()
            return
        }
        super.keyDown(with: event)
    }
}
