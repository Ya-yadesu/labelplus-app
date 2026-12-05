import AppKit
import SwiftUI

/// Custom `NSTextView` supporting context-menu Quick Input phrases and `⌘ + Scroll` font scaling.
private final class LabelPlusNSTextView: NSTextView {
    var quickInputPhrases: [String] = []
    var onAdjustFontSize: ((Double) -> Void)?

    override func scrollWheel(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .control])
        if !flags.isEmpty, abs(event.scrollingDeltaY) > 0.01 {
            let delta = event.scrollingDeltaY > 0 ? 1.0 : -1.0
            onAdjustFontSize?(delta)
            return
        }
        super.scrollWheel(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let baseMenu = super.menu(for: event) ?? NSMenu()
        let validPhrases = quickInputPhrases.filter { !$0.isEmpty }
        guard isEditable, !validPhrases.isEmpty else {
            return baseMenu
        }

        let quickMenu = NSMenu(title: "快捷输入")
        for phrase in validPhrases {
            let item = NSMenuItem(
                title: phrase,
                action: #selector(handleQuickInputItem(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = phrase
            quickMenu.addItem(item)
        }

        let containerItem = NSMenuItem(title: "快捷输入", action: nil, keyEquivalent: "")
        containerItem.submenu = quickMenu

        baseMenu.insertItem(NSMenuItem.separator(), at: 0)
        baseMenu.insertItem(containerItem, at: 0)
        return baseMenu
    }

    @objc private func handleQuickInputItem(_ sender: NSMenuItem) {
        guard isEditable, let phrase = sender.representedObject as? String else { return }
        if hasMarkedText() {
            inputContext?.discardMarkedText()
            unmarkText()
        }
        insertText(phrase, replacementRange: selectedRange())
    }
}

/// Requests `MacTextEditor` to select & scroll to a UTF-16 range inside a specific editor target
/// without forcibly stealing keyboard focus away from the inline Search & Replace bar.
struct EditorSelectionRequest: Equatable {
    let targetID: String
    let range: NSRange
    let token: Int
}

