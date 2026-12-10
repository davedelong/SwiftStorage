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
        let notifier = try connection.startNotifying()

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
        let mine = try connection(.file(file))
        let notifier = try mine.startNotifying()
        let other = try connection(.file(file))
        try other.startNotifying()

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

    @Test
    func closingTheConnectionStopsIt() async throws {
        let mine = try OpenFiles.connect(to: .file(file))
        let notifier = try mine.startNotifying()
        let count = Mutex(0)
        notifier.start { count.withLock { $0 += 1 } }

        let posting = ChangeNotice(try #require(FileID(file)).noticeName)
        // otherwise the system's notice could be counted as another process's
        posting.listen { }
        defer { posting.stop() }
        posting.post()
        try await until { count.withLock { $0 } == 1 }

        mine.close()
        posting.post()
        try await wait()
        #expect(count.withLock { $0 } == 1)
        // nor does it look when it's asked to
        mine.findOtherChanges()
        #expect(notifier.version == 0)
    }
}
