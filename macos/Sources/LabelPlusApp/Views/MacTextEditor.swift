import AppKit
import QuartzCore
import SwiftUI

/// Color bundle for rounded-rectangle search highlights inside `MacTextEditor`.
struct MacTextEditorSearchHighlightColors: Equatable {
    let bounceFill: NSColor
    let bounceStroke: NSColor
    let bounceText: NSColor
    let activeFill: NSColor
    let activeStroke: NSColor
    let secondaryFill: NSColor

    static let fallback = MacTextEditorSearchHighlightColors(
        bounceFill: NSColor(srgbRed: 1.0, green: 0.87, blue: 0.14, alpha: 0.98),
        bounceStroke: NSColor(srgbRed: 0.86, green: 0.58, blue: 0.0, alpha: 0.78),
        bounceText: NSColor(srgbRed: 0.11, green: 0.09, blue: 0.03, alpha: 1.0),
        activeFill: NSColor(srgbRed: 1.0, green: 0.78, blue: 0.10, alpha: 0.54),
        activeStroke: NSColor(srgbRed: 0.85, green: 0.52, blue: 0.0, alpha: 0.90),
        secondaryFill: NSColor(srgbRed: 1.0, green: 0.82, blue: 0.16, alpha: 0.28)
    )
}

/// Custom rounded-rectangle bounce pill shown momentarily when jumping to a search match,
/// replacing AppKit's legacy `showFindIndicator(for:)` with a crisp macOS-native rounded bubble.
private final class RoundedFindBouncePillView: NSView {
    private let matchedText: String
    private let textFont: NSFont
    private let fillColor: NSColor
    private let strokeColor: NSColor
    private let textColor: NSColor
    private let cornerRadius: CGFloat

    override var isFlipped: Bool { true }

    init(
        frame: NSRect,
        matchedText: String,
        font: NSFont,
        fillColor: NSColor,
        strokeColor: NSColor,
        textColor: NSColor,
        cornerRadius: CGFloat = 5.5
    ) {
        self.matchedText = matchedText
        self.textFont = font
        self.fillColor = fillColor
        self.strokeColor = strokeColor
        self.textColor = textColor
        self.cornerRadius = cornerRadius
        super.init(frame: frame)
        self.wantsLayer = true
        self.layer?.masksToBounds = false
        self.layer?.shadowColor = NSColor.black.withAlphaComponent(0.28).cgColor
        self.layer?.shadowOpacity = 1.0
        self.layer?.shadowRadius = 4.0
        self.layer?.shadowOffset = CGSize(width: 0, height: -1.5)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        let insetRect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let radius = min(cornerRadius, insetRect.height * 0.45)
        let path = NSBezierPath(roundedRect: insetRect, xRadius: radius, yRadius: radius)
        fillColor.setFill()
        path.fill()
        strokeColor.setStroke()
        path.lineWidth = 1.0
        path.stroke()

        let attrs: [NSAttributedString.Key: Any] = [
            .font: textFont,
            .foregroundColor: textColor,
        ]
        let attrStr = NSAttributedString(string: matchedText, attributes: attrs)
        let textSize = attrStr.size()
        let drawPoint = NSPoint(
            x: max((bounds.width - textSize.width) * 0.5, 2),
            y: max((bounds.height - textSize.height) * 0.5, 0)
        )
        attrStr.draw(at: drawPoint)
    }
}

/// Custom `NSTextView` supporting context-menu Quick Input phrases, `⌘ + Scroll` font scaling,
/// vivid persistent rounded-rect search highlights, and a rounded-rect jump bounce indicator.
private final class LabelPlusNSTextView: NSTextView {
    var quickInputPhrases: [String] = []
    var onAdjustFontSize: ((Double) -> Void)?

    var searchHighlightRanges: [NSRange] = []
    var activeSearchHighlightRange: NSRange? = nil
    var searchHighlightColors: MacTextEditorSearchHighlightColors = .fallback
    var reduceMotion: Bool = false

    private var activeBouncePills: [NSView] = []
    private var bounceGeneration: Int = 0

