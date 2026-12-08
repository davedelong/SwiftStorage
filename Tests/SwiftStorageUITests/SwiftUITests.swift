//
//  SwiftUITests.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import AppKit
import SwiftStorageUI
import SwiftUI
import Testing
@testable import SwiftStorage

struct Person: Identifiable {
    var id: Int
    var name: String
}
struct Thing { var name: String }

/// What views have shown.
@MainActor final class ViewLog {
    /// The values each time a view's body was used.
    var bodies = Array<Array<String>>()
    /// The rows that were made.
    var rows = Set<String>()
    weak var query: ObservedQuery<Person>?
}

@MainActor @Observable final class Model {
    var search = ""
    var other = 0
    var store: Store?
}

/// A window that's never on screen.
@MainActor struct TestWindow {
    let window: NSWindow

    init(_ view: some View) {
        NSApplication.shared.setActivationPolicy(.prohibited)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
    }

    private func spin() {
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.005))
    }

    /// Lets SwiftUI do its work.
    func wait(_ seconds: Double = 0.15) async throws {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            spin()
            try await Task.sleep(for: .milliseconds(1))
        }
    }

    func until(sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(10)
        while condition() == false {
            guard Date() < deadline else {
                Issue.record("It never happened", sourceLocation: sourceLocation)
                throw CancellationError()
            }
            spin()
            try await Task.sleep(for: .milliseconds(1))
        }
    }
}

private struct PeopleList: View {
    @Fetched var people: ObservedQuery<Person>
    let log: ViewLog

    init(search: String, lowercased: Bool = false, log: ViewLog) {
        self.log = log
        if lowercased {
            _people = Fetched(sort: { $0.name.ascending() }, where: { $0.name.lowercased().hasPrefix(search) })
        } else {
            _people = Fetched(sort: { $0.name.ascending() }, where: { $0.name.hasPrefix(search) })
        }
    }

    var body: some View {
        let _ = log.query = people
        let _ = log.bodies.append(people.values.map(\.name))
        List {
            ForEach(people) { person in
                let _ = log.rows.insert(person.name)
                Text(person.name)
            }
        }
    }
}

private struct Parent: View {
    let model: Model
    var lowercased = false
    let log: ViewLog

    var body: some View {
        VStack {
            Text("\(model.other)")
            PeopleList(search: model.search, lowercased: lowercased, log: log)
        }
        .environment(\.store, model.store)
    }
}

/// Never reads any values itself.
private struct LazyPeople: View {
    @Fetched var people: ObservedQuery<Person>
    let log: ViewLog
    let usesList: Bool

    var body: some View {
        let _ = log.query = people
        let rows = ForEach(people) { person in
            let _ = log.rows.insert(person.name)
            Text(person.name).frame(height: 20)
        }
        if usesList {
            List { rows }
        } else {
            ScrollView { LazyVStack { rows } }
        }
    }
}

private struct Things: View {
    @Fetched(sort: { $0.name.descending() }, limit: 2) var things: ObservedQuery<Thing>
    @Fetched(matching: Filter { $0.name == "a" }) var matching: ObservedQuery<Thing>
    let log: ViewLog

    var body: some View {
        let _ = log.bodies.append(matching.values.map(\.name))
        VStack {
            ForEach(things) { thing in
                let _ = log.rows.insert(thing.name)
                Text(thing.name)
            }
        }
    }
}

@MainActor
@Suite(.serialized)
struct SwiftUITests {

    private func model(_ names: String...) async throws -> Model {
        let store = try Store(storing: Person.self, Thing.self)
        for (id, name) in names.enumerated() { try await store.save(Person(id: id, name: name)) }
        let model = Model()
        model.store = store
        return model
    }

    @Test
    func viewsUpdate() async throws {
        let model = try await model("Ann", "Bob"), log = ViewLog()
        let window = TestWindow(Parent(model: model, log: log))
        try await window.until { log.bodies.last == ["Ann", "Bob"] }
        try await window.until { log.rows == ["Ann", "Bob"] }
        #expect(log.bodies.first == [])

        try await model.store?.save(Person(id: 5, name: "Abe"))
        try await window.until { log.bodies.last == ["Abe", "Ann", "Bob"] && log.rows.contains("Abe") }

        // the same row, with a different value
        try await model.store?.save(Person(id: 5, name: "Abby"))
        try await window.until { log.bodies.last == ["Abby", "Ann", "Bob"] && log.rows.contains("Abby") }

        try await model.store?.deleteAll(Person.self)
        try await window.until { log.bodies.last == [] }
    }

