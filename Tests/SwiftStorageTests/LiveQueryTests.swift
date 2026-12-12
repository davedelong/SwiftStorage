//
//  LiveQueryTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import SQLiteSyntax
import Observation
import Synchronization
import Testing
@testable import SwiftStorage

struct LivePerson: Identifiable, Equatable {
    var id: Int
    var name: String
    var isActive = true
    var number = 0
}
struct LiveBook: Identifiable {
    var id: Int
    var author: LivePerson
    var tags = Array<String>()
}
struct LiveOther: Identifiable { var id: Int }

struct LiveUnsendable: Identifiable { var id: Int }
@available(*, unavailable) extension LiveUnsendable: Sendable { }

/// Waits for something that's about to happen.
func until(isolation: isolated (any Actor)? = #isolation, _ comment: Comment? = nil, sourceLocation: SourceLocation = #_sourceLocation,
           _ condition: () async throws -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(10)
    while try await condition() == false {
        guard ContinuousClock.now < deadline else {
            Issue.record(comment ?? "It never happened", sourceLocation: sourceLocation)
            throw CancellationError()
        }
        try await Task.sleep(for: .milliseconds(1))
    }
}

/// Calls for each time something `body` reads is about to change.
final class ChangeCounter: Sendable {
    private let total = Mutex(0)
    var count: Int { total.withLock { $0 } }

    func track(_ body: () -> Void) {
        withObservationTracking(body) { [self] in total.withLock { $0 += 1 } }
    }
}

extension Store {
    /// How many live queries are up to date, and waiting for a change.
    var waiterCount: Int { notifier.waiterCount }

    /// Waits for this many live queries to be up to date.
    nonisolated func settle(_ queries: Int = 1, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        try await until("The queries never settled", sourceLocation: sourceLocation) { await waiterCount == queries }
    }

    /// Whether saving `value` makes a waiting query run again.
    func wakesQueries<T>(saving value: T) throws -> Bool {
        let before = waiterCount
        try save(value)
        return waiterCount != before
    }
}

@MainActor
struct LiveQueryTests {

    private let ann = LivePerson(id: 1, name: "Ann")
    private let bob = LivePerson(id: 2, name: "Bob", isActive: false)
    private let cat = LivePerson(id: 3, name: "Cat")

    private func store() async throws -> Store {
        let store = try Store(storing: LiveBook.self, LiveOther.self, location: .memory)
        try await store.save(cat, ann, bob)
        return store
    }

    // MARK: - First results

    @Test
    func resultsArriveLater() async throws {
        let store = try await store()
        let people = store.observeAll(LivePerson.self)
        #expect(people.isLoaded == false)
        #expect(people.values.isEmpty)
        #expect(people.values.isCurrent)
        #expect(people.error == nil)

        try await store.settle()
        #expect(people.isLoaded)
        #expect(people.values.map(\.name) == ["Ann", "Bob", "Cat"])
        #expect(people.error == nil)
    }

    @Test
    func creatingOneDoesNotObserveIt() async throws {
        // as a SwiftUI body that creates one would, which would otherwise run again when its first results arrive
        let store = try await store()
        let changes = ChangeCounter()
        var people: ObservedQuery<LivePerson>?
        changes.track { people = store.observeAll(LivePerson.self) }
        try await store.settle()
        #expect(people?.isLoaded == true)
        #expect(changes.count == 0)
    }

    @Test
    func emptyResults() async throws {
        let store = try await store()
        let others = store.observeAll(LiveOther.self)
        try await store.settle()
        #expect(others.isLoaded)
        #expect(others.values.isEmpty)
    }

    @Test
    func argumentsAreTheSameAsFetching() async throws {
        let store = try await store()
        let all = store.observe(LivePerson.self, sort: { $0.name.descending() }, limit: 1, offset: 1)
        let trailing: ObservedQuery<LivePerson> = store.observeAll { $0.name.descending() }
        let filtered = store.observe(LivePerson.self, sort: { $0.name.descending() }, limit: 1) { $0.name < "C" }
        let bool = store.observe(LivePerson.self) { $0.isActive }
        let matching = store.observe(matching: Filter<LivePerson> { $0.id > 1 }, sort: Sort.sorts { [$0.id.descending()] }, offset: 1)

        try await store.settle(5)
        #expect(all.values.map(\.id) == [2])
        #expect(trailing.values.map(\.id) == [3, 2, 1])
        #expect(filtered.values.map(\.id) == [2])
        #expect(bool.values.map(\.id) == [1, 3])
        #expect(matching.values.map(\.id) == [2])
    }

