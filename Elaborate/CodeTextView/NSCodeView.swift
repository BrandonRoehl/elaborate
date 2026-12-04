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
        guard let coordinator else { return }
        let visible = CGRect(x: 0, y: frame.minY + dirtyRect.minY, width: bounds.width, height: dirtyRect.height)
        GutterRenderer.draw(coordinator.gutterLines(in: visible), originY: frame.minY, width: bounds.width)
    }
}

final class CodeNSTextView: NSTextView, CodeTextSurface {
    let gutter = CodeGutterView()
    private var observedClipView: NSClipView?

    /// Drawn instead of TextKit's indicator next to result attachments
    private lazy var attachmentCaret: NSTextInsertionIndicator = {
        let indicator = NSTextInsertionIndicator(frame: .zero)
        indicator.displayMode = .hidden
        indicator.effectsViewInserter = { [weak self] view in
            self?.addSubview(view)
        }
        addSubview(indicator)
        return indicator
    }()
    private var isNativeCaretSuppressed = false

    var gutterWidth: CGFloat = 0 {
        didSet {
            guard oldValue != gutterWidth else { return }
            updateContainerSize()
            needsLayout = true
            needsDisplay = true
        }
    }

    var footer: ResultHost? {
        didSet {
            guard oldValue !== footer else { return }
            oldValue?.view.removeFromSuperview()
            if let footer {
                addSubview(footer.view)
            }
            needsLayout = true
        }
    }

    var containerOrigin: CGPoint { textContainerOrigin }

    // The container is shifted right to make room for the gutter
    override var textContainerOrigin: NSPoint {
        NSPoint(x: gutterWidth + GutterRenderer.textGap, y: 0)
    }

    func refreshGutter() {
        gutter.needsDisplay = true
    }

    // MARK: Caret next to result attachments

    private var attachmentCaretRect: CGRect? {
        guard
            !hasMarkedText(),
            selectedRanges.count == 1,
            let range = selectedRanges.first?.rangeValue,
            range.length == 0
        else { return nil }
        return gutter.coordinator?.attachmentCaretRect(at: range.location, width: 2)
    }

    /// TextKit keeps its own indicator views, find them without descending
    /// into the hosted result views
    private func nativeCarets(in view: NSView) -> [NSTextInsertionIndicator] {
        var found: [NSTextInsertionIndicator] = []
        for subview in view.subviews where subview !== attachmentCaret && subview !== gutter {
            if let indicator = subview as? NSTextInsertionIndicator {
                found.append(indicator)
            } else if !String(describing: type(of: subview)).hasPrefix("NSHostingView") {
                found += nativeCarets(in: subview)
            }
        }
        return found
    }

    func updateAttachmentCaret() {
        let shouldDraw = window?.firstResponder === self && isEditable
        if let rect = attachmentCaretRect, shouldDraw {
            for indicator in nativeCarets(in: self) {
                indicator.displayMode = .hidden
            }
            isNativeCaretSuppressed = true
            if attachmentCaret.frame != rect {
                attachmentCaret.frame = rect
            }
            attachmentCaret.color = insertionPointColor
            attachmentCaret.displayMode = .automatic
            if subviews.last !== attachmentCaret {
                addSubview(attachmentCaret, positioned: .above, relativeTo: nil)
            }
        } else {
            attachmentCaret.displayMode = .hidden
            if isNativeCaretSuppressed {
                isNativeCaretSuppressed = false
                for indicator in nativeCarets(in: self) {
                    indicator.displayMode = shouldDraw ? .automatic : .hidden
                }
            }
        }
    }

    override func updateInsertionPointStateAndRestartTimer(_ restartFlag: Bool) {
        super.updateInsertionPointStateAndRestartTimer(restartFlag)
        updateAttachmentCaret()
    }

    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        updateAttachmentCaret()
        return result
    }

    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        updateAttachmentCaret()
        return result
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
        if let clip = enclosingScrollView?.contentView, clip !== observedClipView {
            if let observedClipView {
                NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: observedClipView)
            }
            observedClipView = clip
            clip.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: clip)
        }
    }

    @objc private func scrolled(_ notification: Notification) {
        layoutGutter()
    }

    private func layoutGutter() {
        let visible = visibleRect
        let frame = CGRect(x: 0, y: visible.minY, width: gutterWidth, height: visible.height)
        if gutter.frame != frame {
            gutter.frame = frame
        }
        gutter.needsDisplay = true
    }

    override func layout() {
        super.layout()
        // The footer takes the room under the text, the inset is applied to
        // both ends of the view so it is split in half
        if let footer, let layout = textLayoutManager {
            let width = textContainer?.size.width ?? 0
            let height = footer.size(fitting: width).height
            let inset = NSSize(width: 0, height: height / 2)
            if textContainerInset != inset {
                textContainerInset = inset
            }
            let used = layout.usageBoundsForTextContainer
            footer.view.frame = CGRect(x: gutterWidth + GutterRenderer.textGap, y: used.maxY, width: width, height: height)
        } else if textContainerInset != .zero {
            textContainerInset = .zero
        }
        layoutGutter()
        updateAttachmentCaret()
    }
}

extension CodeTextView: NSViewRepresentable {
    public typealias Coordinator = CVCoordinator

    @MainActor public func makeNSView(context: Context) -> NSScrollView {
        let textView = CodeNSTextView(usingTextLayoutManager: true)
        textView.gutter.coordinator = context.coordinator
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.infinity, height: CGFloat.infinity)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.lineFragmentPadding = 0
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
        context.coordinator.linesDidChange()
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
        // TextKit repositions its own indicator after this notification, so
        // reapply once it has settled
        DispatchQueue.main.async { [weak self] in
            self?.surface?.updateAttachmentCaret()
        }
    }
}
#endif
