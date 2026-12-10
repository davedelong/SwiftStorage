//
//  StoredFilterTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

import Foundation
import Testing
@testable import SwiftStorage

struct StoredTeam: Identifiable, Equatable {
    let id: Int
    var name: String
    var captain: StoredPlayer
    var coach: StoredPlayer? = nil
    var bench = Array<StoredPlayer>()
    var fans = Set<StoredPlayer>()
    var positions = Dictionary<String, StoredPlayer>()
    var address = FixAddress()
    var offices = Array<FixAddress>()
}

struct StoredPlayer: Identifiable, Hashable {
    let id: Int
    var name: String
}

/// Inverse relationships, and subqueries over everything stored.
struct StoredFilterTests {

    private static let players = ["Al", "Bo", "Cy", "Di", "Ed", "Flo"].enumerated().map { StoredPlayer(id: $0 + 1, name: $1) }
    private static let reds = StoredTeam(id: 1, name: "Reds", captain: players[0], coach: players[1], bench: [players[2], players[2], players[3]],
                                         fans: [players[4]], positions: ["goal": players[0], "wing": players[0]], address: FixAddress(street: "A", city: "Rome"),
                                         offices: [FixAddress(street: "B", city: "Oslo")])
    private static let blues = StoredTeam(id: 2, name: "Blues", captain: players[1], bench: [players[2]], fans: [players[0], players[4]],
                                          positions: ["goal": players[3]], address: FixAddress(street: "C", city: "Lima"))
    private static let teams = [reds, blues]

    private func store() async throws -> Store {
        let store = try Store(schema: try Schema(StoredTeam.self), location: .memory)
        try await store.save(Self.reds, Self.blues, Self.players[5])
        return store
    }

    /// Checks `filter` and its negation against Swift, and returns the matches' names.
    private func check(_ filter: (Projection<StoredPlayer, StoredPlayer>) -> SwiftStorage.Filter<StoredPlayer>, swift: (StoredPlayer) -> Bool,
                       sourceLocation: SourceLocation = #_sourceLocation) async throws -> Array<String> {
        let store = try await store()
        let found = try await store.fetch(StoredPlayer.self) { filter($0) }
        #expect(found == Self.players.filter(swift), sourceLocation: sourceLocation)
        let others = try await store.fetch(StoredPlayer.self) { !filter($0) }
        #expect(others == Self.players.filter { swift($0) == false }, "negated", sourceLocation: sourceLocation)
        return found.map(\.name)
    }

    // MARK: - Inverse relationships

    @Test
    func referrersAreASubquery() throws {
        let schema = try Schema(StoredTeam.self)
        let compiled = try FilterCompiler.compile(Filter<StoredPlayer> { $0.referrers(\StoredTeam.bench).contains { $0.name == "Reds" } }, schema: schema)
        #expect(try compiled.from.sql() == "Q_StoredPlayer")
        #expect(try compiled.condition.sql() == "EXISTS ( SELECT 1 FROM Q_StoredTeam AS t2 WHERE t2.id IN ( SELECT j1.owner FROM Q_StoredTeam_bench AS j1 WHERE j1.value == Q_StoredPlayer.id ) AND t2.name IS ?1 )")
        #expect(compiled.bindings == [.text("Reds")])
    }

    @Test
    func everyKindOfRelationship() async throws {
        #expect(try await check({ !$0.referrers(\StoredTeam.captain).isEmpty }, swift: { p in Self.teams.contains { $0.captain == p } }) == ["Al", "Bo"])
        #expect(try await check({ !$0.referrers(\StoredTeam.coach).isEmpty }, swift: { p in Self.teams.contains { $0.coach == p } }) == ["Bo"])
        #expect(try await check({ !$0.referrers(\StoredTeam.bench).isEmpty }, swift: { p in Self.teams.contains { $0.bench.contains(p) } }) == ["Cy", "Di"])
        #expect(try await check({ !$0.referrers(\StoredTeam.fans).isEmpty }, swift: { p in Self.teams.contains { $0.fans.contains(p) } }) == ["Al", "Ed"])
        #expect(try await check({ !$0.referrers(\StoredTeam.positions).isEmpty }, swift: { p in Self.teams.contains { $0.positions.values.contains(p) } }) == ["Al", "Di"])
    }