    // MARK: - Updates

    @Test
    func updatesAfterSavesAndDeletes() async throws {
        let store = try await store()
        let people = store.observe(LivePerson.self, sort: { $0.name.ascending() }) { $0.isActive }
        try await store.settle()
        #expect(people.values.map(\.name) == ["Ann", "Cat"])

        try await store.save(LivePerson(id: 4, name: "Abe"))
        try await store.settle()
        #expect(people.values.map(\.name) == ["Abe", "Ann", "Cat"])

        try await store.save(LivePerson(id: 1, name: "Dee"), LivePerson(id: 3, name: "Cat", isActive: false))
        try await store.settle()
        #expect(people.values.map(\.name) == ["Abe", "Dee"])

        try await store.delete(LivePerson(id: 4, name: "Abe"))
        try await store.settle()
        #expect(people.values.map(\.name) == ["Dee"])

        try await store.deleteAll(LivePerson.self)
        try await store.settle()
        #expect(people.values.isEmpty)
    }

    @Test
    func updatesWhenAReferencedValueChanges() async throws {
        let store = try await store()
        try await store.save(LiveBook(id: 1, author: ann))
        let books = store.observeAll(LiveBook.self)
        let byAnn = store.observe(LiveBook.self) { $0.author.name == "Ann" }
        try await store.settle(2)
        #expect(books.values.first?.author.name == "Ann")
        #expect(byAnn.values.count == 1)

        try await store.save(LivePerson(id: 1, name: "Anne"))
        try await store.settle(2)
        #expect(books.values.first?.author.name == "Anne")
        #expect(byAnn.values.isEmpty)
    }

    @Test
    func updatesWhenSomethingOnlyTheFilterReadsChanges() async throws {
        let store = try await store()
        let matches = store.observe(LivePerson.self) { person in Stored(LiveOther.self).contains { $0.id == person.id } }
        try await store.settle()
        #expect(matches.values.isEmpty)

        try await store.save(LiveOther(id: 2))
        try await store.settle()
        #expect(matches.values.map(\.name) == ["Bob"])
    }

    @Test
    func unrelatedChangesDoNotRunItAgain() async throws {
        let store = try await store()
        let people = store.observeAll(LivePerson.self)
        try await store.settle()
        #expect(try await store.wakesQueries(saving: LiveOther(id: 1)) == false)
        #expect(try await store.wakesQueries(saving: ann) == false)
        #expect(try await store.wakesQueries(saving: LivePerson(id: 1, name: "Anne")))
        try await store.settle()
        // saving a book saves its author
        #expect(try await store.wakesQueries(saving: LiveBook(id: 1, author: ann)))
        #expect(people.values.isCurrent)
    }

    @Test
    func failedSavesDoNotRunItAgain() async throws {
        struct Unstored { var x = 1 }
        let store = try await store()
        let people = store.observeAll(LivePerson.self)
        try await store.settle()
        await #expect(throws: StoreError.self) { try await store.save(LivePerson(id: 9, name: "Zed"), Unstored()) }
        #expect(await store.waiterCount == 1)
        #expect(people.values.count == 3)
    }

    @Test
    func changesWhileItsActorIsBusyBecomeOneUpdate() async throws {
        let store = try await store()
        let people = store.observeAll(LivePerson.self)
        try await store.settle()

        let runs = Mutex(0)
        let tracer = store.trace { sql in
            if sql.hasPrefix("BEGIN DEFERRED") { runs.withLock { $0 += 1 } }
        }
        // keeps the main actor busy until everything's saved
        let saved = DispatchSemaphore(value: 0)
        Task.detached {
            for id in 10 ..< 60 { try? await store.save(LivePerson(id: id, name: "\(id)")) }
            saved.signal()
        }
        waitSynchronously(saved)
        try await store.settle()
        store.unregister(tracer)

        #expect(people.values.count == 53)
        // one that started during the saves, and one after it was delivered
        #expect(runs.withLock { $0 } <= 2)
    }

