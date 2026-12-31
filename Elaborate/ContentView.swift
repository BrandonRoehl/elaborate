//
//  ContentView.swift
//  elaborate
//
//  Created by Brandon Roehl on 11/24/24.
//

import AsyncAlgorithms
import Elb
import SwiftUI
import os

struct RunResults {
    let revision: UUID
    let groups: [Int: ResultGroup]

    func messages(for document: ElaborateDocument) -> [Int: ResultGroup] {
        revision == document.revision ? groups : [:]
    }
}

struct ContentView: View {
    static let logger = Logger(subsystem: "elb", category: "content")

    @Binding var document: ElaborateDocument

    @State var running: Bool = false

    @State private var results: RunResults? {
        didSet {
            guard let results else { return }
            for (line, view) in results.groups {
                for result in view.results {
                    let msg = result.output ?? ""
                    switch result.status {
                    case .error:
                        Self.logger.error("\(line): \(msg)")
                    case .value, .info:
                        Self.logger.info("\(line): \(msg)")
                    case .eof:
                        Self.logger.debug("\(line): \(msg)")
                    }
                }
            }
        }
    }

    @State private var requests = AsyncChannel<ElaborateDocument>()

    var body: some View {
        CodeView(
            text: $document.text,
            messages: results?.messages(for: document) ?? [:],
        )
        .toolbarRole(.editor)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if running {
                    ProgressView()
                } else {
                    Button("Run", systemImage: "play.fill") {
                        let snapshot = document
                        Task { await requests.send(snapshot) }
                    }
                    .keyboardShortcut("r", modifiers: .command)
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .task(priority: .utility) {
            // Serialize runs, including explicit Run requests.
            for await snapshot in requests {
                guard snapshot.revision == document.revision else { continue }
                await run(snapshot)
            }
        }
        .task(id: document.revision) {
            let snapshot = document
            do {
                try await Task.sleep(for: .milliseconds(500))
                await requests.send(snapshot)
            } catch is CancellationError {
                // A newer edit superseded this run.
            } catch {
                Self.logger.error("Could not schedule run: \(error)")
            }
        }
    }

    private func run(_ snapshot: ElaborateDocument) async {
        running = true
        defer { running = false }
        let text = snapshot.text
        // Run the blocking Go call on its own thread, not the cooperative pool
        let responses = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: elbExecute(text))
            }
        }
        guard !Task.isCancelled, snapshot.revision == document.revision else { return }
        let groups = Dictionary(grouping: responses) { Int(clamping: $0.line) }
            .mapValues(ResultGroup.init(results:))
        results = RunResults(revision: snapshot.revision, groups: groups)
    }
}

#Preview {
    ContentView(document: .constant(ElaborateDocument()))
}