    override func scrollWheel(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .control])
        if !flags.isEmpty, abs(event.scrollingDeltaY) > 0.01 {
            let delta = event.scrollingDeltaY > 0 ? 1.0 : -1.0
            onAdjustFontSize?(delta)
            return
        }
        super.scrollWheel(with: event)
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        drawPersistentSearchHighlights(in: rect)
    }

    private func drawPersistentSearchHighlights(in dirtyRect: NSRect) {
        guard !searchHighlightRanges.isEmpty || activeSearchHighlightRange != nil else { return }

        let isFocused = (window?.firstResponder === self)
        let currentSelection = selectedRange()

        // 1. Draw secondary matches first
        for range in searchHighlightRanges {
            if let active = activeSearchHighlightRange, range == active {
                continue
            }
            for fragRect in enclosingRects(for: range) {
                guard fragRect.intersects(dirtyRect.insetBy(dx: -4, dy: -4)) else { continue }
                let padded = fragRect.insetBy(dx: -1.5, dy: -0.5)
                let radius = min(4.5, padded.height * 0.28)
                let path = NSBezierPath(roundedRect: padded, xRadius: radius, yRadius: radius)
                searchHighlightColors.secondaryFill.setFill()
                path.fill()
            }
        }

        // 2. Draw active persistent match on top with vivid fill + crisp border
        if let activeRange = activeSearchHighlightRange {
            for fragRect in enclosingRects(for: activeRange) {
                guard fragRect.intersects(dirtyRect.insetBy(dx: -6, dy: -6)) else { continue }

                // Erase unfocused sharp-cornered AppKit selection box underneath so zero corner bleed shows
                if !isFocused && currentSelection == activeRange {
                    backgroundColor.setFill()
                    fragRect.fill()
                }

                let padded = fragRect.insetBy(dx: -2.0, dy: -1.0)
                let radius = min(4.5, padded.height * 0.28)
                let path = NSBezierPath(roundedRect: padded, xRadius: radius, yRadius: radius)
                searchHighlightColors.activeFill.setFill()
                path.fill()
                searchHighlightColors.activeStroke.setStroke()
                path.lineWidth = 1.0
                path.stroke()
            }
        }
    }

    func showRoundedFindIndicator(for utf16Range: NSRange) {
        clearBouncePills()
        guard utf16Range.length > 0,
              let layoutManager = self.layoutManager,
              let textContainer = self.textContainer else {
            return
        }

        layoutManager.ensureLayout(for: textContainer)
        let segments = lineSegments(for: utf16Range)
        guard !segments.isEmpty else { return }

        bounceGeneration &+= 1
        let generation = bounceGeneration
        let activeFont = self.font ?? NSFont.systemFont(ofSize: 16)

        for seg in segments {
            let pillFrame = seg.rect.insetBy(dx: -4.0, dy: -2.0)
            let pill = RoundedFindBouncePillView(
                frame: pillFrame,
                matchedText: seg.text,
                font: activeFont,
                fillColor: searchHighlightColors.bounceFill,
                strokeColor: searchHighlightColors.bounceStroke,
                textColor: searchHighlightColors.bounceText,
                cornerRadius: 5.5
            )
            addSubview(pill)
            activeBouncePills.append(pill)

            if let layer = pill.layer {
                // Anchor around center so scale animation pops evenly in all directions
                let center = CGPoint(x: pillFrame.midX, y: pillFrame.midY)
                layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
                layer.position = center

                if !reduceMotion {
                    let bounce = CAKeyframeAnimation(keyPath: "transform.scale")
                    bounce.values = [0.96, 1.16, 1.0]
                    bounce.keyTimes = [0.0, 0.44, 1.0]
                    bounce.duration = 0.28
                    bounce.timingFunctions = [
                        CAMediaTimingFunction(name: .easeOut),
                        CAMediaTimingFunction(name: .easeInEaseOut),
                    ]
                    layer.add(bounce, forKey: "findBounceScale")
                }
            }
        }

        let holdDelay: TimeInterval = reduceMotion ? 0.34 : 0.42
        DispatchQueue.main.asyncAfter(deadline: .now() + holdDelay) { [weak self] in
            guard let self, self.bounceGeneration == generation else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = self.reduceMotion ? 0.14 : 0.24
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                for pill in self.activeBouncePills {
                    pill.animator().alphaValue = 0.0
                }
            }, completionHandler: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, self.bounceGeneration == generation else { return }
                    self.clearBouncePills()
                }
            })
        }
    }

    func clearBouncePills() {
        bounceGeneration &+= 1
        for pill in activeBouncePills {
            pill.layer?.removeAllAnimations()
            pill.removeFromSuperview()
        }
        activeBouncePills.removeAll()
    }

    private func enclosingRects(for utf16Range: NSRange) -> [NSRect] {
        guard utf16Range.length > 0,
              let layoutManager = self.layoutManager,
              let textContainer = self.textContainer else {
            return []
        }
        let textLen = (self.string as NSString).length
        guard utf16Range.location >= 0,
              utf16Range.location + utf16Range.length <= textLen else {
            return []
        }
        let glyphRange = layoutManager.glyphRange(forCharacterRange: utf16Range, actualCharacterRange: nil)
        guard glyphRange.length > 0 else { return [] }

        let origin = self.textContainerOrigin
        var rects: [NSRect] = []
        layoutManager.enumerateEnclosingRects(
            forGlyphRange: glyphRange,
            withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
            in: textContainer
        ) { enclosingRect, _ in
            var r = enclosingRect
            r.origin.x += origin.x
            r.origin.y += origin.y
            if r.width > 0, r.height > 0 {
                rects.append(r)
            }
        }
        return rects
    }

    private func lineSegments(for utf16Range: NSRange) -> [(rect: NSRect, text: String)] {
        guard utf16Range.length > 0,
              let layoutManager = self.layoutManager,
              let textContainer = self.textContainer else {
            return []
        }
        let nsText = self.string as NSString
        guard utf16Range.location >= 0,
              utf16Range.location + utf16Range.length <= nsText.length else {
            return []
        }
        let totalGlyphRange = layoutManager.glyphRange(forCharacterRange: utf16Range, actualCharacterRange: nil)
        guard totalGlyphRange.length > 0 else { return [] }

        let origin = self.textContainerOrigin
        var segments: [(rect: NSRect, text: String)] = []
        var cursor = totalGlyphRange.location
        let endGlyph = NSMaxRange(totalGlyphRange)

        while cursor < endGlyph {
            var lineGlyphRange = NSRange(location: 0, length: 0)
            _ = layoutManager.lineFragmentRect(forGlyphAt: cursor, effectiveRange: &lineGlyphRange)
            let clippedLoc = max(cursor, lineGlyphRange.location)
            let clippedEnd = min(endGlyph, NSMaxRange(lineGlyphRange))
            guard clippedEnd > clippedLoc else {
                cursor += 1
                continue
            }
            let segGlyphRange = NSRange(location: clippedLoc, length: clippedEnd - clippedLoc)
            var rect = layoutManager.boundingRect(forGlyphRange: segGlyphRange, in: textContainer)
            rect.origin.x += origin.x
            rect.origin.y += origin.y

            let segCharRange = layoutManager.characterRange(forGlyphRange: segGlyphRange, actualGlyphRange: nil)
            let clampedChar = NSIntersectionRange(segCharRange, utf16Range)
            let segText = clampedChar.length > 0 ? nsText.substring(with: clampedChar) : ""
            if rect.width > 0, rect.height > 0, !segText.isEmpty {
                segments.append((rect: rect, text: segText))
            }
            cursor = clippedEnd
        }
        return segments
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
    var forceSyncTrigger: Int = 0
    var selectionRequest: EditorSelectionRequest? = nil
    var searchHighlightRanges: [NSRange] = []
    var activeSearchHighlightRange: NSRange? = nil
    var searchHighlightColors: MacTextEditorSearchHighlightColors = .fallback
    var reduceMotion: Bool = false
    var fontSize: Double = 16.0
    var backgroundColor: NSColor? = nil
    var textColor: NSColor? = nil
    var textInset: NSSize = NSSize(width: 10, height: 10)
    var lineSpacing: CGFloat = 3.0
    var ligatureRules: [LigatureRuleItem] = []
    var quickInputPhrases: [String] = []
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
        textView.quickInputPhrases = quickInputPhrases
        textView.onAdjustFontSize = onAdjustFontSize
        textView.searchHighlightRanges = searchHighlightRanges
        textView.activeSearchHighlightRange = activeSearchHighlightRange
        textView.searchHighlightColors = searchHighlightColors
        textView.reduceMotion = reduceMotion
        textView.string = text
        context.coordinator.lastObservedLength = (text as NSString).length

        if let req = selectionRequest, req.targetID == targetID {
            context.coordinator.lastSelectionToken = req.token
            let clamped = Self.clampedRange(req.range, maxLength: context.coordinator.lastObservedLength)
            textView.setSelectedRange(clamped)
            DispatchQueue.main.async {
                textView.scrollRangeToVisible(clamped)
                textView.setNeedsDisplay(textView.visibleRect)
                textView.showRoundedFindIndicator(for: clamped)
            }
        }

        scrollView.documentView = textView

        // Honor a pending focus request on initial mount (e.g. entering Focus mode or returning
        // from a completion/deleted ghost card when `focusTrigger` was already incremented before mount).
        if isEditable && focusTrigger > 0 {
            DispatchQueue.main.async {
                if textView.window?.firstResponder !== textView {
                    textView.window?.makeFirstResponder(textView)
                }
            }
        }
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = nsView.documentView as? LabelPlusNSTextView else { return }
        textView.isEditable = isEditable
        textView.quickInputPhrases = quickInputPhrases
        textView.onAdjustFontSize = onAdjustFontSize
        textView.reduceMotion = reduceMotion

        let highlightsChanged =
            textView.searchHighlightRanges != searchHighlightRanges
            || textView.activeSearchHighlightRange != activeSearchHighlightRange
            || textView.searchHighlightColors != searchHighlightColors
        if highlightsChanged {
            textView.searchHighlightRanges = searchHighlightRanges
            textView.activeSearchHighlightRange = activeSearchHighlightRange
            textView.searchHighlightColors = searchHighlightColors
            textView.setNeedsDisplay(textView.visibleRect)
        }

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
            textView.clearBouncePills()
        }

        if context.coordinator.lastFocusTrigger != focusTrigger {
            context.coordinator.lastFocusTrigger = focusTrigger
            if isEditable {
                DispatchQueue.main.async {
                    textView.window?.makeFirstResponder(textView)
                }
            }
        }

        let forceSync = context.coordinator.lastForceSyncTrigger != forceSyncTrigger
        if forceSync {
            context.coordinator.lastForceSyncTrigger = forceSyncTrigger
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
                textView.setNeedsDisplay(textView.visibleRect)
                DispatchQueue.main.async {
                    textView.showRoundedFindIndicator(for: clamped)
                }
            } else {
                textView.setSelectedRange(NSRange(location: endLoc, length: 0))
            }
            return
        }

        // Discard active IME marked text when an explicit model override (Undo/Redo/Revert) fires,
        // preventing stale IME composition buffers from overwriting restored model text.
        if forceSync && textView.hasMarkedText() {
            context.coordinator.isProgrammaticUpdate = true
            textView.inputContext?.discardMarkedText()
            textView.unmarkText()
            context.coordinator.isProgrammaticUpdate = false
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
            textView.setNeedsDisplay(textView.visibleRect)
            DispatchQueue.main.async {
                textView.showRoundedFindIndicator(for: clamped)
            }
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
        var lastForceSyncTrigger: Int
        var lastSelectionToken: Int?
        var lastObservedLength: Int = 0
        var isProgrammaticUpdate: Bool = false

        init(_ parent: MacTextEditor) {
            self.parent = parent
            self.lastTargetID = parent.targetID
            self.lastFocusTrigger = parent.focusTrigger
            self.lastForceSyncTrigger = parent.forceSyncTrigger
            self.lastSelectionToken = nil
            self.lastObservedLength = (parent.text as NSString).length
        }

        func textDidChange(_ notification: Notification) {
            guard !isProgrammaticUpdate,
                  let textView = notification.object as? NSTextView else { return }
            if let lpTextView = textView as? LabelPlusNSTextView {
                lpTextView.clearBouncePills()
            }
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