    private func waitSynchronously(_ semaphore: DispatchSemaphore) {
        semaphore.wait()
    }

    @Test
    func manyQueries() async throws {
        let store = try await store()
        let queries = (1 ... 20).map { limit in store.observe(LivePerson.self, limit: limit) }
        try await store.settle(20)
        for id in 4 ... 25 { try await store.save(LivePerson(id: id, name: "\(id)")) }
        try await store.settle(20)
        #expect(queries.map(\.values.count) == Array(1 ... 20))
    }

    // MARK: - Observation

    @Test
    func changesAreObservable() async throws {
        let store = try await store()
        let people = store.observeAll(LivePerson.self)
        let values = ChangeCounter(), isLoaded = ChangeCounter(), error = ChangeCounter()
        values.track { _ = people.values }
        isLoaded.track { _ = people.isLoaded }
        error.track { _ = people.error }
        try await store.settle()
        #expect(values.count == 1)
        #expect(isLoaded.count == 1)
        #expect(error.count == 0)

        values.track { _ = people.values }
        isLoaded.track { _ = people.isLoaded }
        try await store.save(LivePerson(id: 4, name: "Dee"))
        try await store.settle()
        #expect(values.count == 2)
        #expect(isLoaded.count == 1)
        #expect(error.count == 0)
    }

    // MARK: - Values

    @Test
    func valuesAreACollection() async throws {
        let store = try await store()
        let people = store.observeAll(LivePerson.self)
        try await store.settle()
        let values = people.values

        #expect(values.count == 3)
        #expect(values.indices == 0 ..< 3)
        #expect(values[1] == bob)
        #expect(values.first == ann)
        #expect(values.last == cat)
        #expect(Array(values) == [ann, bob, cat])
        #expect(values.reversed().map(\.id) == [3, 2, 1])
        #expect(Array(values[1...]) == [bob, cat])
        #expect(values.filter(\.isActive) == [ann, cat])
        #expect(values.firstIndex(of: cat) == 2)
        var ids = Array<Int>()
        for person in values { ids.append(person.id) }
        #expect(ids == [1, 2, 3])
    }

    @Test
    func valuesNeverChange() async throws {
        let store = try await store()
        let people = store.observeAll(LivePerson.self)
        try await store.settle()
        let old = people.values

        try await store.deleteAll(LivePerson.self)
        try await store.settle()
        #expect(people.values.isEmpty)
        #expect(Array(old) == [ann, bob, cat])
    }

    @Test
    func unreadableValuesThrowInternally() async throws {
        let store = try await store()
        try await store.save(LiveBook(id: 1, author: ann))
        try await store.execute("DELETE FROM Q_LiveBook_author")
        let books = store.observeAll(LiveBook.self)
        try await store.settle()
        #expect(books.values.count == 1)
        #expect(throws: StoreError.self) { try books.values.results.value(at: 0) }
    }

    // MARK: - isCurrent

    @Test
    func replacedValuesAreNotCurrent() async throws {
        let store = try await store()
        let people = store.observeAll(LivePerson.self)
        let empty = people.values
        try await store.settle()
        #expect(empty.isCurrent == false)

        let old = people.values
        let copy = old
        #expect(old.isCurrent)
        let changes = ChangeCounter()
        changes.track { _ = old.isCurrent }

        try await store.save(LivePerson(id: 4, name: "Dee"))
        try await store.settle()
        #expect(old.isCurrent == false)
        #expect(copy.isCurrent == false)
        #expect(people.values.isCurrent)
        #expect(changes.count == 1)
    }

    @Test
    func valuesAreNotCurrentOnceTheirQueryIsGone() async throws {
        let store = try await store()
        var people: ObservedQuery<LivePerson>? = store.observeAll(LivePerson.self)
        try await store.settle()
        let values = try #require(people?.values)
        let changes = ChangeCounter()
        changes.track { _ = values.isCurrent }
        #expect(values.isCurrent)

        people = nil
        #expect(values.isCurrent == false)
        #expect(changes.count == 1)
        #expect(Array(values) == [ann, bob, cat])
    }

