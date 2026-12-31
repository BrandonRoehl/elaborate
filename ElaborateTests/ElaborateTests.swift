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

@MainActor @Test func storageEditsUpdateLineOffsets() throws {
    let surface = makeSurface()
    defer { withExtendedLifetime(surface) {} }
    let delegate = CodeTextView(text: .constant("")).makeCoordinator()
    delegate.attach(surface)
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

}


@MainActor @Test func ordinaryCodeWrapsAtSpaces() throws {
    let surface = makeSurface()
    let editor = CodeTextView(text: .constant("alpha bravo charlie delta"))
    let coordinator = editor.makeCoordinator()
    coordinator.attach(surface)
    coordinator.update(editor)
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
    let coordinator = editor.makeCoordinator()
    coordinator.attach(surface)
    coordinator.update(editor)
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
    let coordinator = editor.makeCoordinator()
    coordinator.attach(surface)
    coordinator.update(editor)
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
    let before = surface.footer
    coordinator.update(CodeTextView(text: editor.text, results: [2: ResultGroup(results: [])]))
    #expect(surface.footer === before)
}

@MainActor @Test func footerUpdatesLeaveStorageUntouched() throws {
    let editor = CodeTextView(text: .constant("a\nb\nc"))
    let surface = makeSurface()
    let coordinator = editor.makeCoordinator()
    coordinator.attach(surface)
    coordinator.update(editor)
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
    let coordinator = editor.makeCoordinator()
    coordinator.attach(surface)
    coordinator.update(editor)
    let storage = try #require(coordinator.textStorage)
    for replacement in ["`😀\n2\n`", "2", "2\r\n3"] {
        storage.replaceCharacters(in: NSRange(location: 2, length: storage.length - 6), with: replacement)
        let fresh = CodeTextView(text: .constant(storage.string), language: language)
        let other = makeSurface()
        let reference = fresh.makeCoordinator()
        reference.attach(other)
        reference.update(fresh)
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
    let coordinator = editor.makeCoordinator()
    coordinator.attach(surface)
    coordinator.update(editor)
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
    let late = RunResults(revision: original.revision, groups: [1: ResultGroup(results: [])])
    #expect(late.messages(for: current).isEmpty)
    #expect(late.messages(for: original).keys.sorted() == [1])
}
