//
//  StatementTracerTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Synchronization
import Testing
@testable import SwiftStorage

struct StatementTracerTests {

    @Test
    func tracersAreCalledWhileRegistered() throws {
        let connection = try Connection(location: .memory)
        var statements = Array<String>()

        try connection.query("SELECT 1")
        let id = connection.register { statements.append($0) }
        try connection.query("SELECT ?1", [.integer(2)])
        try connection.execute("SELECT 3; SELECT 4")
        connection.unregister(id)
        try connection.query("SELECT 5")

        #expect(statements.map { $0.trimmingPrefix(while: \.isWhitespace) } == ["SELECT ?1", "SELECT 3;", "SELECT 4"])
    }

    @Test
    func tracersAreIndependent() throws {
        let connection = try Connection(location: .memory)
        var calls = Array<String>()

        let a = connection.register { calls.append("a: \($0)") }
        let b = connection.register { calls.append("b: \($0)") }
        #expect(a != b)
        try connection.query("SELECT 1")
        #expect(calls == ["a: SELECT 1", "b: SELECT 1"])

        calls = []
        connection.unregister(a)
        connection.unregister(a)
        try connection.query("SELECT 2")
        #expect(calls == ["b: SELECT 2"])

        calls = []
        connection.unregister(b)
        try connection.query("SELECT 3")
        #expect(calls.isEmpty)

        // an old id never refers to a newer tracer
        let c = connection.register { calls.append("c: \($0)") }
        connection.unregister(a)
        connection.unregister(b)
        try connection.query("SELECT 4")
        #expect(calls == ["c: SELECT 4"])
        connection.unregister(c)
    }

    @Test
    func tracersCanUnregisterThemselves() throws {
        let connection = try Connection(location: .memory)
        var calls = Array<String>()
        var first: StatementTracerID?
        first = connection.register { calls.append("first: \($0)"); first.map(connection.unregister) }
        let second = connection.register { calls.append("second: \($0)") }

        try connection.query("SELECT 1")
        try connection.query("SELECT 2")
        #expect(calls == ["first: SELECT 1", "second: SELECT 1", "second: SELECT 2"])
        connection.unregister(second)
    }

    @Test
    func storesCanBeTraced() async throws {
        let store = try await Fix.store()
        let recorder = Recorder()

        let id = await store.register { sql in recorder.statements.withLock { $0.append(sql) } }
        _ = try await store.fetch(FixPerson.self) { $0.age > 30 }
        await store.unregister(id)
        let statements = recorder.statements.withLock { $0 }
        #expect(statements.contains { $0.contains("Q_FixPerson.age > ?1") })

        _ = try await store.fetchAll(FixPerson.self)
        #expect(recorder.statements.withLock { $0 } == statements)
    }

    private final class Recorder: Sendable {
        let statements = Mutex(Array<String>())
    }
}
