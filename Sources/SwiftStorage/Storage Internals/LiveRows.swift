//
//  LiveRows.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Synchronization

/// The rows a live query found. Values are built from them by whichever actor uses them.
internal final class LiveRows: Sendable {

    private struct State {
        var batches: Dictionary<Int, StoredRows>
        /// Where the rest of the batches come from; nil once they're all loaded.
        var source: PinnedSnapshot?
    }

    let type: TypeDescriptor
    let schema: Schema
    let ids: Array<SQLiteValue>
    /// How many ids are in each batch.
    let batchSize: Int
    private let delay: Duration
    private let state: Mutex<State>

    /// Rows that are all loaded.
    init(_ type: TypeDescriptor, schema: Schema, ids: Array<SQLiteValue> = [], rows: StoredRows = StoredRows()) {
        self.type = type
        self.schema = schema
        self.ids = ids
        self.batchSize = max(1, ids.count)
        self.delay = .zero
        self.state = Mutex(State(batches: [0: rows]))
    }

    /// Rows that are loaded as they're needed.
    ///
    /// - Parameter delay: How long to wait before loading all of them, once they're old.
    init(_ type: TypeDescriptor, schema: Schema, ids: Array<SQLiteValue>, batchSize: Int, source: PinnedSnapshot, delay: Duration) {
        self.type = type
        self.schema = schema
        self.ids = ids
        self.batchSize = batchSize
        self.delay = delay
        self.state = Mutex(State(batches: [:], source: source))
    }

    private var batchCount: Int { (ids.count + batchSize - 1) / batchSize }

    /// Whether they need a snapshot.
    var isPinned: Bool { state.withLock { $0.source != nil } }

    /// Which batches are loaded.
    var loadedBatches: Set<Int> { state.withLock { Set($0.batches.keys) } }

    /// The rows of a batch, which are loaded if necessary.
    func batch(_ index: Int) throws -> StoredRows {
        try state.withLock { try batch(index, &$0) }
    }

    private func batch(_ index: Int, _ state: inout State) throws -> StoredRows {
        if let loaded = state.batches[index] { return loaded }
        guard let source = state.source else { preconditionFailure("The batch should already be loaded") }

        let start = index * batchSize
        let rows = try source.load(type, ids: Array(ids[start ..< min(start + batchSize, ids.count)]), schema: schema)
        state.batches[index] = rows
        if state.batches.count == batchCount { state.source = nil }
        return rows
    }

    /// Loads the rest from `source` instead, which must have the same rows.
    func move(to source: PinnedSnapshot) {
        state.withLock { state in
            if state.source != nil { state.source = source }
        }
    }

    /// Loads everything else after a while, to let go of the snapshot, unless these are deallocated first.
    func loadRemaining() {
        guard isPinned else { return }
        Task(priority: .utility) { [weak self, delay] in
            try? await Task.sleep(for: delay)
            while self?.loadAnotherBatch() == true { await Task.yield() }
        }
    }

    /// Returns whether there are any left.
    private func loadAnotherBatch() -> Bool {
        state.withLock { state in
            guard state.source != nil, let next = (0 ..< batchCount).first(where: { state.batches[$0] == nil }) else { return false }
            // if it fails, then so will using those values
            guard (try? batch(next, &state)) != nil else { return false }
            return state.source != nil
        }
    }
}