    // MARK: - Identical results

    /// Whether `people` gets new values after `change`.
    private func isReplaced<T>(_ query: ObservedQuery<T>, in store: Store, by change: () async throws -> Void) async throws -> Bool {
        let values = query.values, changes = ChangeCounter()
        changes.track {
            _ = query.values
            _ = query.error
            _ = query.isLoaded
            _ = values.isCurrent
        }
        try await change()
        try await store.settle()
        #expect((changes.count > 0) == (values.isCurrent == false))
        return changes.count > 0
    }

    @Test
    func savingTheSameValues() async throws {
        let store = try await store()
        let people = store.observeAll(LivePerson.self)
        try await store.settle()
        #expect(try await isReplaced(people, in: store) { try await store.save(ann) } == false)
        #expect(try await isReplaced(people, in: store) { try await store.save(LiveBook(id: 1, author: bob)) } == false)
        #expect(try await isReplaced(people, in: store) { try await store.save(LivePerson(id: 1, name: "Anne")) })
        #expect(try await isReplaced(people, in: store) { try await store.save(LivePerson(id: 1, name: "Anne")) } == false)
        #expect(try await isReplaced(people, in: store) { try await store.save(LivePerson(id: 4, name: "Dee")) })
        #expect(try await isReplaced(people, in: store) { try await store.delete(LivePerson(id: 4, name: "Dee")) })
    }

    @Test
    func changesOutsideTheLimit() async throws {
        let store = try await store()
        let people = store.observe(LivePerson.self, limit: 2)
        try await store.settle()
        #expect(try await isReplaced(people, in: store) { try await store.delete(cat) } == false)
        #expect(try await isReplaced(people, in: store) { try await store.save(LivePerson(id: 9, name: "Zed")) } == false)
        #expect(try await isReplaced(people, in: store) { try await store.delete(ann) })
    }

    @Test
    func savingTheSameComplicatedValues() async throws {
        struct Note { var text: String; var tags: Set<String> = [] }
        struct Page: Identifiable {
            var id: Int
            var cover: Note? = Note(text: "cover", tags: ["x", "y"])
            var notes = [Note(text: "a", tags: ["1", "2", "3"]), Note(text: "b"), Note(text: "a", tags: ["1", "2", "3"])]
            var named = ["one": Note(text: "1"), "two": Note(text: "2"), "three": Note(text: "3")]
            var tags: Set = ["a", "b", "c", "d", "e"]
            var ratings = ["x": 1, "y": 2, "z": 3]
            var order = [3, 1, 2, 1]
            var author = LivePerson(id: 1, name: "Ann")
            var sequels = Array<Page>()
        }
        let store = try Store(storing: Page.self, location: .memory)
        let page = Page(id: 1, sequels: [Page(id: 2)])
        try await store.save(page)
        let pages = store.observeAll(Page.self)
        try await store.settle()
        #expect(pages.values[0].notes[2].tags == ["1", "2", "3"])

        for _ in 0 ..< 5 {
            #expect(try await isReplaced(pages, in: store) { try await store.save(page) } == false)
        }

        let edits: Array<(inout Page) -> Void> = [
            { $0.cover?.text = "back" },
            { $0.cover?.tags = ["x"] },
            { $0.cover = nil },
            { $0.notes[1].text = "c" },
            { $0.notes.swapAt(0, 1) },
            { $0.notes[0].tags.insert("4") },
            { $0.notes.removeLast() },
            { $0.named["one"]?.text = "uno" },
            { $0.named["four"] = $0.named.removeValue(forKey: "two") },
            { $0.tags.remove("a") },
            { $0.ratings["x"] = 5 },
            { $0.ratings["w"] = 5 },
            { $0.order.swapAt(0, 1) },
            { $0.author.name = "Anne" },
            { $0.sequels[0].notes[0].text = "z" },
            { $0.sequels = [] },
        ]
        for (index, edit) in edits.enumerated() {
            var edited = page
            edit(&edited)
            let saved = edited
            #expect(try await isReplaced(pages, in: store) { try await store.save(saved) }, "Edit \(index)")
            #expect(try await isReplaced(pages, in: store) { try await store.save(saved) } == false, "Edit \(index)")
            #expect(try await isReplaced(pages, in: store) { try await store.save(page) }, "Edit \(index)")
        }
    }

