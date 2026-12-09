//
//  FetchedValuesTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import Synchronization
import Testing
@testable import SwiftStorage

struct PagePet: Equatable { var name: String? }

struct PagePerson: Identifiable, Equatable {
    var id: String
    var number: Int
    var score: Double?
    var name: String?
    var isActive = false
    var pet: PagePet?
    var tags = Array<String>()
}

struct FetchedValuesTests {

    private func store(_ count: Int = 25) async throws -> Store {
        let store = try Store(storing: PagePerson.self, LiveUnsendable.self, location: .memory)
        try await store.transaction { transaction in
            for n in 0 ..< count {
                // plenty of ties and nils
                try transaction.save(PagePerson(id: "\(n)", number: n, score: n % 3 == 0 ? nil : Double(n % 4) / 10,
                                                name: n % 5 == 0 ? nil : ["a", "B", "\u{e9}", "e\u{301}"][n % 4], isActive: n % 2 == 0,
                                                pet: n % 3 == 1 ? nil : PagePet(name: n % 2 == 0 ? nil : "pet \(n % 4)"),
                                                tags: Array(repeating: "t", count: n % 3)))
            }
        }
        return store
    }

    private func all<T>(_ values: FetchedValues<T>, pageSize: Int? = nil) async throws -> Array<T> {
        var values = values
        if let pageSize { values.pageSize = pageSize }
        var all = Array<T>()
        for try await value in values { all.append(value) }
        return all
    }

    // MARK: - Which values

    @Test(arguments: [1, 2, 7, 24, 25, 26, 100])
    func everyValueOnce(pageSize: Int) async throws {
        let store = try await store()
        #expect(try await all(store.values(PagePerson.self), pageSize: pageSize) == store.fetchAll(PagePerson.self))
    }

    @Test
    func noValues() async throws {
        let store = try await store(0)
        #expect(try await all(store.values(PagePerson.self)).isEmpty)
    }

    @Test
    func argumentsAreTheSameAsFetching() async throws {
        let store = try await store()
        func ids(_ values: FetchedValues<PagePerson>) async throws -> Array<Int> { try await all(values, pageSize: 2).map(\.number) }

        #expect(try await ids(store.values(sort: { $0.number.descending() }, limit: 3, offset: 1)) == [23, 22, 21])
        #expect(try await ids(store.values(where: { $0.number < 5 })) == [0, 1, 2, 3, 4])
        #expect(try await ids(store.values(sort: { $0.number.descending() }, limit: 2, where: { $0.number < 5 })) == [4, 3])
        #expect(try await ids(store.values(limit: 3, where: { $0.isActive })) == [0, 2, 4])
        #expect(try await ids(store.values(matching: Filter { $0.number > 20 }, sort: Sort.sorts { [$0.number.descending()] })) == [24, 23, 22, 21])
        #expect(try await ids(store.values(Fetch(limit: 2, offset: 23))) == [23, 24])
    }

    @Test(arguments: [1, 3, 4, 5, 25, 40], [0, 1, 4, 24, 25])
    func limitsAndOffsets(limit: Int, offset: Int) async throws {
        let store = try await store()
        let fetch = Fetch(PagePerson.self, sort: { $0.number.descending() }, limit: limit, offset: offset)
        #expect(try await all(store.values(fetch), pageSize: 4) == store.fetch(fetch))
    }

    private static let sorts: Array<Array<Sort<PagePerson>>> = [
        Sort.sorts { [$0.name.ascending()] },
        Sort.sorts { [$0.name.ascending(nils: .last)] },
        Sort.sorts { [$0.name.descending()] },
        Sort.sorts { [$0.name.descending(nils: .first)] },
        Sort.sorts { [$0.score.ascending(), $0.name.descending()] },
        Sort.sorts { [$0.score.descending(nils: .first), $0.name.ascending(nils: .last), $0.number.descending()] },
        Sort.sorts { [$0.pet.name.ascending(), $0.isActive.descending()] },
        Sort.sorts { [$0.tags.count.descending()] },
        Sort.sorts { [($0.name ?? "z").lowercased().ascending()] },
        Sort.sorts { [$0.id.descending()] },
    ]

    @Test(arguments: sorts.indices, [1, 2, 3, 10])
    func everySort(_ index: Int, pageSize: Int) async throws {
        let store = try await store()
        let fetch = Fetch(PagePerson.self, matching: Filter { $0.number != 3 || $0.isActive }, sort: Self.sorts[index])
        let expected = try await store.fetch(fetch)
        #expect(expected.count == 24)
        #expect(try await all(store.values(fetch), pageSize: pageSize) == expected)
    }

