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

struct RunState {
    private static let logger = Logger(subsystem: "elb", category: "content")
    var running = false
    private var revision: UUID?
    private var groups: [Int: ResultGroup] = [:]

    func messages(for document: ElaborateDocument) -> [Int: ResultGroup] {
        revision == document.revision ? groups : [:]
    }

    mutating func finish(_ responses: [Response], from snapshot: ElaborateDocument, current: ElaborateDocument) {
        running = false
        guard !Task.isCancelled, snapshot.revision == current.revision else { return }
        revision = snapshot.revision
        groups = Dictionary(grouping: responses, by: \.line).mapValues(ResultGroup.init(results:))
        for result in responses {
            let msg = result.output ?? ""
            switch result.status {
            case .error:
                Self.logger.error("\(result.line): \(msg)")
            case .value, .info:
                Self.logger.info("\(result.line): \(msg)")
            case .eof:
                Self.logger.debug("\(result.line): \(msg)")
            }
        }
    }
}

struct ContentView: View {
    @Binding var document: ElaborateDocument
    @State private var state = RunState()
    @State private var requests = AsyncChannel<ElaborateDocument>()

    var body: some View {
        CodeView(
            text: $document.text,
            messages: state.messages(for: document),
        )
        .toolbarRole(.editor)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if state.running {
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
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            await requests.send(snapshot)
        }
    }

    private func run(_ snapshot: ElaborateDocument) async {
        state.running = true
        let text = snapshot.text
        // Run the blocking Go call on its own thread, not the cooperative pool
        let responses = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: elbExecute(text))
            }
        }
        state.finish(responses, from: snapshot, current: document)
    }
}

#Preview {
    ContentView(document: .constant(ElaborateDocument()))
}
