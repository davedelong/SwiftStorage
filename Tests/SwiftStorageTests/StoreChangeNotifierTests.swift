//
//  StoreChangeNotifierTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/10/26.
//

import Foundation
import SQLiteSyntax
import Synchronization
import Testing
@testable import SwiftStorage

@Suite(.temporaryFolder) @MainActor
struct StoreChangeNotifierTests {

    private let folder: URL
    private var file: URL { folder.appending(path: "notifier.db") }
    /// Unique, so that notifiers in other tests aren't told.
    private let noticeName = "SwiftStorage.test.\(UUID())"

    init() throws {
        folder = try #require(TemporaryFolder.current)
    }

    private func connection(_ location: Store.Location = .memory) throws -> Connection {
        let connection = try Connection(location: location)
        try connection.execute("CREATE TABLE IF NOT EXISTS a (x); CREATE TABLE IF NOT EXISTS b (x)")
        return connection
    }

    /// Long enough for a notice to have arrived.
    private func wait() async throws { try await Task.sleep(for: .milliseconds(200)) }

    @Test
    func commitsWakeWaitersForTheirTables() async throws {
        let connection = try connection()
        let notifier = StoreChangeNotifier(noticeName: nil, location: .memory)
        connection.onCommit = { [unowned connection] in notifier.didCommit($0, connection) }
        defer { connection.onCommit = nil }

        let a = Task { await notifier.waitForChange(to: ["a"], after: 0) }
        let b = Task { await notifier.waitForChange(to: ["b"], after: 0) }
        try await until { notifier.waiterCount == 2 }

        try connection.query("INSERT INTO a VALUES (1)")
        await a.value
        #expect(notifier.version == 1)
        #expect(notifier.tables(changedSince: 0) == ["a"])
        #expect(notifier.waiterCount == 1)
        b.cancel()
    }

    @Test
    func othersChangesWakeWaiters() async throws {
        // it only has to be a store: neither connection is really its own
        let store = try Store(storing: SharedNote.self, location: .memory)
        let mine = try connection(.file(file))
        try mine.setOwner(store)
        let other = try connection(.file(file))
        try other.setOwner(store)
        let notifier = StoreChangeNotifier(noticeName: nil, location: .file(file))

        let waiter = Task { await notifier.waitForChange(to: ["b"], after: 0) }
        try await until { notifier.waiterCount == 1 }
        _ = try other.transaction { try $0.query("INSERT INTO b VALUES (1)") }

        notifier.checkOthers(mine)
        await waiter.value
        #expect(notifier.tables(changedSince: 0) == ["b"])
        // they're only found once
        notifier.checkOthers(mine)
        #expect(notifier.version == 1)
    }

    @Test
    func otherStoresAreToldButNotItself() async throws {
        let connection = try connection()
        let posting = StoreChangeNotifier(noticeName: noticeName, location: .memory)
        let told = StoreChangeNotifier(noticeName: noticeName, location: .memory)
        let postingCount = Mutex(0)
        let toldCount = Mutex(0)
        posting.start { postingCount.withLock { $0 += 1 } }
        told.start { toldCount.withLock { $0 += 1 } }
        defer { posting.stop() }

        posting.didCommit(["a"], connection)
        try await until { toldCount.withLock { $0 } == 1 }

        told.stop()
        posting.didCommit(["a"], connection)
        try await wait()
        #expect(toldCount.withLock { $0 } == 1)
        #expect(postingCount.withLock { $0 } == 0)
    }
}