    @Test
    func referrersCanBeFiltered() async throws {
        #expect(try await check({ $0.referrers(\StoredTeam.fans).contains { $0.name == "Reds" } },
                                swift: { p in Self.teams.contains { $0.fans.contains(p) && $0.name == "Reds" } }) == ["Ed"])
        #expect(try await check({ $0.referrers(\StoredTeam.fans).contains { $0.captain.name == "Bo" && $0.address.city == "Lima" } },
                                swift: { p in Self.teams.contains { $0.fans.contains(p) && $0.captain.name == "Bo" } }) == ["Al", "Ed"])
        #expect(try await check({ $0.referrers(\StoredTeam.fans).allSatisfy { $0.name == "Blues" } },
                                swift: { p in Self.teams.filter { $0.fans.contains(p) }.allSatisfy { $0.name == "Blues" } }) == ["Al", "Bo", "Cy", "Di", "Flo"])
        #expect(try await check({ $0.referrers(\StoredTeam.bench).contains(Self.blues) }, swift: { Self.blues.bench.contains($0) }) == ["Cy"])
    }

    @Test
    func eachReferrerCountsOnce() async throws {
        // the Reds' bench has Cy twice
        #expect(try await check({ $0.referrers(\StoredTeam.bench).count == 2 }, swift: { p in Self.teams.count { $0.bench.contains(p) } == 2 }) == ["Cy"])
        #expect(try await check({ $0.referrers(\StoredTeam.positions).count == 1 }, swift: { p in Self.teams.count { $0.positions.values.contains(p) } == 1 }) == ["Al", "Di"])
        #expect(try await check({ $0.referrers(\StoredTeam.fans).count { $0.name == "Blues" } == 1 },
                                swift: { p in Self.teams.count { $0.fans.contains(p) && $0.name == "Blues" } == 1 }) == ["Al", "Ed"])
        #expect(try await check({ $0.referrers(\StoredTeam.fans).sum(\.id) == 3 }, swift: { p in Self.teams.filter { $0.fans.contains(p) }.map(\.id).reduce(0, +) == 3 }) == ["Ed"])
    }

    @Test
    func theOuterValueIsInScope() async throws {
        #expect(try await check({ p in p.referrers(\StoredTeam.fans).contains { $0.captain.id < p.id } },
                                swift: { p in Self.teams.contains { $0.fans.contains(p) && $0.captain.id < p.id } }) == ["Ed"])
        #expect(try await check({ p in p.referrers(\StoredTeam.captain).contains { $0.positions.values.contains(p) } },
                                swift: { p in Self.teams.contains { $0.captain == p && $0.positions.values.contains(p) } }) == ["Al"])
    }

    @Test
    func referrersOfReferrers() async throws {
        let found = try await Fix.check({ $0.referrers(\FixPerson.friends).contains { $0.name == "José" } },
                                        swift: { p in Fix.josé.friends.contains { $0.id == p.id } })
        #expect(found == ["Ann", "ben"])
        let store = try await Fix.store()
        let pets = try await store.fetch(FixPet.self) { $0.referrers(\FixPerson.pets).contains { !$0.referrers(\FixPerson.friends).isEmpty } }
        #expect(pets.map(\.name) == ["Rex", "Tom"])
    }

    @Test
    func referrersOfARelationship() async throws {
        let store = try await store()
        // teams whose captain coaches some team
        #expect(try await store.fetch(StoredTeam.self) { !$0.captain.referrers(\StoredTeam.coach).isEmpty } == [Self.blues])
        // a nil relationship has no referrers
        #expect(try await store.fetch(StoredTeam.self) { !$0.coach.referrers(\StoredTeam.coach).isEmpty } == [Self.reds])
        #expect(try await store.fetch(StoredTeam.self) { $0.coach.referrers(\StoredTeam.coach).isEmpty } == [Self.blues])
        // a collection's elements
        #expect(try await store.fetch(StoredTeam.self) { $0.fans.contains { !$0.referrers(\StoredTeam.captain).isEmpty } } == [Self.blues])
    }

    @Test
    func valuesThatAreNotIdentifiable() async throws {
        let store = try await store()
        let found = try await store.fetch(FixAddress.self) { $0.referrers(\StoredTeam.address).contains { $0.name == "Reds" } }
        #expect(found == [FixAddress(street: "A", city: "Rome")])
        let offices = try await store.fetch(FixAddress.self) { !$0.referrers(\StoredTeam.offices).isEmpty }
        #expect(offices == [FixAddress(street: "B", city: "Oslo")])
    }

    @Test
    func unsupportedReferrers() async throws {
        let store = try await store()
        // a primitive isn't referred to
        await #expect(throws: StoreError.self) { try await store.fetch(StoredPlayer.self) { $0.name.referrers(\StoredTeam.name).isEmpty } }
        // not in the schema
        await #expect(throws: StoreError.self) { try await store.fetch(StoredPlayer.self) { $0.referrers(\UnstoredTeam.captain).isEmpty } }
        // in no particular order, so there's no first
        await #expect(throws: StoreError.self) { try await store.fetch(StoredPlayer.self) { $0.referrers(\StoredTeam.bench).first.name == "Reds" } }
        // computed
        await #expect(throws: StoreError.self) { try await store.fetch(StoredPlayer.self) { $0.referrers(\StoredTeam.leader).isEmpty } }
    }

    // MARK: - Subqueries

    @Test
    func subqueries() async throws {
        #expect(try await Fix.check({ p in Stored(FixPerson.self).contains { $0.age > p.age } }, swift: { p in Fix.everyone.contains { $0.age > p.age } }) == ["Ann", "ben", "👨‍👩‍👧"])
        #expect(try await Fix.check({ p in Stored(FixPerson.self).allSatisfy { $0.age <= p.age } }, swift: { p in Fix.everyone.allSatisfy { $0.age <= p.age } }) == ["José"])
        #expect(try await Fix.check({ p in Stored(FixPerson.self).contains { $0.level == p.level && $0.id != p.id } },
                                    swift: { p in Fix.everyone.contains { $0.level == p.level && $0.id != p.id } }) == ["Ann", "👨‍👩‍👧"])
        // either side, and other types
        #expect(try await Fix.check({ p in Stored(FixPet.self).contains { p.favoritePet == $0.name } }, swift: { p in ["Rex", "Tom", "Max"].contains(p.favoritePet) }) == ["Ann", "José"])
    }

    @Test
    func boolProperties() async throws {
        #expect(try await Fix.check({ _ in Stored(FixPerson.self).contains { $0.isActive } }, swift: { _ in true }).count == 4)
        #expect(try await Fix.check({ _ in Stored(FixPerson.self).allSatisfy { $0.isActive } }, swift: { _ in false }) == [])
    }

    @Test
    func counts() async throws {
        #expect(try await Fix.check({ p in Stored(FixPerson.self).count { $0.age > p.age } == 1 }, swift: { p in Fix.everyone.count { $0.age > p.age } == 1 }) == ["Ann"])
        #expect(try await Fix.check({ _ in Stored(FixPerson.self).count() == 4 }, swift: { _ in true }).count == 4)
        #expect(try await Fix.check({ $0.pets.count == Stored(FixPet.self).count { $0.age > 10 } }, swift: { $0.pets.count == 2 }) == ["Ann"])
    }

    @Test
    func extremesAndAverages() async throws {
        #expect(try await Fix.check({ $0.age == Stored(FixPerson.self).max(\.age) }, swift: { $0.age == 65 }) == ["José"])
        #expect(try await Fix.check({ $0.age == Stored(FixPerson.self).min(\.age, where: { !$0.pets.isEmpty }) }, swift: { $0.age == 34 }) == ["Ann"])
        #expect(try await Fix.check({ $0.height > (Stored(FixPerson.self).average(\.height) ?? 0) }, swift: { $0.height > (1.65 + 1.8 + 1.7 + 2) / 4 }) == ["ben", "👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.age == Stored(FixPet.self).sum(\.age) - 40 }, swift: { $0.age == 17 }) == ["ben"])
        #expect(try await Fix.check({ $0.height == Stored(FixPerson.self).sum(\.height, where: { $0.name == "Ann" }) }, swift: { $0.height == 1.65 }) == ["Ann"])
    }

    @Test
    func optionalsCompareWithValuesThatAreNot() async throws {
        #expect(try await Fix.check({ $0.score == $0.age + 56 }, swift: { $0.score == $0.age + 56 }) == ["Ann"])
        #expect(try await Fix.check({ $0.age != $0.score }, swift: { $0.age != $0.score }).count == 4)
        #expect(try await Fix.check({ p in p.friends.contains { $0.score == p.shoe - 10 } || p.nickname == p.name },
                                    swift: { p in p.friends.contains { $0.score == p.shoe - 10 } || p.nickname == p.name }) == [])
        #expect(try await Fix.check({ $0.favoritePet == $0.pet.name }, swift: { $0.favoritePet == $0.pet?.name }) == ["Ann", "José"])
    }

    @Test
    func relationshipsJoinInTheSubquery() throws {
        let sql = try Fix.sql { p in Stored(FixPerson.self).contains { $0.address.city == p.address.city } }
        // the outer person's address in the outer query, the inner one's in the inner
        #expect(sql.from.contains("Q_FixPerson.id"))
        #expect(sql.where.contains("t1.id"))
    }

    @Test
    func nested() async throws {
        #expect(try await Fix.check({ p in Stored(FixPerson.self).contains { q in q.friends.contains { $0.id == p.id } && q.age > p.age } },
                                    swift: { p in Fix.everyone.contains { q in q.friends.contains { $0.id == p.id } && q.age > p.age } }) == ["Ann", "ben"])
        #expect(try await Fix.check({ p in p.friends.contains { f in Stored(FixPet.self).contains { $0.name == f.favoritePet } } },
                                    swift: { p in p.friends.contains { $0.favoritePet == "Rex" } }) == ["José", "👨‍👩‍👧"])
    }

    @Test
    func nothingStored() async throws {
        let store = try Store(schema: try Schema(FixPerson.self), location: .memory)
        try await store.save(Fix.ben)
        #expect(try await store.fetch(FixPerson.self) { _ in Stored(FixPet.self).allSatisfy { $0.age > 100 } }.count == 1)
        #expect(try await store.fetch(FixPerson.self) { _ in Stored(FixPet.self).contains { $0.age > 0 } }.isEmpty)
        #expect(try await store.fetch(FixPerson.self) { _ in Stored(FixPet.self).max(\.age) == nil }.count == 1)
        #expect(try await store.fetch(FixPerson.self) { _ in Stored(FixPet.self).sum(\.age) == 0 }.count == 1)
    }

    @Test
    func typesMustBeStored() throws {
        for error in [try Fix.error({ _ in Stored(StoredTeam.self).contains { $0.name == "" } }), try Fix.error({ _ in Stored(Int.self).count() == 0 })] {
            guard case .typeNotPartOfSchema = error else { Issue.record("expected an error, got \(String(describing: error))"); continue }
        }
    }

    @Test
    func aFilterBuiltWithAProjection() async throws {
        // p is only known to be the outer person because of its use outside the closure, wherever that is
        let store = try await Fix.store()
        let p = Projection<FixPerson, FixPerson>()
        let older: SwiftStorage.Filter<FixPerson> = Stored(FixPerson.self).contains { $0.age > p.age }
        #expect(try await store.fetch(matching: older && p.name != "Ann").map(\.name) == ["ben", "👨‍👩‍👧"])
        #expect(try await store.fetch(matching: p.name != "Ann" && older).map(\.name) == ["ben", "👨‍👩‍👧"])
        #expect(try await store.fetch(matching: !older && !(p.name == "Ann")).map(\.name) == ["José"])
    }

    // MARK: - Index

    @Test
    func joinTablesAreIndexedByValue() async throws {
        let store = try await store()
        let indexes = try await store.rows("SELECT name FROM sqlite_schema WHERE type = 'index' AND name LIKE 'I\\_%' ESCAPE '\\' ORDER BY name").flatMap { $0 }
        #expect(indexes == ["address", "bench", "captain", "coach", "fans", "offices", "positions"].map { .text("I_Q_StoredTeam_\($0)_value") })

        let compiled = try FilterCompiler.compile(Filter<StoredPlayer> { $0.referrers(\StoredTeam.bench).contains { $0.name == "Reds" } }, schema: try Schema(StoredTeam.self))
        let plan = try await store.rows("EXPLAIN QUERY PLAN SELECT id FROM \(try compiled.from.sql()) WHERE \(try compiled.condition.sql())", compiled.bindings)
        #expect("\(plan)".contains("I_Q_StoredTeam_bench_value"))
    }

    @Test
    func anExistingStoreGetsTheIndexes() async throws {
        try await withTemporaryFolder { folder in
            let url = folder.appending(path: "store.sqlite")
            do {
                let store = try Store(schema: try Schema(StoredTeam.self), location: .file(url))
                _ = try await store.rows("DROP INDEX I_Q_StoredTeam_bench_value")
            }
            for _ in 1 ... 2 {
                let store = try Store(schema: try Schema(StoredTeam.self), location: .file(url))
                #expect(try await store.rows("SELECT 1 FROM sqlite_schema WHERE name = 'I_Q_StoredTeam_bench_value'").count == 1)
            }
        }
    }
}

private struct UnstoredTeam {
    var captain: StoredPlayer
}

extension StoredTeam {
    fileprivate var leader: StoredPlayer { captain }
}