    // MARK: - Loading

    /// How many pages `body` loads.
    private func pages(of store: Store, _ body: () async throws -> Void) async throws -> Int {
        let count = Mutex(0)
        let tracer = await store.register { sql in
            if sql.hasPrefix("BEGIN") { count.withLock { $0 += 1 } }
        }
        try await body()
        await store.unregister(tracer)
        return count.withLock { $0 }
    }

    @Test
    func pagesAreLoadedAsTheyAreNeeded() async throws {
        let store = try await store()
        var values = store.values(PagePerson.self)
        values.pageSize = 10
        let sequence = values

        #expect(try await pages(of: store) { _ = sequence.makeAsyncIterator() } == 0)
        #expect(try await pages(of: store) { for try await value in sequence where value.number == 9 { break } } == 1)
        #expect(try await pages(of: store) { for try await value in sequence where value.number == 10 { break } } == 2)
        #expect(try await pages(of: store) { for try await _ in sequence { } } == 3)
    }

    @Test
    func iteratorsAreIndependent() async throws {
        let store = try await store(5)
        let values = store.values(PagePerson.self)
        var first = values.makeAsyncIterator()
        _ = try await first.next()
        var second = values.makeAsyncIterator()
        #expect(try await first.next()?.number == 1)
        #expect(try await second.next()?.number == 0)
    }

    @Test
    func nothingAfterTheEnd() async throws {
        let store = try await store(1)
        var iterator = store.values(PagePerson.self).makeAsyncIterator()
        #expect(try await iterator.next() != nil)
        #expect(try await iterator.next() == nil)
        try await store.save(PagePerson(id: "new", number: 99))
        #expect(try await iterator.next() == nil)
    }

    @MainActor @Test
    func fromAnActor() async throws {
        let store = try await store(3)
        try await store.save(LiveUnsendable(id: 1), LiveUnsendable(id: 2))
        var ids = Array<Int>()
        for try await value in store.values(LiveUnsendable.self) {
            MainActor.assertIsolated()
            ids.append(value.id)
        }
        #expect(ids == [1, 2])
        let names = store.values(PagePerson.self).map(\.number).filter { $0 > 0 }
        #expect(try await names.reduce(0, +) == 3)
    }

    // MARK: - Changes

    @Test
    func valuesThatDoNotChangeAreSeenOnce() async throws {
        let store = try await store()
        var values = store.values(PagePerson.self, sort: { $0.number.descending() })
        values.pageSize = 4

        var seen = Array<Int>()
        for try await value in values {
            seen.append(value.number)
            switch value.number {
                // this one has already been seen, which would throw off counting
                case 22: try await store.delete(value)
                case 20: try await store.save(PagePerson(id: "early", number: 1000), PagePerson(id: "late", number: -1))
                // the last one on its page
                case 17: try await store.delete(value)
                case 15: try await store.delete(PagePerson.self) { $0.number == 3 }
                default: break
            }
        }
        #expect(seen == (0 ..< 25).reversed().filter { $0 != 3 } + [-1])
    }

    @Test
    func deletingEverythingWhileIterating() async throws {
        let store = try await store()
        var values = store.values(PagePerson.self)
        values.pageSize = 4
        var count = 0
        for try await value in values {
            try await store.delete(value)
            count += 1
        }
        #expect(count == 25)
        #expect(try await store.count(of: PagePerson.self) == 0)
    }

    // MARK: - Stopping

    @Test
    func errorsAreThrownWhenIterating() async throws {
        let store = try await store(1)
        var iterator = store.values(SavePerson.self).makeAsyncIterator()
        await #expect {
            try await iterator.next()
        } throws: { error in
            if case .typeNotPartOfSchema(let type)? = error as? StoreError { return isEqual(type, SavePerson.self) }
            return false
        }
        #expect(try await iterator.next() == nil)
    }

    @Test
    func cancelling() async throws {
        let store = try await store()
        let task = Task {
            var values = store.values(PagePerson.self)
            values.pageSize = 10
            var count = 0
            do {
                for try await _ in values {
                    count += 1
                    if count == 5 { withUnsafeCurrentTask { $0?.cancel() } }
                }
            } catch {
                guard case .unknown(let cause)? = error as? StoreError else { return -1 }
                return cause is CancellationError ? count : -1
            }
            return -2
        }
        // the ones that were already loaded
        #expect(await task.value == 10)
    }
}
