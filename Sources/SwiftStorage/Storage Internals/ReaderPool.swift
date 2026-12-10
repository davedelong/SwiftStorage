//
//  ReaderPool.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import Synchronization

/// Connections that read a store's file, so that reading doesn't wait for the store to finish writing.
///
/// Each one sees the last thing that was committed before it started reading, however long it takes.
internal final class ReaderPool: Sendable {

    /// Only used by one thing at a time, which is what makes it Sendable.
    private final class Reader: @unchecked Sendable {
        let connection: Connection

        init(_ url: URL, protection: Store.FileProtection?, hooks: StatementHooks?, registration: OpenFiles.Registration?) throws(SQLiteError) {
            connection = try Connection(location: .file(url, protection: protection), readOnly: true, hooks: hooks, registration: registration)
        }
    }

    private struct State {
        var idle = Array<Reader>()
        /// How many there are, including ones that are being opened.
        var count = 0
        /// Tasks that need one, longest-waiting first. They're given nil to open their own.
        var waiting = Array<CheckedContinuation<Reader?, Never>>()
        /// Once it's closed, connections are closed instead of being reused, and none are opened.
        var isClosed = false
    }

    private let url: URL
    private let protection: Store.FileProtection?
    private let hooks: StatementHooks?
    // weak, because only a connection has anything open
    private weak let registration: OpenFiles.Registration?
    private let limit: Int
    private let state = Mutex(State())

    /// How many connections are open.
    var count: Int { state.withLock { $0.count } }

    init(_ url: URL, protection: Store.FileProtection? = nil, hooks: StatementHooks? = nil,
         registration: OpenFiles.Registration? = nil, limit: Int = 4) {
        self.url = url
        self.protection = protection
        self.hooks = hooks
        self.registration = registration
        self.limit = limit
    }

    /// Runs `body` with a connection that nothing else is using, once there is one.
    @concurrent func read<R>(_ body: @Sendable (Connection) throws -> sending R) async throws -> sending R {
        let reader = try await take()
        defer { give(reader) }
        return try body(reader.connection)
    }

    /// Closes the connections, or for ones in use, once they're done. Using it afterwards throws `SQLiteError.closed`.
    func close() {
        let (idle, waiting) = state.withLock { state in
            state.isClosed = true
            defer { state.idle.removeAll(); state.waiting.removeAll() }
            return (state.idle, state.waiting)
        }
        for reader in idle { reader.connection.close() }
        // they're told to open their own, which they now can't
        for continuation in waiting { continuation.resume(returning: nil) }
    }

    private func take() async throws -> Reader {
        let reader: Reader? = await withCheckedContinuation { continuation in
            let isReady: (Reader?)? = state.withLock { state in
                if state.isClosed { return .some(nil) }
                if let idle = state.idle.popLast() { return .some(idle) }
                if state.count < limit {
                    state.count += 1
                    return .some(nil)
                }
                state.waiting.append(continuation)
                return nil
            }
            if let isReady { continuation.resume(returning: isReady) }
        }
        if let reader { return reader }

        do {
            // before checking whether it's closed, because until then the store's own connection keeps this from being nil
            let registration = registration
            // the files might be gone
            if state.withLock({ $0.isClosed }) { throw SQLiteError.closed }
            let reader = try Reader(url, protection: protection, hooks: hooks, registration: registration)
            // it could have closed while this was opening
            if state.withLock({ $0.isClosed }) {
                reader.connection.close()
                throw SQLiteError.closed
            }
            return reader
        } catch {
            // let something else try
            let next = state.withLock { state -> CheckedContinuation<Reader?, Never>? in
                if state.waiting.isEmpty == false { return state.waiting.removeFirst() }
                if state.isClosed == false { state.count -= 1 }
                return nil
            }
            next?.resume(returning: nil)
            throw error
        }
    }

    private func give(_ reader: Reader) {
        var isClosed = false
        let next = state.withLock { state -> CheckedContinuation<Reader?, Never>? in
            isClosed = state.isClosed
            if isClosed { return nil }
            if state.waiting.isEmpty == false { return state.waiting.removeFirst() }
            state.idle.append(reader)
            return nil
        }
        if isClosed { reader.connection.close() }
        next?.resume(returning: reader)
    }
}
