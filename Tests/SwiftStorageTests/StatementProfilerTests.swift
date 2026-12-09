//
//  StatementProfilerTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import Synchronization
import Testing
@testable import SwiftStorage

struct ProfiledThing: Identifiable, Equatable, Sendable {
    var id: Int
    var name: String
    var tags = Array<String>()
}

private final class Recorder: Sendable {
    let profiles = Mutex(Array<(sql: String, duration: Duration)>())
    let traces = Mutex(Array<String>())
    let threads = Mutex(Set<String>())

    var sql: Array<String> { profiles.withLock { $0.map(\.sql) } }
    var durations: Array<Duration> { profiles.withLock { $0.map(\.duration) } }
    func clear() {
        profiles.withLock { $0.removeAll() }
        traces.withLock { $0.removeAll() }
    }
}

// MARK: - Connections

struct ConnectionProfilerTests {

    @Test
    func profilersAreCalledWhileRegistered() throws {
        let connection = try Connection(location: .memory)
        var profiles = Array<(String, Duration)>()

        try connection.query("SELECT 1")
        let id = connection.register(profiler: { profiles.append(($0, $1)) })
        try connection.query("SELECT ?1", [.integer(2)])
        try connection.execute("SELECT 3; SELECT 4")
        connection.unregister(id)
        try connection.query("SELECT 5")

        #expect(profiles.map { $0.0.trimmingPrefix(while: \.isWhitespace) } == ["SELECT ?1", "SELECT 3;", "SELECT 4"])
        #expect(profiles.allSatisfy { $0.1 > .zero && $0.1 < .seconds(1) })
    }

    @Test
    func profilersMeasureHowLongStatementsTake() throws {
        let connection = try Connection(location: .memory)
        var durations = Array<Duration>()
        let id = connection.register(profiler: { _, duration in durations.append(duration) })
        // counts to a million, which takes a while
        try connection.query("WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 1000000) SELECT count(*) FROM n")
        connection.unregister(id)
        let duration = try #require(durations.first)
        #expect(duration > .milliseconds(1))
        #expect(duration < .seconds(30))
    }

    @Test
    func tracersAndProfilersTogether() throws {
        let connection = try Connection(location: .memory)
        var calls = Array<String>()
        let tracer = connection.register { calls.append("trace: \($0)") }
        let profiler = connection.register(profiler: { sql, _ in calls.append("profile: \(sql)") })
        try connection.query("SELECT 1")
        #expect(calls == ["trace: SELECT 1", "profile: SELECT 1"])

        calls = []
        connection.unregister(tracer)
        try connection.query("SELECT 2")
        #expect(calls == ["profile: SELECT 2"])

        calls = []
        let again = connection.register { calls.append("trace: \($0)") }
        connection.unregister(profiler)
        try connection.query("SELECT 3")
        #expect(calls == ["trace: SELECT 3"])

        calls = []
        connection.unregister(again)
        try connection.query("SELECT 4")
        #expect(calls.isEmpty)
    }

    @Test
    func profilersCanUnregisterThemselves() throws {
        let connection = try Connection(location: .memory)
        var calls = Array<String>()
        var first: StatementProfilerID?
        first = connection.register(profiler: { sql, _ in calls.append("first: \(sql)"); first.map(connection.unregister) })
        let second = connection.register(profiler: { sql, _ in calls.append("second: \(sql)") })
        try connection.query("SELECT 1")
        try connection.query("SELECT 2")
        #expect(calls == ["first: SELECT 1", "second: SELECT 1", "second: SELECT 2"])
        connection.unregister(second)
    }
}

// MARK: - Stores

@Suite(.temporaryFolder)
struct StoreProfilerTests {

    private let file: URL

    init() throws {
        file = try #require(TemporaryFolder.current).appending(path: "store.db")
    }

    private func open() throws -> Store {
        try Store(storing: ProfiledThing.self, location: .file(file))
    }

    @Test
    func savingFetchingAndTransactions() async throws {
        let store = try open()
        let recorder = Recorder()
        let id = store.profile({ sql, duration in recorder.profiles.withLock { $0.append((sql, duration)) } })

        try await store.save(ProfiledThing(id: 1, name: "one", tags: ["a"]))
        #expect(recorder.sql.contains { $0.hasPrefix("INSERT") && $0.contains("Q_ProfiledThing") })
        #expect(recorder.sql.contains { $0.contains("COMMIT") })

        recorder.clear()
        #expect(try await store.fetch(ProfiledThing.self) { $0.name == "one" }.count == 1)
        #expect(recorder.sql.contains { $0.contains("Q_ProfiledThing.name IS ?1") })

        recorder.clear()
        try await store.transaction { transaction in
            try transaction.save(ProfiledThing(id: 2, name: "two"))
            _ = try transaction.fetchAll(ProfiledThing.self)
        }
        #expect(recorder.sql.first == "BEGIN IMMEDIATE TRANSACTION")
        #expect(recorder.sql.last == "COMMIT TRANSACTION")
        #expect(recorder.sql.contains { $0.hasPrefix("SELECT") })
        #expect(recorder.durations.allSatisfy { $0 >= .zero })
        #expect(recorder.durations.allSatisfy { $0 > .zero })

        // removing it stops it
        store.unregister(id)
        recorder.clear()
        try await store.save(ProfiledThing(id: 3, name: "three"))
        _ = try await store.fetchAll(ProfiledThing.self)
        #expect(recorder.sql.isEmpty)
    }

