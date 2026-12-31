//
//  ElaborateDocument.swift
//  elaborate
//
//  Created by Brandon Roehl on 11/24/24.
//

import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static var elaborate: UTType {
        UTType(importedAs: "org.brandonroehl.elb")
    }
}

struct ElaborateDocument: FileDocument {
    // Copied with a run snapshot, never written into the source file.
    private(set) var revision = UUID()
    var text: String {
        didSet { revision = UUID() }
    }

    init(text: String = ") help") {
        self.text = text
    }

    static var readableContentTypes: [UTType] { [.elaborate] }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents,
              let string = String(data: data, encoding: .utf8)
        else {
            throw CocoaError(.fileReadCorruptFile)
        }
        text = string
    }
    
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        let data = text.data(using: .utf8)!
        return .init(regularFileWithContents: data)
    }
}
