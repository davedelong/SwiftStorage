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

        init(_ url: URL, protection: Store.FileProtection?) throws(SQLiteError) {
            connection = try Connection(location: .file(url, protection: protection), readOnly: true)
        }
    }

    private struct State {
        var idle = Array<Reader>()
        /// How many there are, including ones that are being opened.
        var count = 0
        /// Tasks that need one, longest-waiting first. They're given nil to open their own.
        var waiting = Array<CheckedContinuation<Reader?, Never>>()
    }

    private let url: URL
    private let protection: Store.FileProtection?
    private let limit: Int
    private let state = Mutex(State())

    /// How many connections are open.
    var count: Int { state.withLock { $0.count } }

    init(_ url: URL, protection: Store.FileProtection? = nil, limit: Int = 4) {
        self.url = url
        self.protection = protection
        self.limit = limit
    }

    /// Runs `body` with a connection that nothing else is using, once there is one.
    @concurrent func read<R>(_ body: @Sendable (Connection) throws -> sending R) async throws -> sending R {
        let reader = try await take()
        defer { give(reader) }
        return try body(reader.connection)
    }

    private func take() async throws -> Reader {
        let reader: Reader? = await withCheckedContinuation { continuation in
            let isReady: (Reader?)? = state.withLock { state in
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
            return try Reader(url, protection: protection)
        } catch {
            // let something else try
            let next = state.withLock { state -> CheckedContinuation<Reader?, Never>? in
                if state.waiting.isEmpty == false { return state.waiting.removeFirst() }
                state.count -= 1
                return nil
            }
            next?.resume(returning: nil)
            throw error
        }
    }

    private func give(_ reader: Reader) {
        let next = state.withLock { state -> CheckedContinuation<Reader?, Never>? in
            if state.waiting.isEmpty == false { return state.waiting.removeFirst() }
            state.idle.append(reader)
            return nil
        }
        next?.resume(returning: reader)
    }
}