    @Test
    func identicalResultsClearAnError() async throws {
        let store = try await store()
        let people = store.observe(LivePerson.self) { _ in .sql { .function("abs", .arguments(expressions: [.column("number")]), nil, nil) >= 0 } }
        try await store.settle()
        let values = people.values
        try await store.save(LivePerson(id: 4, name: "Dee", number: .min))
        try await store.settle()
        #expect(people.error != nil)
        try await store.delete(LivePerson(id: 4, name: "Dee"))
        try await store.settle()
        #expect(people.error == nil)
        #expect(values.isCurrent)
    }

    @Test
    func changingToAFilterWithTheSameResults() async throws {
        let store = try await store()
        let people = store.observe(LivePerson.self) { $0.id == 1 }
        try await store.settle()
        let values = people.values
        people.setFilter { $0.name == "Ann" }
        try await Task.sleep(for: .milliseconds(20))
        try await store.settle()
        #expect(values.isCurrent)
        try await store.save(LivePerson(id: 5, name: "Ann"))
        try await store.settle()
        #expect(people.values.count == 2)
    }

    @Test
    func valuesThatAreNotIdentifiable() async throws {
        let store = try Store(storing: ChangeNote.self, location: .memory)
        try await store.save(ChangeNote(text: "a"))
        let notes = store.observeAll(ChangeNote.self)
        try await store.settle()
        #expect(try await isReplaced(notes, in: store) { try await store.save(ChangeNote(text: "a")) })
        #expect(notes.values.count == 2)
    }

    // MARK: - Changing the query

    @Test
    func changingTheFilter() async throws {
        let store = try await store()
        let people = store.observe(LivePerson.self) { $0.name == "Ann" }
        try await store.settle()
        #expect(people.values.map(\.name) == ["Ann"])

        people.setFilter { $0.name >= "B" }
        let old = people.values
        // until there are new ones
        #expect(old.map(\.name) == ["Ann"])
        #expect(old.isCurrent)
        #expect(people.isLoaded)
        try await until { old.isCurrent == false }
        #expect(people.values.map(\.name) == ["Bob", "Cat"])

        people.setFilter { $0.isActive }
        try await until { people.values.map(\.name) == ["Ann", "Cat"] }
        people.filter = Filter { $0.id == 2 }
        try await until { people.values.map(\.name) == ["Bob"] }

        // it keeps up with the new filter's tables, and only runs once
        try await store.settle()
        people.setFilter { person in Stored(LiveOther.self).contains { $0.id == person.id } }
        try await until { people.values.isEmpty }
        try await store.settle()
        try await store.save(LiveOther(id: 3))
        try await store.settle()
        #expect(people.values.map(\.name) == ["Cat"])
    }

    @Test
    func changingTheSort() async throws {
        let store = try await store()
        let people = store.observeAll(LivePerson.self)
        try await store.settle()
        people.setSort { $0.name.descending() }
        try await until { people.values.map(\.id) == [3, 2, 1] }
        people.sort = []
        try await until { people.values.map(\.id) == [1, 2, 3] }
        people.setSort {
            $0.isActive.ascending()
            $0.name.descending()
        }
        try await until { people.values.map(\.id) == [2, 3, 1] }
    }

    @Test
    func changingTheLimitAndOffset() async throws {
        let store = try await store()
        let people = store.observe(LivePerson.self, limit: 1)
        try await store.settle()
        #expect(people.values.map(\.id) == [1])
        people.limit = 2
        try await until { people.values.map(\.id) == [1, 2] }
        people.offset = 1
        try await until { people.values.map(\.id) == [2, 3] }
        people.limit = nil
        people.offset = 0
        try await until { people.values.map(\.id) == [1, 2, 3] }
        try await store.settle()
    }

