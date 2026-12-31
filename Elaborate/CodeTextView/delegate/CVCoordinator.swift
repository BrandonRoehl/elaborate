//
//  CodeViewCoordinator.swift
//  CodeView
//
//  Created by Brandon Roehl on 1/5/25.
//

import Foundation
import SwiftUI
import SwiftTreeSitter
import os

/// Owns the TextKit 2 text view's state: the text binding, the result views
/// and the line bookkeeping used by the gutter and the attachments.
@MainActor
public final class CVCoordinator: NSObject {
    static let logger = Logger(subsystem: "elb", category: "coordinator")

    var text: Binding<String>
    private var results: [Int: ResultGroup] = [:]

    weak var surface: (any CodeTextSurface)?

    /// One persistent hosted view per line that has results
    private var hosts: [Int: ResultHost] = [:]
    private var footerGroups: [Int: ResultGroup] = [:]

    private(set) var lineIndex = LineIndex("")

    let language: LanguageConfiguration?
    private var parser: Parser?
    private var tree: MutableTree?

    init(_ codeView: borrowing CodeTextView) {
        self.text = codeView.text
        self.language = codeView.language
        super.init()
        if let language = self.language {
            let parser = Parser()
            do {
                try parser.setLanguage(language.language)
                self.parser = parser
            } catch {
                Self.logger.error("unsupported language: \(error)")
            }
        }
    }

    // MARK: - Syntax tree

    func didEdit(_ storage: NSTextStorage, range: NSRange, delta: Int) {
        currentText = storage.string
        let edit = lineIndex.applyEdit(in: storage.mutableString, range: range, delta: delta)
        if let parser {
            let previous = tree
            previous?.edit(edit)
            tree = parser.parse(tree: previous, string: currentText)
            // A delimiter can change syntax past the edited paragraph.
            if let previous, let tree {
                for change in tree.changedRanges(from: previous) {
                    let start = Int(change.bytes.lowerBound) / 2
                    let end = Int(change.bytes.upperBound) / 2
                    if start < range.location || end > range.upperBound {
                        storage.edited(.editedAttributes, range: NSRange(start..<end), changeInLength: 0)
                    }
                }
            }
        }
        let shift = Int(edit.newEndPoint.row) - Int(edit.oldEndPoint.row)
        if shift != 0, !results.isEmpty {
            // Existing attachments after the edit moved with their source.
            // Results remain keyed by absolute line, so refresh both locations.
            let first = Int(edit.startPoint.row) + 1
            let moved = hosts.keys.filter { $0 >= first }.map { $0 + shift }
            placeResults(results)
            invalidateResults(on: Set(moved + hosts.keys.filter { $0 >= first }), in: storage)
        }
        if shift != 0 { refreshGutterWidth() }
        surface?.refreshGutter()
    }

    /// The highlight names and ranges (in storage coordinates) that touch `range`
    func highlights(in range: NSRange) -> [NamedRange] {
        guard let parser, let query = self.language?.queries[.highlights] else { return [] }
        if self.tree == nil {
            self.tree = parser.parse(self.currentText)
        }
        guard let tree = self.tree else { return [] }
        let cursor = query.execute(in: tree)
        cursor.setRange(range)
        let provider = self.currentText.predicateTextProvider
        return cursor
            .resolve(with: Predicate.Context(textProvider: provider))
            .highlights()
    }

    // MARK: - Line bookkeeping

    // Reuse the same snapshot for the parser, paragraph queries and binding.
    private var currentText = ""

    var contentStorage: NSTextContentStorage? {
        return self.surface?.textLayoutManager?.textContentManager as? NSTextContentStorage
    }

    var textStorage: NSTextStorage? {
        return self.contentStorage?.textStorage
    }

    // MARK: - Updates

    func attach(_ surface: some CodeTextSurface) {
        self.surface = surface
        surface.gutter.coordinator = self
        surface.textLayoutManager?.textContainer?.lineFragmentPadding = 0
        currentText = textStorage?.string ?? ""
        lineIndex = LineIndex(currentText)
        self.contentStorage?.delegate = self
        self.textStorage?.delegate = self
        refreshGutterWidth()
    }

    func update(_ codeView: borrowing CodeTextView) {
        self.text = codeView.text

        if !self.text.wrappedValue.utf8.elementsEqual(self.currentText.utf8) {
            self.contentStorage?.performEditingTransaction {
                self.textStorage?.setAttributedString(NSAttributedString(string: self.text.wrappedValue))
            }
        }
        self.apply(results: codeView.results)
    }

    /// Called after the user edits the text
    func textDidChangeByUser() {
        let newText = self.currentText
        if !self.text.wrappedValue.utf8.elementsEqual(newText.utf8) {
            self.text.wrappedValue = newText
        }
    }

