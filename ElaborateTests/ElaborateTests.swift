import SwiftUI
import Testing
import TreeSitterIvy
@testable import Elaborate

#if os(macOS)
private typealias TestSurface = CodeNSTextView
#else
private typealias TestSurface = CodeUITextView
#endif

@MainActor
private func makeSurface() -> TestSurface {
#if os(macOS)
    TestSurface(usingTextLayoutManager: true)
#else
    TestSurface(frame: .zero, textContainer: nil)
#endif
}

@MainActor
private func mount(_ editor: CodeTextView, on surface: TestSurface) -> CVCoordinator {
    let coordinator = editor.makeCoordinator()
    coordinator.attach(surface)
    coordinator.update(editor)
    return coordinator
}

@MainActor @Test func storageEditsUpdateLineOffsets() throws {
    let surface = makeSurface()
    defer { withExtendedLifetime(surface) {} }
    let delegate = mount(CodeTextView(text: .constant("")), on: surface)
    let manager = try #require(surface.textLayoutManager)
    let textStorage = try #require(delegate.textStorage)
    #expect(textStorage.string.isEmpty)
    textStorage.mutableString.setString("""
    a = 2**1000
    print a
    1 + 3
    count "the time of this"



    """)
    #expect(delegate.lineIndex.newlines == [11, 19, 25, 50, 51, 52])
    #expect(textStorage.length == 53)

    // Negative LF EOF
    textStorage.beginEditing()
    textStorage.replaceCharacters(in: NSRange(location: 50, length: 3), with: "")
    textStorage.endEditing()

    #expect(textStorage.string == """
    a = 2**1000
    print a
    1 + 3
    count "the time of this"
    """)
    #expect(textStorage.length == 50)
    #expect(delegate.lineIndex.newlines == [11, 19, 25])

    // Negative LF Middle of file
    textStorage.beginEditing()
    textStorage.replaceCharacters(in: NSRange(location: 20, length: 6), with: "")
    textStorage.endEditing()

    #expect(textStorage.string == """
    a = 2**1000
    print a
    count "the time of this"
    """)
    #expect(textStorage.length == 44)
    #expect(delegate.lineIndex.newlines == [11, 19])

    // Positive No-LF Middle of file
    textStorage.beginEditing()
    textStorage.replaceCharacters(in: NSRange(location: 5, length: 2), with: " ** ")
    textStorage.endEditing()
    

    #expect(textStorage.string == """
    a = 2 ** 1000
    print a
    count "the time of this"
    """)
    #expect(textStorage.length == 46)
    #expect(delegate.lineIndex.newlines == [13, 21])

    // Equivalent exchange new LF
    textStorage.beginEditing()
    textStorage.replaceCharacters(in: NSRange(location: 9, length: 4), with: "100\n")
    textStorage.endEditing()

    #expect(textStorage.string == """
    a = 2 ** 100
    
    print a
    count "the time of this"
    """)
    #expect(textStorage.length == 46)
    #expect(delegate.lineIndex.newlines == [12, 13, 21])

    // Insert LF middle of file
    textStorage.beginEditing()
    textStorage.replaceCharacters(in: NSRange(location: 22, length: 0), with: "\n")
    textStorage.endEditing()

    #expect(textStorage.string == """
    a = 2 ** 100
    
    print a
    
    count "the time of this"
    """)
    #expect(textStorage.length == 47)
    #expect(delegate.lineIndex.newlines == [12, 13, 21, 22])

    // Append LF
    textStorage.beginEditing()
    textStorage.replaceCharacters(in: NSRange(location: 47, length: 0), with: "\n\n")
    textStorage.endEditing()

    #expect(textStorage.string == """
    a = 2 ** 100
    
    print a
    
    count "the time of this"
    
    
    """)
    #expect(textStorage.length == 49)
    #expect(delegate.lineIndex.newlines == [12, 13, 21, 22, 47, 48])
    #expect(surface.textLayoutManager === manager)

}


@MainActor @Test func ordinaryCodeWrapsAtSpaces() throws {
    let surface = makeSurface()
    let editor = CodeTextView(text: .constant("alpha bravo charlie delta"))
    let coordinator = mount(editor, on: surface)
    defer { withExtendedLifetime(coordinator) {} }
    let layout = try #require(surface.textLayoutManager)
    let container = try #require(layout.textContainer)
    container.widthTracksTextView = false
    container.lineFragmentPadding = 0
    let width = ("0" as NSString).size(withAttributes: [.font: OSMonoFont]).width
    surface.frame = CGRect(x: 0, y: 0, width: width * 10.5 + surface.containerOrigin.x, height: 500)
    container.size = CGSize(width: width * 10.5, height: 500)
    layout.ensureLayout(for: layout.documentRange)
    let fragment = try #require(layout.textLayoutFragment(for: layout.documentRange.location))
    let lengths = fragment.textLineFragments.map { $0.characterRange.length }
    #expect(lengths.first == 6, "Lengths \(lengths), width \(container.size.width), char \(width)")
}

#if os(macOS)
@MainActor @Test func closingEditorReleasesItsDocumentView() async throws {
    weak var document: CodeNSTextView?
    autoreleasepool {
        let scroll = NSScrollView()
        let view = CodeNSTextView(usingTextLayoutManager: true)
        scroll.documentView = view
        let next = NSScrollView()
        scroll.documentView = nil
        next.documentView = view
        view.gutterWidth = 42
        view.gutter.frame = .zero
        NotificationCenter.default.post(name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        #expect(view.gutter.frame.width == 0)
        NotificationCenter.default.post(name: NSView.boundsDidChangeNotification, object: next.contentView)
        #expect(view.gutter.frame.width == 42)
        document = view
    }
    for _ in 0..<100 where document != nil { try await Task.sleep(for: .milliseconds(20)) }
    #expect(document == nil)
}
#endif

@MainActor @Test func canonicalEquivalencePreservesExactSource() throws {
    var document = ElaborateDocument(text: "é\n")
    let snapshot = document
    let binding = Binding(get: { document.text }, set: { document.text = $0 })
    let editor = CodeTextView(text: binding)
    let surface = makeSurface()
    let coordinator = mount(editor, on: surface)
    let storage = try #require(coordinator.textStorage)
    storage.mutableString.setString("e\u{301}\n")
    coordinator.textDidChangeByUser()
    #expect(document.text.utf16.count == 3)
    #expect(document.revision != snapshot.revision)
    document = snapshot
    coordinator.update(editor)
    #expect(storage.length == 2)
}

@Test func multilineEditUsesUTF16ByteColumns() {
    var index = LineIndex("a\r\n😀x\ny")
    let edit = index.applyEdit(in: "a\r\n😀b\ncdy", range: NSRange(location: 5, length: 4), delta: 2)
    #expect(index.newlines == [2, 6])
    #expect(index.length == 10)
    #expect(edit.startPoint.row == 1)
    #expect(edit.startPoint.column == 4)
    #expect(edit.oldEndPoint.row == 2)
    #expect(edit.oldEndPoint.column == 0)
    #expect(edit.newEndPoint.row == 2)
    #expect(edit.newEndPoint.column == 4)
}

@MainActor @Test func resultsFollowTerminatingNewlines() throws {
    let editor = CodeTextView(text: .constant("😀"), results: [1: ResultGroup(results: [])])
    let surface = makeSurface()
    let coordinator = mount(editor, on: surface)
    let storage = try #require(coordinator.textStorage)
    #expect(surface.footer != nil)
    let inline = CodeTextView(text: .constant("😀\n"), results: editor.results)
    coordinator.update(inline)
    #expect(surface.footer == nil)
    let content = try #require(coordinator.contentStorage)
    let paragraph = try #require(coordinator.textContentStorage(content, textParagraphWith: NSRange(location: 0, length: 3)))
    #expect(paragraph.attributedString.attribute(.attachment, at: 2, effectiveRange: nil) != nil)
    #expect(storage.string == "😀\n")
    coordinator.update(editor)
    #expect(surface.footer != nil)
    surface.frame = CGRect(x: 0, y: 0, width: 320, height: 500)
    let before = surface.footer
    let height = surface.layoutFooter()
    coordinator.update(CodeTextView(text: editor.text, results: [1: ResultGroup(results: []), 2: ResultGroup(results: [])]))
    #expect(surface.layoutFooter() > height)
    #expect(surface.footer === before)
}

@MainActor @Test func footerUpdatesLeaveStorageUntouched() throws {
    let editor = CodeTextView(text: .constant("a\nb\nc"))
    let surface = makeSurface()
    let coordinator = mount(editor, on: surface)
    let storage = try #require(coordinator.textStorage)
    let center = NotificationCenter.default
    let observer = center.addObserver(forName: NSTextStorage.didProcessEditingNotification,
                                      object: storage, queue: nil) { _ in
        Issue.record("Footer-only results should not edit the source")
    }
    defer { center.removeObserver(observer) }
    coordinator.update(CodeTextView(text: editor.text, results: [3: ResultGroup(results: [])]))
    #expect(surface.footer != nil)
}

@MainActor @Test func incrementalHighlightsMatchFreshParse() throws {
    let language = try Ivy.configuration()
    let editor = CodeTextView(text: .constant("1\n2\n3\n4"), language: language)
    let surface = makeSurface()
    let coordinator = mount(editor, on: surface)
    let storage = try #require(coordinator.textStorage)
    for replacement in ["`😀\n2\n`", "2", "2\r\n3"] {
        storage.replaceCharacters(in: NSRange(location: 2, length: storage.length - 6), with: replacement)
        let fresh = CodeTextView(text: .constant(storage.string), language: language)
        let other = makeSurface()
        let reference = mount(fresh, on: other)
        let range = NSRange(location: 0, length: storage.length)
        let captures = coordinator.highlights(in: range)
        #expect(!captures.isEmpty)
        #expect(captures == reference.highlights(in: range))
        #expect(coordinator.lineIndex.newlines == reference.lineIndex.newlines)
    }
}

@MainActor @Test func fullWidthResultWrapsBelowSource() throws {
    let editor = CodeTextView(text: .constant("abc\nx"), results: [1: ResultGroup(results: [])])
    let surface = makeSurface()
    surface.frame = CGRect(x: 0, y: 0, width: 320, height: 500)
    let coordinator = mount(editor, on: surface)
    let layout = try #require(surface.textLayoutManager)
    layout.ensureLayout(for: layout.documentRange)
    let fragment = try #require(layout.textLayoutFragment(for: layout.documentRange.location))
    #expect(fragment.textLineFragments.first?.characterRange.length == 3)
    #expect(fragment.textLineFragments.count >= 2)
    #expect(coordinator.attachmentCaretRect(at: 3, width: 2) != nil)
    #expect(coordinator.attachmentCaretRect(at: 4, width: 2) == nil)

    coordinator.update(CodeTextView(text: editor.text))
    layout.ensureLayout(for: layout.documentRange)
    let plain = try #require(layout.textLayoutFragment(for: layout.documentRange.location))
    #expect(plain.textLineFragments.count == 1)
    #expect(coordinator.attachmentCaretRect(at: 3, width: 2) == nil)
    coordinator.update(editor)
    layout.ensureLayout(for: layout.documentRange)
    #expect(coordinator.attachmentCaretRect(at: 3, width: 2) != nil)
}

@MainActor @Test func lateRunCannotPublishAgainstAnotherRevision() {
    let original = ElaborateDocument(text: "1")
    var current = original
    current.text = "\n1"
    var state = RunState()
    state.running = true
    state.finish([.init(line: 1, status: .value, output: "1")], from: original, current: current)
    #expect(!state.running)
    #expect(state.messages(for: current).isEmpty)
    #expect(state.messages(for: original).isEmpty)
    state.running = true
    state.finish([.init(line: 2, status: .value, output: "1")], from: current, current: current)
    #expect(!state.running)
    #expect(state.messages(for: current).keys.sorted() == [2])
    #expect(state.messages(for: original).isEmpty)
}

@MainActor @Test func multilineDelimiterRecolorsAnExistingParagraph() throws {
    let editor = CodeTextView(text: .constant("1\n2\n`"), language: try Ivy.configuration())
    let surface = makeSurface()
    surface.frame = CGRect(x: 0, y: 0, width: 320, height: 500)
    let coordinator = mount(editor, on: surface)
    let storage = try #require(coordinator.textStorage)
    let layout = try #require(surface.textLayoutManager)
    let content = try #require(coordinator.contentStorage)
    func color(at offset: Int) throws -> OSColor {
        layout.ensureLayout(for: layout.documentRange)
        let location = try #require(content.location(content.documentRange.location, offsetBy: offset))
        let fragment = try #require(layout.textLayoutFragment(for: location))
        let line = try #require(fragment.textLineFragments.first)
        return try #require(line.attributedString.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? OSColor)
    }
    let number = try color(at: 2)
    storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: "`")
    let string = try color(at: 3)
    #expect(number != string)
    storage.replaceCharacters(in: NSRange(location: 0, length: 1), with: "")
    #expect(try color(at: 2) == number)
}

@MainActor @Test func emptySourceLineSupportsResultAtNarrowWidths() throws {
    let editor = CodeTextView(text: .constant("\nx"), results: [1: ResultGroup(results: [])])
    let surface = makeSurface()
    let coordinator = mount(editor, on: surface)
    let layout = try #require(surface.textLayoutManager)
    for width in [120, 320, 135] {
        surface.frame = CGRect(x: 0, y: 0, width: width, height: 500)
        layout.ensureLayout(for: layout.documentRange)
        #expect(coordinator.attachmentCaretRect(at: 0, width: 2) != nil)
        #expect(coordinator.attachmentCaretRect(at: 1, width: 2) == nil)
    }
}

@MainActor @Test func oneInlineResultOnlyEditsItsOwnNewline() throws {
    let editor = CodeTextView(text: .constant(String(repeating: "a\n", count: 1_000)))
    let surface = makeSurface()
    let coordinator = mount(editor, on: surface)
    let storage = try #require(coordinator.textStorage)
    let center = NotificationCenter.default
    let observer = center.addObserver(forName: NSTextStorage.didProcessEditingNotification,
                                      object: storage, queue: nil) { note in
        let range = (note.object as? NSTextStorage)?.editedRange
        #expect(range == NSRange(location: 999, length: 1))
    }
    defer { center.removeObserver(observer) }
    coordinator.update(CodeTextView(text: editor.text, results: [500: ResultGroup(results: [])]))
    #expect(coordinator.resultHost(at: 999) != nil)
}
