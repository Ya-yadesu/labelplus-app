import AppKit
import SwiftUI

/// AppKit NSTextView wrapper for reliable CJK IME composition on macOS.
struct MacTextEditor: NSViewRepresentable {
    @Binding var text: String
    var isEditable: Bool = true
    var focusTrigger: Int = 0
    var onCommit: ((String) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true

        if let textView = scrollView.documentView as? NSTextView {
            textView.delegate = context.coordinator
            textView.isRichText = false
            textView.isEditable = isEditable
            textView.isAutomaticQuoteSubstitutionEnabled = false
            textView.isAutomaticDashSubstitutionEnabled = false
            textView.font = NSFont.systemFont(ofSize: 15)
            textView.textContainerInset = NSSize(width: 8, height: 8)
            textView.allowsUndo = false // Undo/Redo is managed centrally by labelplus-engine
            textView.string = text
        }
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = nsView.documentView as? NSTextView else { return }
        textView.isEditable = isEditable

        if context.coordinator.lastFocusTrigger != focusTrigger {
            context.coordinator.lastFocusTrigger = focusTrigger
            if isEditable {
                DispatchQueue.main.async {
                    textView.window?.makeFirstResponder(textView)
                }
            }
        }

        // Never overwrite while an active IME marked-text composition is in progress.
        if textView.hasMarkedText() {
            return
        }
        if textView.string != text {
            let selected = textView.selectedRanges
            textView.string = text
            textView.selectedRanges = selected
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MacTextEditor
        var lastFocusTrigger: Int

        init(_ parent: MacTextEditor) {
            self.parent = parent
            self.lastFocusTrigger = parent.focusTrigger
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            if textView.hasMarkedText() {
                return
            }
            let newValue = textView.string
            if parent.text != newValue {
                parent.text = newValue
                parent.onCommit?(newValue)
            }
        }
    }
}