    @Test
    func identicalResultsDoNotUpdateViews() async throws {
        let model = try await model("Ann"), log = ViewLog()
        let window = TestWindow(Parent(model: model, log: log))
        try await window.until { log.bodies.last == ["Ann"] }
        try await window.wait()
        let count = log.bodies.count
        try await model.store?.save(Person(id: 0, name: "Ann"))
        try await window.wait()
        #expect(log.bodies.count == count)
    }

    @Test
    func newArgumentsChangeTheQuery() async throws {
        let model = try await model("Ann", "Bob", "Abe"), log = ViewLog()
        let window = TestWindow(Parent(model: model, log: log))
        try await window.until { log.bodies.last == ["Abe", "Ann", "Bob"] }
        let query = try #require(log.query)

        model.search = "A"
        try await window.until { log.bodies.last == ["Abe", "Ann"] }
        model.search = "B"
        try await window.until { log.bodies.last == ["Bob"] }
        // it's the same query, and it showed its old values until it had new ones
        #expect(log.query === query)
        #expect(log.bodies.dropFirst().contains([]) == false)
    }

    @Test
    func theSameArgumentsDoNotChangeTheQuery() async throws {
        let model = try await model("Ann", "Bob"), log = ViewLog()
        let window = TestWindow(Parent(model: model, log: log))
        try await window.until { log.bodies.last == ["Ann", "Bob"] }
        let query = try #require(log.query)

        // the view's own change lasts
        query.limit = 1
        try await window.until { log.bodies.last == ["Ann"] }
        model.other += 1
        try await window.wait()
        #expect(query.limit == 1)
        #expect(log.bodies.last == ["Ann"])

        // until it's given something else
        model.search = "B"
        try await window.until { log.bodies.last == ["Bob"] }
        #expect(query.limit == nil)
    }

    @Test
    func filtersThatUseFunctions() async throws {
        let model = try await model("Ann", "Bob"), log = ViewLog()
        let window = TestWindow(Parent(model: model, lowercased: true, log: log))
        try await window.until { log.bodies.last == ["Ann", "Bob"] }
        model.search = "b"
        try await window.until { log.bodies.last == ["Bob"] }
        model.other += 1
        try await window.wait()
        let count = log.bodies.count
        // it doesn't keep starting over
        try await window.wait()
        #expect(log.bodies.count == count)
        #expect(log.bodies.last == ["Bob"])
    }

    @Test
    func changingTheStore() async throws {
        let model = try await model("Ann"), other = try await self.model("Bob"), log = ViewLog()
        let window = TestWindow(Parent(model: model, log: log))
        try await window.until { log.bodies.last == ["Ann"] }
        model.store = other.store
        try await window.until { log.bodies.last == ["Bob"] }
    }

    @Test
    func queriesStopWithTheirViews() async throws {
        let model = try await model("Ann"), log = ViewLog()
        let window = TestWindow(Parent(model: model, log: log))
        try await window.until { log.bodies.last == ["Ann"] }
        #expect(log.query != nil)
        window.window.contentView = nil
        try await window.until { log.query == nil }
    }

    @Test
    func valuesThatAreNotIdentifiable() async throws {
        let store = try Store(storing: Thing.self), log = ViewLog()
        for name in ["a", "b", "c"] { try await store.save(Thing(name: name)) }
        let window = TestWindow(Things(log: log).environment(\.store, store))
        try await window.until { log.rows == ["b", "c"] && log.bodies.last == ["a"] }
        try await store.save(Thing(name: "d"))
        try await window.until { log.rows == ["b", "c", "d"] }
    }

    @Test(arguments: [true, false])
    func rowsLoadAsTheyAppear(usesList: Bool) async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".db")
        defer {
            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: file.path + suffix) }
        }
        let store = try Store(storing: Person.self, location: .file(file)), log = ViewLog()
        _ = try await store.rows("WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 10000) INSERT INTO Q_Person (id, name) SELECT i, 'p' || i FROM n")

        let window = TestWindow(LazyPeople(log: log, usesList: usesList).environment(\.store, store))
        try await window.until { log.rows.count > 10 }
        try await window.wait(0.5)
        #expect(log.query?.values.count == 10_000)
        #expect(log.rows.count < 500)
        #expect((log.query?.values.results.rows.loadedBatches.count ?? 0) < 10)

        try await store.save(Person(id: 1, name: "first"))
        try await window.until { log.rows.contains("first") }
        #expect((log.query?.values.results.rows.loadedBatches.count ?? 0) < 10)
    }
}