    /// A caret rectangle for the source-line side of a result attachment.
    /// After the attachment, the native caret already starts the next source line.
    func attachmentCaretRect(at offset: Int, width: CGFloat) -> CGRect? {
        guard resultHost(at: offset) != nil else { return nil }
        let newlineOffset = offset

        guard
            let surface = self.surface,
            let storage = self.contentStorage,
            let layout = surface.textLayoutManager,
            let location = storage.location(storage.documentRange.location, offsetBy: newlineOffset),
            let end = storage.location(location, offsetBy: 1),
            let range = NSTextRange(location: location, end: end)
        else { return nil }

        layout.ensureLayout(for: range)
        guard let fragment = layout.textLayoutFragment(for: location) else { return nil }
        let attachment = fragment.frameForTextAttachment(at: location)
        guard !attachment.isEmpty else { return nil }

        let fragmentOrigin = fragment.layoutFragmentFrame.origin
        let origin = CGPoint(
            x: surface.containerOrigin.x + fragmentOrigin.x,
            y: surface.containerOrigin.y + fragmentOrigin.y
        )
        // A full-width attachment wraps onto its own line. In that case the
        // preceding line fragment supplies the source line's trailing edge.
        if
            let attachmentLine = fragment.textLineFragment(for: location, isUpstreamAffinity: false),
            let index = fragment.textLineFragments.firstIndex(where: { $0 === attachmentLine }),
            index > 0
        {
            let sourceLine = fragment.textLineFragments[index - 1].typographicBounds
            return CGRect(
                x: origin.x + sourceLine.maxX,
                y: origin.y + sourceLine.minY,
                width: width,
                height: sourceLine.height
            )
        }

        // An inline or empty-line attachment starts where the source caret
        // belongs. Keep the caret at the source font's height, not the view's.
        let font = self.textStorage?.attributes(at: newlineOffset, effectiveRange: nil)[.font] as? OSFont ?? OSMonoFont
        return CGRect(
            x: origin.x + attachment.minX,
            y: origin.y + attachment.minY,
            width: width,
            height: font.ascender - font.descender + font.leading
        )
    }

    func resultHost(at offset: Int) -> ResultHost? {
        guard !hosts.isEmpty else { return nil }
        let line = lineIndex.lineNumber(at: offset)
        guard lineIndex.terminatingNewlineOffset(for: line) == offset else { return nil }
        return hosts[line]
    }

    private func apply(results new: [Int: ResultGroup]) {
        guard new != results else { return }
        let changed = Set(hosts.keys).union(new.keys).filter {
            lineIndex.terminatingNewlineOffset(for: $0) != nil && results[$0] != new[$0]
        }
        placeResults(new)
        results = new
        guard !changed.isEmpty, let storage = textStorage else { return }
        contentStorage?.performEditingTransaction {
            invalidateResults(on: changed, in: storage)
        }
        surface?.refreshGutter()
        surface?.updateAttachmentCaret()
    }

    private func invalidateResults(on lines: Set<Int>, in storage: NSTextStorage) {
        for line in lines {
            guard let offset = lineIndex.terminatingNewlineOffset(for: line) else { continue }
            let newline = NSRange(location: offset, length: 1)
            storage.edited(.editedAttributes, range: newline, changeInLength: 0)
        }
    }

    private func placeResults(_ groups: [Int: ResultGroup]) {
        hosts = hosts.filter { lineIndex.terminatingNewlineOffset(for: $0.key) != nil && groups[$0.key] != nil }
        for (line, group) in groups where lineIndex.terminatingNewlineOffset(for: line) != nil {
            if let host = hosts[line] {
                if results[line] != group { host.setRoot(group) }
            } else {
                hosts[line] = ResultHost(group)
            }
        }

        let tail = groups.filter { $0.key >= lineIndex.lineCount }
        guard tail != footerGroups else { return }
        footerGroups = tail
        guard !tail.isEmpty else {
            surface?.footer = nil
            return
        }
        let root = VStack(spacing: 0) {
            ForEach(tail.sorted { $0.key < $1.key }, id: \.key) { $0.value }
        }
        if let footer = surface?.footer {
            footer.setRoot(root)
            surface?.requestLayout()
        } else {
            surface?.footer = ResultHost(root)
        }
    }

    func refreshGutterWidth() {
        let digits = "\(max(self.lineIndex.lineCount, 1) * 10)"
        let width = ceil(digits.size(withAttributes: [.font: OSMonoFont]).width) + 8
        if let surface = self.surface, surface.gutterWidth != width {
            surface.gutterWidth = width
        }
    }
}

extension CodeTextView {
    @MainActor public func makeCoordinator() -> CVCoordinator {
        return CVCoordinator(self)
    }
}
