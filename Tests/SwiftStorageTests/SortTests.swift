//
//  SortTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

import Foundation
import Testing
@testable import SwiftStorage

/// Sorting, and fetching only some of what matches.
struct SortTests {

    private typealias PersonSort = SwiftStorage.Sort<FixPerson>

    /// Everyone's ids (in which `fetchAll` order is 1, 2, 3, 4), sorted.
    private func ids(@SortBuilder<FixPerson> _ sort: (Projection<FixPerson, FixPerson>) -> Array<PersonSort>) async throws -> Array<Int> {
        try await Fix.store().fetchAll(FixPerson.self, sort: sort).map(\.id)
    }

    private func sql(@SortBuilder<FixPerson> _ sort: (Projection<FixPerson, FixPerson>) -> Array<PersonSort>) throws -> Array<String> {
        let compiled = try FilterCompiler.compile(Filter(and: []), sort: PersonSort.sorts(sort), schema: try Schema(FixPerson.self))
        return try compiled.orderBy.map { try $0.sql() }
    }

    // MARK: - Generated SQL

    @Test
    func orderingTerms() throws {
        #expect(try sql { $0.name.ascending(); $0.score.descending(nils: .first) } == ["Q_FixPerson.name ASC", "Q_FixPerson.score DESC NULLS FIRST"])
        #expect(try sql { $0.score.ascending(nils: .last) } == ["Q_FixPerson.score ASC NULLS LAST"])
        #expect(try sql { _ in }.isEmpty)
    }

    @Test
    func theFilterAndTheSortShareJoins() throws {
        let compiled = try FilterCompiler.compile(Filter<FixPerson> { $0.address.city == "Boston" },
                                                  sort: PersonSort.sorts { [$0.address.street.ascending()] }, schema: try Schema(FixPerson.self))
        #expect(try compiled.from.sql().components(separatedBy: "JOIN").count == 3)
    }

    // MARK: - Order

    @Test
    func ascendingAndDescending() async throws {
        #expect(try await ids { $0.age.ascending() } == [2, 4, 1, 3])
        #expect(try await ids { $0.age.descending() } == [3, 1, 4, 2])
        #expect(try await ids { $0.height.descending() } == [4, 2, 3, 1])
        #expect(try await ids { $0.born.ascending() } == [3, 1, 4, 2])
        #expect(try await ids { $0.isActive.ascending() } == [2, 4, 1, 3])
    }

    @Test
    func textIsCaseSensitiveUnlessLowercased() async throws {
        #expect(try await ids { $0.name.ascending() } == [1, 3, 2, 4])
        #expect(try await ids { $0.name.lowercased().ascending() } == [1, 2, 3, 4])
    }

    @Test
    func laterSortsBreakTies() async throws {
        #expect(try await ids { $0.level.descending(); $0.age.ascending() } == [4, 1, 2, 3])
        #expect(try await ids { $0.level.descending(); $0.age.descending() } == [1, 4, 2, 3])
    }

    @Test
    func remainingTiesAreInFetchOrder() async throws {
        #expect(try await ids { $0.isActive.descending() } == [1, 3, 2, 4])
        #expect(try await ids { _ in } == [1, 2, 3, 4])
    }

    @Test
    func nils() async throws {
        // ben's score is nil
        #expect(try await ids { $0.score.ascending() } == [2, 4, 3, 1])
        #expect(try await ids { $0.score.descending() } == [1, 3, 4, 2])
        #expect(try await ids { $0.score.ascending(nils: .last) } == [4, 3, 1, 2])
        #expect(try await ids { $0.score.descending(nils: .first) } == [2, 1, 3, 4])
    }

    @Test
    func relationships() async throws {
        #expect(try await ids { $0.address.street.ascending() } == [4, 2, 3, 1])
        // nil for those with no pet
        #expect(try await ids { $0.pet.age.descending() } == [3, 1, 2, 4])
        #expect(try await ids { $0.scores["math"].ascending(nils: .last) } == [3, 1, 2, 4])
        #expect(try await ids { $0.codes.first.ascending(nils: .last) } == [4, 1, 3, 2])
    }

    @Test
    func calculations() async throws {
        #expect(try await ids { $0.pets.count.descending() } == [1, 3, 2, 4])
        #expect(try await ids { $0.pets.max(\.age).descending() } == [3, 1, 2, 4])
        #expect(try await ids { ($0.shoe * -1).ascending() } == [2, 3, 1, 4])
        #expect(try await ids { ($0.nickname ?? $0.name).ascending() } == [3, 1, 4, 2])
        #expect(try await ids { $0.name.count.ascending() } == [4, 1, 2, 3])
        #expect(try await ids { $0.referrers(\FixPerson.friends).count.descending() } == [1, 2, 3, 4])
        #expect(try await ids { p in (Stored(FixPerson.self).count { $0.age < p.age } as Projection<FixPerson, Int>).ascending() } == [2, 4, 1, 3])
    }

