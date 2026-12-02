import AppKit
import SwiftUI

struct TaskEditorIndentation {
    let selection: Binding<NSRange?>
    let change: (TaskIndentation) -> Void
}

struct TaskTextField: View {
    static let minimumMultilineHeight: CGFloat = 19

    let placeholder: String
    @Binding var text: String
    let palette: NotePalette
    var autofocus = false
    var singleLine = false
    var fontSize: CGFloat = 13
    var isEnabled = true
    var focusRequest = 0
    var onEscape: (() -> Void)?
    var onTab: (() -> Void)?
    var onBacktab: (() -> Void)?
    var indentation: TaskEditorIndentation?
    var undoScope: Int64?
    var drawsPlaceholderInEditor = false
    let submit: () -> Void

    var body: some View {
        Editor(text: $text, palette: palette, label: placeholder, autofocus: autofocus, singleLine: singleLine, fontSize: fontSize,
               isEnabled: isEnabled, focusRequest: focusRequest,
               onEscape: onEscape, onTab: onTab, onBacktab: onBacktab, indentation: indentation,
               undoScope: undoScope, drawsPlaceholderInEditor: drawsPlaceholderInEditor, submit: submit)
            // Give AppKit room to draw the caret at the edges without shifting the text.
            .padding(.horizontal, -Editor.caretInset)
            .overlay(alignment: .topLeading) {
                if !drawsPlaceholderInEditor, text.isEmpty {
                    Text(placeholder)
                        .font(.system(size: fontSize, weight: singleLine ? .semibold : .regular))
                        .foregroundStyle(palette.composerTint)
                        .padding(.top, 1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }
}

private struct Editor: NSViewRepresentable {
    static let caretInset: CGFloat = 2

    @Binding var text: String
    let palette: NotePalette
    let label: String
    let autofocus: Bool
    let singleLine: Bool
    let fontSize: CGFloat
    let isEnabled: Bool
    let focusRequest: Int
    let onEscape: (() -> Void)?
    let onTab: (() -> Void)?
    let onBacktab: (() -> Void)?
    let indentation: TaskEditorIndentation?
    let undoScope: Int64?
    let drawsPlaceholderInEditor: Bool
    let submit: () -> Void

    private var font: NSFont { .systemFont(ofSize: fontSize, weight: singleLine ? .semibold : .regular) }

    func makeNSView(context: Context) -> NSScrollView {
        let editor = TaskEditor()
#if SCRATCH_APPKIT_TESTS
        if context.environment.edgeCapturesFooter { EdgeEditorProbe.footer = editor }
#endif
        editor.isRichText = false
        editor.allowsUndo = true
        editor.importsGraphics = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticLinkDetectionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.font = font
        editor.singleLine = singleLine
        editor.drawsBackground = false
        editor.textContainerInset = NSSize(width: Self.caretInset, height: 0)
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
        editor.onEscape = onEscape
        editor.onTab = onTab
        editor.onBacktab = onBacktab
        editor.indentation = indentation
        if !isEnabled, editor.window?.firstResponder === editor {
            editor.window?.makeFirstResponder(nil)
        }
        editor.isEditable = isEnabled
        editor.isSelectable = isEnabled
        let ink = NSColor(palette.ink)
        editor.textColor = ink
        editor.insertionPointColor = NSColor(palette.accent)
        let selection = palette.selectionColors(ink: ink)
        if editor.selectedTextAttributes[.backgroundColor] as? NSColor != selection.background
            || editor.selectedTextAttributes[.foregroundColor] as? NSColor != selection.foreground {
            editor.selectedTextAttributes = [.backgroundColor: selection.background,
                                             .foregroundColor: selection.foreground]
        }
        if drawsPlaceholderInEditor {
            if editor.accessibilityLabel() != label { editor.setAccessibilityLabel(label) }
            editor.placeholder = NSAttributedString(string: label, attributes: [
                .font: font, .foregroundColor: NSColor(palette.composerTint)
            ])
        }
        if editor.undoScope != undoScope || editor.string != text {
            editor.undoScope = undoScope
            editor.breakUndoCoalescing()
            editor.undoManager?.removeAllActions()
        }
        if editor.string != text {
            editor.string = text
        }
        editor.updatePlaceholderVisibility()
        if isEnabled, context.coordinator.focusRequest != focusRequest {
            context.coordinator.focusRequest = focusRequest
            editor.requestFocus()
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > Self.caretInset * 2 else { return nil }
        if singleLine { return CGSize(width: width, height: 17) }
        // A trailing newline adds an empty line. Include it in the measurement.
        let measuredText = text.hasSuffix("\n") ? text + " " : text
        let bounds = (measuredText as NSString).boundingRect(
            with: CGSize(width: width - Self.caretInset * 2, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font]
        )
        let editor = nsView.documentView as? NSTextView
        let lineHeight = editor?.layoutManager?.defaultLineHeight(for: font) ?? fontSize + 3
        return CGSize(width: width,
                      height: min(max(ceil(bounds.height) + 2, TaskTextField.minimumMultilineHeight),
                                  ceil(lineHeight) * 4 + 2))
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

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let editor = notification.object as? TaskEditor,
                  editor.window?.firstResponder === editor else { return }
            editor.indentation?.selection.wrappedValue = editor.selectedRange()
        }
    }
}

private final class TaskEditor: NSTextView {
    private let textUndoManager = UndoManager()
    override var undoManager: UndoManager? { textUndoManager }
    var undoScope: Int64?
    var autofocus = false
    var singleLine = false
    var submit: (() -> Void)?
    var onEscape: (() -> Void)?
    var onTab: (() -> Void)?
    var onBacktab: (() -> Void)?
    var indentation: TaskEditorIndentation?
    var placeholder: NSAttributedString? {
        didSet {
            if showsPlaceholder, oldValue != placeholder { needsDisplay = true }
        }
    }
    private var showsPlaceholder = false

    func updatePlaceholderVisibility() {
        let visible = placeholder != nil && string.isEmpty
        guard showsPlaceholder != visible else { return }
        showsPlaceholder = visible
        needsDisplay = true
    }

    override func didChangeText() {
        updatePlaceholderVisibility()
        super.didChangeText()
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard showsPlaceholder, let placeholder, let textContainer else { return }
        // Use the editor's font and text origin so focus does not move the prompt.
        let rect = NSRect(origin: textContainerOrigin,
                          size: NSSize(width: textContainer.containerSize.width, height: bounds.height))
        placeholder.draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading])
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if autofocus { requestFocus() }
    }

    func requestFocus() {
        Task { @MainActor [weak self] in
            guard let self, isEditable, window?.isKeyWindow == true else { return }
            let selection = indentation?.selection.wrappedValue
            guard window?.makeFirstResponder(self) == true else { return }
            if let selection {
                // Moving between task groups recreates the editor. Restore its UTF-16 range.
                let length = string.utf16.count
                let location = min(selection.location, length)
                let range = NSRange(location: location, length: min(selection.length, length - location))
                setSelectedRange(range)
                scrollRangeToVisible(range)
            } else if singleLine {
                moveToEndOfDocument(nil)
            }
        }
    }

    override func insertTab(_ sender: Any?) {
        if let onTab {
            onTab()
        } else if let indentation {
            indentation.selection.wrappedValue = selectedRange()
            indentation.change(.indent)
        } else {
            window?.selectKeyView(following: self)
        }
    }

    override func insertBacktab(_ sender: Any?) {
        if let onBacktab {
            onBacktab()
        } else if let indentation {
            indentation.selection.wrappedValue = selectedRange()
            indentation.change(.unindent)
        } else {
            window?.selectKeyView(preceding: self)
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
        if !hasMarkedText(), event.charactersIgnoringModifiers == "\u{1b}" {
            window?.makeFirstResponder(nil)
            onEscape?()
            return
        }
        super.keyDown(with: event)
    }
}