    @Test
    func changingToTheSameLimitAndOffset() async throws {
        let store = try await store()
        let people = store.observe(LivePerson.self, limit: 2, offset: 1)
        try await store.settle()
        let values = people.values
        people.limit = 2
        people.offset = 1
        try await Task.sleep(for: .milliseconds(20))
        #expect(values.isCurrent)
    }

    @Test
    func onlyTheLastChangeMatters() async throws {
        let store = try await store()
        let people = store.observeAll(LivePerson.self)
        for id in 0 ... 100 { people.setFilter { $0.id == id % 4 } }
        people.setFilter { $0.id == 3 }
        try await until { people.isLoaded }
        #expect(people.values.map(\.id) == [3])
        try await store.settle()

        for id in [1, 2, 3, 1] {
            people.setFilter { $0.id == id }
            try await Task.sleep(for: .microseconds(Int.random(in: 0 ..< 500)))
        }
        people.setFilter { $0.id == 2 }
        try await until { people.values.map(\.id) == [2] }
        try await store.settle()
        #expect(people.values.map(\.id) == [2])
    }

    @Test
    func theyAreObservable() async throws {
        let store = try await store()
        let people = store.observeAll(LivePerson.self)
        let changes = ChangeCounter()
        changes.track { _ = people.filter }
        changes.track { _ = people.sort }
        changes.track { _ = people.limit }
        changes.track { _ = people.offset }
        people.setFilter { $0.isActive }
        people.setSort { $0.name.ascending() }
        people.limit = 5
        people.offset = 5
        #expect(changes.count == 4)
    }

    @Test
    func changingTheQuery() async throws {
        let store = try await store()
        let people = store.observe(Query(LivePerson.self, sort: { $0.name.descending() }, limit: 2))
        try await store.settle()
        #expect(people.values.map(\.id) == [3, 2])
        #expect(people.limit == 2)

        // everything at once
        let changes = ChangeCounter()
        changes.track { _ = people.query }
        people.query = Query(limit: 1, offset: 1) { $0.isActive }
        #expect(changes.count == 1)
        #expect(people.limit == 1 && people.offset == 1 && people.sort.isEmpty)
        try await until { people.values.map(\.id) == [3] }

        people.query.limit = nil
        people.query.offset = 0
        people.query.setSort { $0.name.descending() }
        try await until { people.values.map(\.id) == [3, 1] }
        people.query.setFilter { $0.id < 3 }
        try await until { people.values.map(\.id) == [2, 1] }
        people.setFilter { $0.id == 2 }
        try await until { people.values.map(\.id) == [2] }
    }

    @Test
    func changingToAndFromAnInvalidFilter() async throws {
        let store = try await store()
        let people = store.observeAll(LivePerson.self)
        try await store.settle()

        people.setFilter { _ in .sql { .column("nonsense") == 1 } }
        try await until { people.error != nil }
        #expect(people.values.count == 3)
        #expect(people.values.isCurrent)
        try await store.settle(0)

        people.setFilter { $0.id == 1 }
        try await store.settle()
        #expect(people.error == nil)
        #expect(people.values.count == 1)
    }

    // MARK: - Errors

    @Test
    func typesOutsideTheSchema() async throws {
        struct Unstored { var x = 1 }
        let store = try await store()
        let query = store.observeAll(Unstored.self)
        try await until { query.error != nil }
        guard case .typeNotPartOfSchema = query.error else { Issue.record("Wrong error: \(String(describing: query.error))"); return }
        #expect(query.isLoaded == false)
        #expect(query.values.isEmpty)
        #expect(query.values.isCurrent)
    }

    @Test
    func invalidFilters() async throws {
        let store = try await store()
        let query = store.observe(LivePerson.self) { _ in .sql { .column("nonsense") == 1 } }
        let changes = ChangeCounter()
        changes.track { _ = query.error }
        try await until { query.error != nil }
        #expect(changes.count == 1)
        // there's no point in trying again
        #expect(await store.waiterCount == 0)
    }

