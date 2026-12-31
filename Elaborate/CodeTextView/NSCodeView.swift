//
//  NSCodeView.swift
//  CodeView
//
//  Created by Brandon Roehl on 1/3/25.
//

#if os(macOS)
import SwiftUI
import AppKit

/// Line number gutter that lives inside the text view and scrolls with it
final class CodeGutterView: NSView {
    weak var coordinator: CVCoordinator?

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        // Stay inside the gutter and blend, NSRect.fill() defaults to .copy
        // which replaces what is underneath instead of tinting it
        let area = dirtyRect.intersection(bounds)
        guard !area.isEmpty else { return }
        GutterRenderer.backgroundColor.setFill()
        area.fill(using: .sourceOver)
        drawNumbers(in: dirtyRect)
    }
}

final class CodeNSTextView: NSTextView, CodeTextSurface {
    let gutter = CodeGutterView()
    private weak var observedClipView: NSClipView?
    private var hidingNativeCaret = false
    private lazy var attachmentCaret: NSTextInsertionIndicator = {
        let indicator = NSTextInsertionIndicator(frame: .zero)
        indicator.displayMode = .hidden
        indicator.effectsViewInserter = { [weak self] view in
            self?.addSubview(view)
        }
        self.addSubview(indicator)
        return indicator
    }()

    var gutterWidth: CGFloat = 0 {
        didSet {
            guard oldValue != gutterWidth else { return }
            updateContainerSize()
            needsLayout = true
            needsDisplay = true
        }
    }

    var footer: ResultHost? {
        didSet { installFooter(replacing: oldValue) }
    }

    var containerOrigin: CGPoint { textContainerOrigin }

    // The container is shifted right to make room for the gutter
    override var textContainerOrigin: NSPoint {
        NSPoint(x: gutterWidth + GutterRenderer.textGap, y: 0)
    }

    private var resultAttachmentCaretRect: CGRect? {
        guard
            !hasMarkedText(),
            selectedRanges.count == 1,
            let range = selectedRanges.first?.rangeValue,
            range.length == 0
        else { return nil }
        return gutter.coordinator?.attachmentCaretRect(at: range.location, width: 2)
    }

    private func updateNativeInsertionIndicators(in view: NSView, hidden: Bool) {
        for subview in view.subviews {
            if let indicator = subview as? NSTextInsertionIndicator, indicator !== attachmentCaret {
                indicator.displayMode = hidden || !super.shouldDrawInsertionPoint ? .hidden : .automatic
            } else {
                updateNativeInsertionIndicators(in: subview, hidden: hidden)
            }
        }
    }

    func updateAttachmentCaret() {
        let rect = resultAttachmentCaretRect
        // Let AppKit manage its indicators during ordinary typing.
        guard rect != nil || hidingNativeCaret else { return }
        hidingNativeCaret = rect != nil
        updateNativeInsertionIndicators(in: self, hidden: hidingNativeCaret)
        guard let rect, super.shouldDrawInsertionPoint else {
            attachmentCaret.displayMode = .hidden
            return
        }
        attachmentCaret.frame = rect
        attachmentCaret.color = insertionPointColor
        attachmentCaret.displayMode = .automatic
        if subviews.last !== attachmentCaret {
            addSubview(attachmentCaret, positioned: .above, relativeTo: nil)
        }
    }

    override func updateInsertionPointStateAndRestartTimer(_ restart: Bool) {
        super.updateInsertionPointStateAndRestartTimer(restart)
        updateAttachmentCaret()
    }

    private func updateContainerSize() {
        guard let container = textContainer else { return }
        let width = max(bounds.width - gutterWidth - GutterRenderer.textGap, 0)
        if container.size.width != width {
            container.size = NSSize(width: width, height: .greatestFiniteMagnitude)
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateContainerSize()
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        if gutter.superview == nil {
            gutter.wantsLayer = true
            gutter.layer?.masksToBounds = true
            addSubview(gutter)
        }
        let clip = enclosingScrollView?.contentView
        if clip !== observedClipView {
            if let observedClipView {
                NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: observedClipView)
            }
            observedClipView = clip
            guard let clip else { return }
            clip.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: clip)
        }
    }

    @objc private func scrolled(_ notification: Notification) {
        layoutGutter(in: visibleRect)
    }

    override func layout() {
        super.layout()
        // AppKit applies the inset at both ends.
        let inset = NSSize(width: 0, height: layoutFooter() / 2)
        if textContainerInset != inset { textContainerInset = inset }
        layoutGutter(in: visibleRect)
        updateAttachmentCaret()
    }
}

extension CodeTextView: NSViewRepresentable {
    public typealias Coordinator = CVCoordinator

    @MainActor public func makeNSView(context: Context) -> NSScrollView {
        let textView = CodeNSTextView(usingTextLayoutManager: true)
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.infinity, height: CGFloat.infinity)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = false
        textView.backgroundColor = .clear
        textView.drawsBackground = false
        textView.textContainerInset = .zero
        textView.isRichText = false
        textView.allowsUndo = true
        textView.font = OSMonoFont
        // This is code, don't be clever with the input
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.delegate = context.coordinator

        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.documentView = textView

        context.coordinator.attach(textView)
        context.coordinator.update(self)
        return scrollView
    }

    @MainActor public func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.update(self)
    }
}

extension CVCoordinator: NSTextViewDelegate {
    public func textDidChange(_ notification: Notification) {
        self.textDidChangeByUser()
    }

    public func textViewDidChangeSelection(_ notification: Notification) {
        self.surface?.updateAttachmentCaret()
    }
}
#endif
