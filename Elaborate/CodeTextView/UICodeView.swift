//
//  codeview+ios.swift
//  CodeView
//
//  Created by Brandon Roehl on 1/3/25.
//

#if os(iOS)
import SwiftUI
import UIKit

/// Line number gutter that lives inside the text view and scrolls with it
final class CodeGutterView: UIView {
    weak var coordinator: CVCoordinator?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ rect: CGRect) {
        GutterRenderer.backgroundColor.setFill()
        UIRectFillUsingBlendMode(rect.intersection(bounds), .normal)
        drawNumbers(in: rect)
    }
}

final class CodeUITextView: UITextView, CodeTextSurface {
    let gutter = CodeGutterView()

    var gutterWidth: CGFloat = 0 {
        didSet {
            guard oldValue != gutterWidth else { return }
            updateInsets(footerHeight: footerHeight)
            setNeedsLayout()
        }
    }

    var footer: ResultHost? {
        didSet { installFooter(replacing: oldValue) }
    }

    private var footerHeight: CGFloat = 0

    var containerOrigin: CGPoint {
        CGPoint(x: textContainerInset.left, y: textContainerInset.top)
    }

    func updateAttachmentCaret() {
        setNeedsLayout()
    }

    override func caretRect(for position: UITextPosition) -> CGRect {
        let defaultRect = super.caretRect(for: position)
        guard markedTextRange == nil else { return defaultRect }
        let offset = self.offset(from: beginningOfDocument, to: position)
        return gutter.coordinator?.attachmentCaretRect(at: offset, width: defaultRect.width) ?? defaultRect
    }

    private func updateInsets(footerHeight: CGFloat) {
        self.footerHeight = footerHeight
        let insets = UIEdgeInsets(top: 0, left: gutterWidth + GutterRenderer.textGap, bottom: footerHeight, right: 0)
        if textContainerInset != insets {
            textContainerInset = insets
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if gutter.superview == nil {
            addSubview(gutter)
        }
        let height = layoutFooter()
        if height != footerHeight { updateInsets(footerHeight: height) }
        layoutGutter(in: bounds)
    }
}

extension CodeTextView: UIViewRepresentable {
    public typealias Coordinator = CVCoordinator

    public func makeUIView(context: Context) -> UITextView {
        // UIKit's textViewUsingTextLayoutManager: factory can return a base
        // UITextView. The designated initializer preserves our subclass.
        let textView = CodeUITextView(frame: .zero, textContainer: nil)
        textView.textContainerInset = .zero
        textView.autocapitalizationType = .none
        textView.autocorrectionType = .no
        textView.smartQuotesType = .no
        textView.smartDashesType = .no
        textView.backgroundColor = .clear
        textView.keyboardType = .numbersAndPunctuation
        textView.keyboardDismissMode = .interactive
        textView.font = OSMonoFont
        textView.delegate = context.coordinator

        context.coordinator.attach(textView)
        context.coordinator.update(self)
        return textView
    }

    public func updateUIView(_ textView: UITextView, context: Context) {
        context.coordinator.update(self)
    }
}

extension CVCoordinator: UITextViewDelegate {
    public func textViewDidChange(_ textView: UITextView) {
        self.textDidChangeByUser()
    }

    public func textViewDidChangeSelection(_ textView: UITextView) {
        self.surface?.updateAttachmentCaret()
    }
}
#endif