    @Test
    func valuesStayAfterAnError() async throws {
        let store = try await store()
        let people = store.observe(LivePerson.self) { _ in .sql { .function("abs", .arguments(expressions: [.column("number")]), nil, nil) >= 0 } }
        try await store.settle()
        #expect(people.values.count == 3)

        // which has no absolute value
        try await store.save(LivePerson(id: 4, name: "Dee", number: .min))
        try await store.settle()
        guard case .sqlite = people.error else { Issue.record("Wrong error: \(String(describing: people.error))"); return }
        #expect(people.values.count == 3)
        #expect(people.values.isCurrent)
        #expect(people.isLoaded)

        try await store.save(LivePerson(id: 4, name: "Dee", number: 4))
        try await store.settle()
        #expect(people.error == nil)
        #expect(people.values.count == 4)
    }

    @Test
    func errorsBeforeTheFirstResults() async throws {
        let store = try await store()
        try await store.save(LivePerson(id: 4, name: "Dee", number: .min))
        let people = store.observe(LivePerson.self) { _ in .sql { .function("abs", .arguments(expressions: [.column("number")]), nil, nil) >= 0 } }
        try await store.settle()
        #expect(people.error != nil)
        #expect(people.isLoaded == false)

        try await store.delete(LivePerson(id: 4, name: "Dee"))
        try await store.settle()
        #expect(people.error == nil)
        #expect(people.isLoaded)
        #expect(people.values.count == 3)
    }

    // MARK: - Lifetime

    @Test
    func stopsWhenDeallocated() async throws {
        let store = try await store()
        var people: ObservedQuery<LivePerson>? = store.observeAll(LivePerson.self)
        weak let weakPeople = people
        try await store.settle()

        people = nil
        #expect(weakPeople == nil)
        try await store.settle(0)
    }

    @Test
    func canBeDeallocatedBeforeItLoads() async throws {
        let store = try await store()
        for _ in 0 ..< 100 { _ = store.observeAll(LivePerson.self) }
        try await store.settle(0)
        try await store.save(ann)
        #expect(await store.waiterCount == 0)
    }

    @Test
    func keepsItsStoreUntilDeallocated() async throws {
        var store: Store? = try await store()
        weak let weakStore = store
        var people: ObservedQuery<LivePerson>? = store?.observeAll(LivePerson.self)
        try await store?.settle()
        store = nil
        #expect(weakStore != nil)
        #expect(people?.values.count == 3)

        people = nil
        try await until { weakStore == nil }
    }

    // MARK: - Other actors

    private actor Owner {
        private var people: ObservedQuery<LivePerson>?
        private var unsendable: ObservedQuery<LiveUnsendable>?

        func start(_ store: Store) {
            people = store.observeAll(LivePerson.self)
            unsendable = store.observeAll(LiveUnsendable.self)
        }

        var names: Array<String> { people?.values.map(\.name) ?? [] }
        var unsendableIDs: Array<Int> { unsendable?.values.map(\.id) ?? [] }
    }

    @Test
    func otherActorsAndUnsendableTypes() async throws {
        let store = try Store(storing: LivePerson.self, LiveUnsendable.self, location: .memory)
        try await store.save(ann)
        let owner = Owner()
        await owner.start(store)
        try await store.settle(2)
        #expect(await owner.names == ["Ann"])
        #expect(await owner.unsendableIDs == [])

        try await store.save(LiveUnsendable(id: 5))
        try await store.save(bob)
        try await store.settle(2)
        #expect(await owner.names == ["Ann", "Bob"])
        #expect(await owner.unsendableIDs == [5])
    }

    @Test
    func doesNotKeepItsActorAlive() async throws {
        let store = try Store(storing: LivePerson.self, LiveUnsendable.self, location: .memory)
        var owner: Owner? = Owner()
        await owner?.start(store)
        weak let weakOwner = owner
        try await store.settle(2)
        owner = nil
        try await until { weakOwner == nil }
        try await store.settle(0)
    }

    // MARK: - Waiting

    @Test
    func waitingForAChangeThatAlreadyHappened() async throws {
        let store = try await store()
        // returns right away
        await store.notifier.waitForChange(to: ["Q_LivePerson"], after: 0)
        await Task { await store.notifier.waitForChange(to: ["Q_LiveOther"], after: 0) }.cancelAndWait()
        #expect(await store.waiterCount == 0)
    }
}

extension Task where Failure == Never {
    fileprivate func cancelAndWait() async {
        cancel()
        _ = await value
    }
}