/// AppKit NSTextView wrapper for reliable CJK IME composition, `\trigger` ligatures, and Quick Input on macOS.
struct MacTextEditor: NSViewRepresentable {
    @Binding var text: String
    var targetID: String = ""
    var isEditable: Bool = true
    var focusTrigger: Int = 0
    var selectionRequest: EditorSelectionRequest? = nil
    var fontSize: Double = 16.0
    var backgroundColor: NSColor? = nil
    var textColor: NSColor? = nil
    var textInset: NSSize = NSSize(width: 10, height: 10)
    var lineSpacing: CGFloat = 3.0
    var ligatureRules: [LigatureRuleItem] = []
    var quickInputItems: [QuickInputItem] = []
    var onAdjustFontSize: ((Double) -> Void)?
    var onCommit: ((String) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true

        let contentSize = scrollView.contentSize
        let textView = LabelPlusNSTextView(frame: NSRect(origin: .zero, size: contentSize))
        textView.minSize = NSSize(width: 0, height: contentSize.height)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.containerSize = NSSize(width: contentSize.width, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true

        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.isEditable = isEditable
        textView.isSelectable = true
        textView.allowsUndo = false // Undo/Redo is managed centrally by labelplus-engine
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.font = NSFont.systemFont(ofSize: CGFloat(fontSize))
        textView.textContainerInset = textInset
        let bg = backgroundColor ?? NSColor.textBackgroundColor
        let fg = textColor ?? NSColor.labelColor
        scrollView.backgroundColor = bg
        textView.backgroundColor = bg
        textView.textColor = fg
        textView.insertionPointColor = fg
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = lineSpacing
        textView.defaultParagraphStyle = paragraph
        textView.typingAttributes = [
            .font: NSFont.systemFont(ofSize: CGFloat(fontSize)),
            .foregroundColor: fg,
            .paragraphStyle: paragraph,
        ]
        textView.quickInputPhrases = quickInputItems.map(\.text)
        textView.onAdjustFontSize = onAdjustFontSize
        textView.string = text
        context.coordinator.lastObservedLength = (text as NSString).length

        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = nsView.documentView as? LabelPlusNSTextView else { return }
        textView.isEditable = isEditable
        textView.quickInputPhrases = quickInputItems.map(\.text)
        textView.onAdjustFontSize = onAdjustFontSize

        let desiredBG = backgroundColor ?? NSColor.textBackgroundColor
        if nsView.backgroundColor != desiredBG {
            nsView.backgroundColor = desiredBG
            textView.backgroundColor = desiredBG
        }
        let desiredFG = textColor ?? NSColor.labelColor
        if textView.textColor != desiredFG {
            textView.textColor = desiredFG
            textView.insertionPointColor = desiredFG
        }
        if textView.textContainerInset != textInset {
            textView.textContainerInset = textInset
        }

        let desiredFontSize = CGFloat(fontSize)
        if abs((textView.font?.pointSize ?? 0) - desiredFontSize) > 0.1 {
            textView.font = NSFont.systemFont(ofSize: desiredFontSize)
        }
        let currentSpacing = textView.defaultParagraphStyle?.lineSpacing ?? 0
        if abs(currentSpacing - lineSpacing) > 0.1, !textView.hasMarkedText() {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = lineSpacing
            textView.defaultParagraphStyle = paragraph
            textView.typingAttributes = [
                .font: NSFont.systemFont(ofSize: desiredFontSize),
                .foregroundColor: desiredFG,
                .paragraphStyle: paragraph,
            ]
        }

        let targetChanged = context.coordinator.lastTargetID != targetID
        if targetChanged {
            context.coordinator.lastTargetID = targetID
        }

        if context.coordinator.lastFocusTrigger != focusTrigger {
            context.coordinator.lastFocusTrigger = focusTrigger
            if isEditable {
                DispatchQueue.main.async {
                    textView.window?.makeFirstResponder(textView)
                }
            }
        }

        if targetChanged {
            context.coordinator.isProgrammaticUpdate = true
            defer { context.coordinator.isProgrammaticUpdate = false }

            if textView.hasMarkedText() {
                textView.inputContext?.discardMarkedText()
                textView.unmarkText()
            }
            if textView.string != text {
                textView.string = text
            }
            let endLoc = (text as NSString).length
            context.coordinator.lastObservedLength = endLoc
            if let req = selectionRequest,
               req.targetID == targetID,
               context.coordinator.lastSelectionToken != req.token {
                context.coordinator.lastSelectionToken = req.token
                let clamped = Self.clampedRange(req.range, maxLength: endLoc)
                textView.setSelectedRange(clamped)
                textView.scrollRangeToVisible(clamped)
                textView.showFindIndicator(for: clamped)
            } else {
                textView.setSelectedRange(NSRange(location: endLoc, length: 0))
            }
            return
        }

        // Never overwrite while an active IME marked-text composition is in progress for the same target.
        if textView.hasMarkedText() {
            return
        }
        if textView.string != text {
            context.coordinator.isProgrammaticUpdate = true
            defer { context.coordinator.isProgrammaticUpdate = false }

            let maxLen = (text as NSString).length
            let clampedRanges: [NSValue] = textView.selectedRanges.map { value in
                let range = value.rangeValue
                let loc = min(range.location, maxLen)
                let len = min(range.length, maxLen - loc)
                return NSValue(range: NSRange(location: loc, length: len))
            }
            textView.string = text
            context.coordinator.lastObservedLength = maxLen
            textView.selectedRanges = clampedRanges
        }

        if let req = selectionRequest,
           req.targetID == targetID,
           context.coordinator.lastSelectionToken != req.token {
            context.coordinator.lastSelectionToken = req.token
            let maxLen = (textView.string as NSString).length
            let clamped = Self.clampedRange(req.range, maxLength: maxLen)
            textView.setSelectedRange(clamped)
            textView.scrollRangeToVisible(clamped)
            textView.showFindIndicator(for: clamped)
        }
    }

    private static func clampedRange(_ range: NSRange, maxLength: Int) -> NSRange {
        let loc = max(0, min(range.location, maxLength))
        let len = max(0, min(range.length, maxLength - loc))
        return NSRange(location: loc, length: len)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MacTextEditor
        var lastTargetID: String
        var lastFocusTrigger: Int
        var lastSelectionToken: Int?
        var lastObservedLength: Int = 0
        var isProgrammaticUpdate: Bool = false

        init(_ parent: MacTextEditor) {
            self.parent = parent
            self.lastTargetID = parent.targetID
            self.lastFocusTrigger = parent.focusTrigger
            self.lastSelectionToken = nil
            self.lastObservedLength = (parent.text as NSString).length
        }

        func textDidChange(_ notification: Notification) {
            guard !isProgrammaticUpdate,
                  let textView = notification.object as? NSTextView else { return }
            if textView.hasMarkedText() {
                return
            }

            var currentNSString = textView.string as NSString
            let delta = currentNSString.length - lastObservedLength

            // Apply `\trigger` ligature rules on live character insertion (never on delete/backspace or bulk paste)
            if delta > 0,
               delta <= 4,
               !parent.ligatureRules.isEmpty,
               textView.selectedRange().length == 0 {
                let caret = textView.selectedRange().location
                if let match = LigatureEngine.matchReplacement(
                    in: currentNSString,
                    caretLocation: caret,
                    rules: parent.ligatureRules
                ) {
                    isProgrammaticUpdate = true
                    textView.textStorage?.replaceCharacters(in: match.replaceRange, with: match.replacement)
                    let newCaret = match.replaceRange.location + (match.replacement as NSString).length
                    textView.setSelectedRange(NSRange(location: newCaret, length: 0))
                    isProgrammaticUpdate = false
                    currentNSString = textView.string as NSString
                }
            }

            lastObservedLength = currentNSString.length
            let newValue = currentNSString as String
            if parent.text != newValue {
                parent.text = newValue
                parent.onCommit?(newValue)
            }
        }
    }
}