    @Test
    func buildingTheSort() async throws {
        for byAge in [true, false] {
            let expected = byAge ? [2, 4, 1, 3] : [1, 2, 3, 4]
            #expect(try await ids { if byAge { $0.age.ascending() } else { $0.id.ascending() } } == expected)
            #expect(try await ids { if byAge { $0.age.ascending() } } == expected)
        }
        #expect(try await ids { [$0.level.descending(), $0.age.ascending()] } == [4, 1, 2, 3])
        #expect(try await ids { p in for projection in [p.shoe, p.age] { projection.ascending() } } == [4, 1, 3, 2])
    }

    @Test
    func aSortBuiltAheadOfTime() async throws {
        let store = try await Fix.store()
        let p = Projection<FixPerson, FixPerson>()
        #expect(try await store.fetch(matching: p.isActive == true, sort: [p.age.descending()]).map(\.id) == [3, 1])
    }

    @Test
    func unsupportedSorts() throws {
        func error(@SortBuilder<FixPerson> _ sort: (Projection<FixPerson, FixPerson>) -> Array<PersonSort>) -> StoreError? {
            do { _ = try sql(sort); return nil } catch { return error as? StoreError }
        }
        for error in [error { $0.address.ascending() }, error { $0.pet.ascending() }, error { $0.pets.ascending() }, error { $0.pets.first.ascending() }, error { $0.ascending() }] {
            guard case .unsupportedKeyPath = error else { Issue.record("expected an error, got \(String(describing: error))"); continue }
        }
        guard case .unknownKeyPath = error({ $0.fullName.ascending() }) else { Issue.record("expected an error"); return }
    }

    // MARK: - Limit and offset

    @Test
    func limits() async throws {
        let store = try await Fix.store()
        #expect(try await store.fetchAll(FixPerson.self, limit: 2).map(\.id) == [1, 2])
        #expect(try await store.fetchAll(FixPerson.self, limit: 1).map(\.id) == [1])
        #expect(try await store.fetchAll(FixPerson.self, limit: 100).count == 4)
        #expect(try await store.fetchAll(FixPerson.self, limit: .max).count == 4)
    }

    @Test
    func offsets() async throws {
        let store = try await Fix.store()
        #expect(try await store.fetchAll(FixPerson.self, offset: 1).map(\.id) == [2, 3, 4])
        #expect(try await store.fetchAll(FixPerson.self, offset: 4).isEmpty)
        #expect(try await store.fetchAll(FixPerson.self, limit: 2, offset: 1).map(\.id) == [2, 3])
        #expect(try await store.fetchAll(FixPerson.self, limit: 2, offset: 3).map(\.id) == [4])
    }

    @Test
    func pagesCoverEverythingOnce() async throws {
        let store = try await Fix.store()
        var pages = Array<Int>()
        for offset in 0 ..< 4 {
            pages += try await store.fetchAll(FixPerson.self, sort: { $0.isActive.ascending() }, limit: 1, offset: offset).map(\.id)
        }
        #expect(pages == [2, 4, 1, 3])
    }

    @Test
    func withAFilter() async throws {
        let store = try await Fix.store()
        #expect(try await store.fetch(FixPerson.self, sort: { $0.age.descending() }, limit: 2) { $0.age < 60 }.map(\.id) == [1, 4])
        #expect(try await store.fetch(FixPerson.self, sort: { $0.age.descending() }, limit: 1, offset: 1) { $0.isActive }.map(\.id) == [1])
        #expect(try await store.fetch(FixPerson.self, sort: { ($0.age + 1).descending() }, limit: 1, offset: 1) { $0.age > 1 && $0.name != "x" }.map(\.id) == [1])
        #expect(try await store.fetch(FixPerson.self, limit: 1) { $0.pets.isEmpty }.map(\.id) == [2])
    }

    @Test
    func wholeValuesAreFetched() async throws {
        #expect(try await Fix.store().fetchAll(FixPerson.self, sort: { $0.age.descending() }, limit: 2) == [Fix.josé, Fix.ann])
    }

    @Test
    func typesWithoutAnIdentity() async throws {
        let cities = try await Fix.store().fetchAll(FixAddress.self, sort: { $0.city.descending() }).map(\.city)
        #expect(cities == cities.sorted(by: >) && cities.count >= 4)
    }

    @Test
    func typesMustBeStored() async throws {
        let store = try await Fix.store()
        do {
            _ = try await store.fetchAll(StoredTeam.self, limit: 1)
            Issue.record("expected an error")
        } catch {
            guard case .typeNotPartOfSchema = error else { Issue.record(error); return }
        }
    }

    // MARK: - The main actor

    @MainActor
    private final class Model {
        var minimumAge = 18
        var people = Array<FixPerson>()

        func load(_ store: Store) async throws {
            people = try await store.fetch(FixPerson.self, sort: { $0.age.ascending() }) { $0.age >= minimumAge }
            people += try await store.fetch(FixPerson.self) { $0.isActive }
            people += try await store.fetchAll(FixPerson.self, sort: { $0.age.ascending() }, limit: 1)
        }
    }

    @MainActor
    @Test
    func closuresCanUseMainActorState() async throws {
        let model = Model()
        try await model.load(try await Fix.store())
        #expect(model.people.map(\.id) == [4, 1, 3, 1, 3, 2])
    }
}

extension FixPerson {
    fileprivate var fullName: String { name }
}
