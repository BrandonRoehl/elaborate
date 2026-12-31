//
//  LineIndex.swift
//  elaborate
//

import Foundation
import SwiftTreeSitter

/// The UTF-16 offsets of every newline in the document. These are the
/// positions that get replaced by result attachments and drive line numbers.
struct LineIndex {
    private(set) var newlines: [Int] = []
    private(set) var length: Int = 0

    init(_ string: String) {
        var offsets: [Int] = []
        var count = 0
        for unit in string.utf16 {
            if unit == 0x0A {
                offsets.append(count)
            }
            count += 1
        }
        self.newlines = offsets
        self.length = count
    }

    private func point(at offset: Int) -> Point {
        let row = lineNumber(at: offset) - 1
        let start = row == 0 ? 0 : newlines[row - 1] + 1
        return Point(row: row, column: (offset - start) * 2)
    }

    /// NSTextStorage reports the replacement range in the updated document.
    /// Capture old coordinates before splicing in the replacement's LF offsets.
    mutating func applyEdit(in text: NSString, range: NSRange, delta: Int) -> InputEdit {
        let oldEnd = range.upperBound - delta
        let startPoint = point(at: range.location)
        let oldEndPoint = point(at: oldEnd)
        let first = Int(startPoint.row)
        let replacement = LineIndex(text.substring(with: range))
        newlines.replaceSubrange(first..<Int(oldEndPoint.row),
                                 with: replacement.newlines.map { range.location + $0 })
        if delta != 0 {
            for i in (first + replacement.newlines.count)..<newlines.count {
                newlines[i] += delta
            }
        }
        length += delta
        return InputEdit(
            startByte: range.location * 2, oldEndByte: oldEnd * 2, newEndByte: range.upperBound * 2,
            startPoint: startPoint, oldEndPoint: oldEndPoint, newEndPoint: point(at: range.upperBound)
        )
    }

    /// Number of lines, a trailing newline starts a new (empty) line
    var lineCount: Int { newlines.count + 1 }

    var endsWithNewline: Bool { newlines.last == length - 1 }

    /// Only terminated lines can host inline results.
    func terminatingNewlineOffset(for line: Int) -> Int? {
        guard line > 0, line < lineCount else { return nil }
        return newlines[line - 1]
    }

    /// The 1 based line that contains the character at `offset`
    func lineNumber(at offset: Int) -> Int {
        var low = 0
        var high = newlines.count
        while low < high {
            let mid = (low + high) / 2
            if newlines[mid] < offset {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return low + 1
    }
}