    @Test
    func everyReaderIsProfiled() async throws {
        let store = try open()
        try await store.save(ProfiledThing(id: 1, name: "one"))
        // readers opened before it's registered, and after
        try await withThrowingTaskGroup { group in
            for _ in 0 ..< 8 { group.addTask { _ = try await store.fetchAll(ProfiledThing.self) } }
            try await group.waitForAll()
        }
        let recorder = Recorder()
        let id = store.profile({ sql, _ in
            recorder.profiles.withLock { $0.append((sql, .zero)) }
        })
        let tracer = store.trace { sql in recorder.traces.withLock { $0.append(sql) } }
        try await withThrowingTaskGroup { group in
            for _ in 0 ..< 20 { group.addTask { _ = try await store.count(of: ProfiledThing.self) } }
            try await group.waitForAll()
        }
        let readers = try #require(store.readers)
        #expect(readers.count >= 1)
        // each count is a transaction of its own
        #expect(recorder.sql.filter { $0 == "BEGIN DEFERRED TRANSACTION" }.count == 20)
        #expect(recorder.traces.withLock { $0 }.filter { $0 == "BEGIN DEFERRED TRANSACTION" }.count == 20)
        store.unregister(id)
        store.unregister(tracer)
    }

    @Test @MainActor
    func observedQueries() async throws {
        let store = try open()
        try await store.save(ProfiledThing(id: 1, name: "one"))
        let recorder = Recorder()
        let id = store.profile({ sql, duration in recorder.profiles.withLock { $0.append((sql, duration)) } })
        let query = store.observeAll(ProfiledThing.self)
        try await until { query.values.count == 1 }
        #expect(recorder.sql.contains { $0.contains("Q_ProfiledThing") })
        store.unregister(id)
    }

    /// Closures with anonymous arguments go where their names say.
    @Test
    func tracingAndProfilingAreDistinct() async throws {
        let store = try Store(storing: ProfiledThing.self, location: .memory)
        let recorder = Recorder()
        @Sendable func record(_ sql: String) { recorder.traces.withLock { $0.append(sql) } }
        @Sendable func record(_ sql: String, _ duration: Duration) { recorder.profiles.withLock { $0.append((sql, duration)) } }
        let ignored = store.trace { _ in }
        let tracer = store.trace { record($0) }
        let profiler = store.profile { record($0, $1) }
        try await store.save(ProfiledThing(id: 1, name: "one"))
        let traces = recorder.traces.withLock { $0 }
        #expect(traces.isEmpty == false)
        #expect(recorder.sql == traces.filter { $0.hasPrefix("--") == false })
        for id in [ignored, tracer, profiler] { store.unregister(id) }
    }

    @Test
    func inMemory() async throws {
        let store = try Store(storing: ProfiledThing.self, location: .memory)
        let recorder = Recorder()
        let id = store.profile({ sql, duration in recorder.profiles.withLock { $0.append((sql, duration)) } })
        try await store.save(ProfiledThing(id: 1, name: "one"))
        _ = try await store.fetchAll(ProfiledThing.self)
        #expect(recorder.sql.contains { $0.hasPrefix("INSERT") })
        #expect(recorder.sql.contains { $0.hasPrefix("SELECT") })
        store.unregister(id)
        store.unregister(id)
    }

    @Test
    func notAfterItsDestroyed() async throws {
        let store = try open()
        let recorder = Recorder()
        _ = store.profile({ sql, duration in recorder.profiles.withLock { $0.append((sql, duration)) } })
        try await store.save(ProfiledThing(id: 1, name: "one"))
        try await store.destroy()
        recorder.clear()
        _ = try? await store.fetchAll(ProfiledThing.self)
        _ = try? await store.save(ProfiledThing(id: 2, name: "two"))
        _ = store.profile({ sql, duration in recorder.profiles.withLock { $0.append((sql, duration)) } })
        _ = try? await store.fetchAll(ProfiledThing.self)
        #expect(recorder.sql.isEmpty)
    }
}
