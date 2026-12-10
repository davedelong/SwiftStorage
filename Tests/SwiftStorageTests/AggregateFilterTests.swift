//
//  AggregateFilterTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

import Foundation
import Testing
@testable import SwiftStorage

/// Counting the elements that match, and sums, extremes and averages.
struct AggregateFilterTests {

    // MARK: - Generated SQL

    @Test
    func countWhereIsASubquery() throws {
        let sql = try Fix.sql { $0.pets.count { $0.age > 10 } >= 2 }
        #expect(sql.from == "Q_FixPerson")
        #expect(sql.where == "( SELECT count ( * ) FROM Q_FixPerson_pets AS j1 JOIN Q_FixPet AS t1 ON t1.id == j1.value WHERE j1.owner == Q_FixPerson.id AND t1.age > ?1 ) >= ?2")
        #expect(sql.bindings == [.integer(10), .integer(2)])
    }

    @Test
    func sumsOfIntegersAndOfFloatingPoint() throws {
        #expect(try Fix.sql { $0.numbers.sum() > 1 }.where
                == "( SELECT coalesce ( sum ( j1.value ) , 0 ) FROM Q_FixPerson_numbers AS j1 WHERE j1.owner == Q_FixPerson.id ) > ?1")
        #expect(try Fix.sql { $0.weights.sum() > 1 }.where
                == "( SELECT total ( j1.value ) FROM Q_FixPerson_weights AS j1 WHERE j1.owner == Q_FixPerson.id ) > ?1")
    }

    @Test
    func extremesAndAverages() throws {
        #expect(try Fix.sql { $0.pets.max(\.age) == 1 }.where
                == "( SELECT max ( t1.age ) FROM Q_FixPerson_pets AS j1 JOIN Q_FixPet AS t1 ON t1.id == j1.value WHERE j1.owner == Q_FixPerson.id ) IS ?1")
        #expect(try Fix.sql { $0.numbers.min() == 1 }.where == "( SELECT min ( j1.value ) FROM Q_FixPerson_numbers AS j1 WHERE j1.owner == Q_FixPerson.id ) IS ?1")
        #expect(try Fix.sql { $0.numbers.average() == 1 }.where == "( SELECT avg ( j1.value ) FROM Q_FixPerson_numbers AS j1 WHERE j1.owner == Q_FixPerson.id ) IS ?1")
    }

    @Test
    func typesFollowTheElement() {
        let p = Projection<FixPerson, FixPerson>()
        let _: Projection<FixPerson, Int> = p.numbers.sum()
        let _: Projection<FixPerson, Double> = p.items.sum(\.price)
        let _: Projection<FixPerson, Int?> = p.pets.max(\.age)
        let _: Projection<FixPerson, String?> = p.tags.min()
        let _: Projection<FixPerson, Double?> = p.numbers.average()
        let _: Projection<FixPerson, Int> = p.pets.count { $0.age > 1 }
    }

    // MARK: - Counting

    @Test
    func countWhere() async throws {
        #expect(try await Fix.check({ $0.pets.count { $0.age > 10 } >= 1 }, swift: { $0.pets.count { $0.age > 10 } >= 1 }) == ["Ann", "José"])
        #expect(try await Fix.check({ $0.pets.count { $0.age > 1 } == 2 }, swift: { $0.pets.count { $0.age > 1 } == 2 }) == ["Ann"])
        #expect(try await Fix.check({ $0.pets.count(where: { $0.age > 100 }) == 0 }, swift: { _ in true }).count == 4)
        #expect(try await Fix.check({ $0.friends.count { $0.isActive } == 1 }, swift: { $0.friends.count { $0.isActive } == 1 }) == ["José", "👨‍👩‍👧"])
    }

    @Test
    func countWhereOfEveryCollection() async throws {
        #expect(try await Fix.check({ $0.codes.count { $0.count > 1 } == 2 }, swift: { $0.codes.count { $0.count > 1 } == 2 }) == ["Ann"])
        #expect(try await Fix.check({ $0.tags.count { $0.hasPrefix("s") } == 2 }, swift: { $0.tags.count { $0.hasPrefix("s") } == 2 }) == ["Ann"])
        #expect(try await Fix.check({ $0.scores.keys.count { $0.hasPrefix("math") } == 2 }, swift: { $0.scores.keys.count { $0.hasPrefix("math") } == 2 }) == ["José"])
        #expect(try await Fix.check({ $0.scores.values.count { $0 > 50 } == 1 }, swift: { $0.scores.values.count { $0 > 50 } == 1 }) == ["José", "👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.itemsByRoom.values.count { $0.price > 1 } == 2 }, swift: { $0.itemsByRoom.values.count { $0.price > 1 } == 2 }) == ["José"])
    }

    @Test
    func duplicatesAreAllCounted() async throws {
        #expect(try await Fix.check({ $0.numbers.count { $0 == 10 } == 2 }, swift: { $0.numbers.count { $0 == 10 } == 2 }) == ["👨‍👩‍👧"])
    }

    @Test
    func thePlainCountStillWorks() async throws {
        #expect(try await Fix.check({ $0.pets.count == 2 }, swift: { $0.pets.count == 2 }) == ["Ann"])
        #expect(try await Fix.check({ $0.pets.count { $0.age > 10 } < $0.pets.count }, swift: { $0.pets.count { $0.age > 10 } < $0.pets.count }) == ["Ann"])
    }

    @Test
    func countWhereUsesTheOuterValue() async throws {
        #expect(try await Fix.check({ p in p.pets.count { $0.age < p.shoe } == 1 }, swift: { p in p.pets.count { $0.age < p.shoe } == 1 }) == ["Ann"])
        #expect(try await Fix.check({ p in p.friends.count { $0.age < p.age } == 2 }, swift: { p in p.friends.count { $0.age < p.age } == 2 }) == ["José"])
    }

    // MARK: - Sums

    @Test
    func sums() async throws {
        #expect(try await Fix.check({ $0.numbers.sum() == 6 }, swift: { $0.numbers.reduce(0, +) == 6 }) == ["Ann"])
        #expect(try await Fix.check({ $0.numbers.sum() < 0 }, swift: { $0.numbers.reduce(0, +) < 0 }) == ["José"])
        #expect(try await Fix.check({ $0.weights.sum() == 2 }, swift: { $0.weights.reduce(0, +) == 2 }) == ["Ann", "José"])
        #expect(try await Fix.check({ $0.scores.values.sum() >= 135 }, swift: { $0.scores.values.reduce(0, +) >= 135 }) == ["Ann", "José"])
        #expect(try await Fix.check({ $0.pets.sum(\.age) == 17 }, swift: { $0.pets.map(\.age).reduce(0, +) == 17 }) == ["Ann"])
        #expect(try await Fix.check({ $0.items.sum { $0.price } == 101.5 }, swift: { $0.items.map(\.price).reduce(0, +) == 101.5 }) == ["Ann"])
    }

    @Test
    func sumsOfNothingAreZero() async throws {
        #expect(try await Fix.check({ $0.numbers.sum() == 0 }, swift: { $0.numbers.reduce(0, +) == 0 }) == ["ben"])
        #expect(try await Fix.check({ $0.weights.sum() == 0 }, swift: { $0.weights.reduce(0, +) == 0 }) == ["ben", "👨‍👩‍👧"])
    }

    @Test
    func sumsOfCalculations() async throws {
        #expect(try await Fix.check({ $0.pets.sum { $0.age * 2 } == 34 }, swift: { $0.pets.map { $0.age * 2 }.reduce(0, +) == 34 }) == ["Ann"])
        #expect(try await Fix.check({ $0.codes.sum { $0.count } == 6 }, swift: { $0.codes.map(\.count).reduce(0, +) == 6 }) == ["Ann"])
        #expect(try await Fix.check({ $0.pets.sum { $0.toys.count } == 2 }, swift: { $0.pets.map(\.toys.count).reduce(0, +) == 2 }) == ["José"])
    }

    @Test
    func sumsOfSomeElements() async throws {
        #expect(try await Fix.check({ $0.numbers.sum({ $0 }, where: { $0 > 1 }) == 5 }, swift: { $0.numbers.filter { $0 > 1 }.reduce(0, +) == 5 }) == ["Ann"])
        #expect(try await Fix.check({ $0.items.sum(\.price, where: { $0.quantity > 5 }) == 1.5 }, swift: { $0.items.filter { $0.quantity > 5 }.map(\.price).reduce(0, +) == 1.5 }) == ["Ann"])
    }

    @Test
    func anOverflowingSumThrows() async throws {
        let store = try Store(schema: try Schema(FixPerson.self), location: .memory)
        try await store.save(FixPerson(id: 1, name: "a", numbers: [.max, .max]))
        await #expect(throws: StoreError.self) { try await store.fetch(FixPerson.self) { $0.numbers.sum() > 0 } }
    }

    // MARK: - Smallest and largest

    @Test
    func smallestAndLargest() async throws {
        #expect(try await Fix.check({ $0.numbers.max() == 3 }, swift: { $0.numbers.max() == 3 }) == ["Ann"])
        #expect(try await Fix.check({ $0.numbers.min() == -5 }, swift: { $0.numbers.min() == -5 }) == ["José"])
        #expect(try await Fix.check({ $0.tags.min() == "go" }, swift: { $0.tags.min() == "go" }) == ["👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.pets.max(\.age) == 12 }, swift: { $0.pets.map(\.age).max() == 12 }) == ["Ann"])
        #expect(try await Fix.check({ $0.pets.min { $0.name } == "Max" }, swift: { $0.pets.map(\.name).min() == "Max" }) == ["José"])
        #expect(try await Fix.check({ $0.friends.max(\.level) == .middle }, swift: { $0.friends.map(\.level).max() == .middle }) == [])
        #expect(try await Fix.check({ $0.friends.max(\.born) == Date(timeIntervalSince1970: 200.5 * Fix.day) },
                                    swift: { $0.friends.map(\.born).max() == Date(timeIntervalSince1970: 200.5 * Fix.day) }) == ["José"])
        #expect(try await Fix.check({ $0.scores.keys.max() == "mathematics" }, swift: { $0.scores.keys.max() == "mathematics" }) == ["José"])
    }

    @Test
    func extremesOfNothingAreNil() async throws {
        #expect(try await Fix.check({ $0.numbers.max() == nil }, swift: { $0.numbers.max() == nil }) == ["ben"])
        #expect(try await Fix.check({ $0.pets.min(\.age) != nil }, swift: { $0.pets.isEmpty == false }) == ["Ann", "José"])
        #expect(try await Fix.check({ ($0.numbers.max() ?? 100) > 5 }, swift: { ($0.numbers.max() ?? 100) > 5 }) == ["ben", "👨‍👩‍👧"])
        #expect(try await Fix.check({ (2...).contains($0.numbers.max()) }, swift: { $0.numbers.max().map { $0 >= 2 } ?? false }) == ["Ann", "👨‍👩‍👧"])
    }

    @Test
    func extremesOfSomeElements() async throws {
        #expect(try await Fix.check({ $0.pets.max(\.age, where: { $0.nickname == nil }) == 5 }, swift: { $0.pets.filter { $0.nickname == nil }.map(\.age).max() == 5 }) == ["Ann"])
        #expect(try await Fix.check({ p in p.pets.min(\.age, where: { $0.age > p.shoe }) == 12 }, swift: { p in p.pets.filter { $0.age > p.shoe }.map(\.age).min() == 12 }) == ["Ann"])
    }

    // MARK: - Averages

    @Test
    func averages() async throws {
        #expect(try await Fix.check({ $0.numbers.average() == 2 }, swift: { $0.numbers == [3, 1, 2] }) == ["Ann"])
        #expect(try await Fix.check({ $0.pets.average(\.age) == 8.5 }, swift: { $0.id == 1 }) == ["Ann"])
        #expect(try await Fix.check({ $0.weights.average() == nil }, swift: { $0.weights.isEmpty }) == ["ben", "👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.pets.average(\.age, where: { $0.age > 10 }) == 12 }, swift: { $0.id == 1 }) == ["Ann"])
    }

    // MARK: - Elsewhere in a filter

    @Test
    func aggregatesCombine() async throws {
        #expect(try await Fix.check({ $0.numbers.sum() + $0.pets.sum(\.age) == 23 }, swift: { $0.id == 1 }) == ["Ann"])
        #expect(try await Fix.check({ $0.numbers.max() == $0.numbers.min() }, swift: { $0.numbers.max() == $0.numbers.min() }) == ["ben", "José", "👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.pets.count { $0.age > 10 } == 1 && !$0.numbers.isEmpty }, swift: { $0.pets.count { $0.age > 10 } == 1 && !$0.numbers.isEmpty }) == ["Ann", "José"])
    }

    @Test
    func nestedAggregates() async throws {
        #expect(try await Fix.check({ $0.pets.contains { $0.toys.sum(\.quantity) > 10 } }, swift: { $0.pets.contains { $0.toys.map(\.quantity).reduce(0, +) > 10 } }) == ["José"])
        #expect(try await Fix.check({ $0.friends.max { $0.pets.count } == 2 }, swift: { $0.friends.map(\.pets.count).max() == 2 }) == ["José", "👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.friends.sum { $0.numbers.sum() } == 6 }, swift: { $0.friends.map { $0.numbers.reduce(0, +) }.reduce(0, +) == 6 }) == ["José", "👨‍👩‍👧"])
    }

    @Test
    func throughRelationshipsOfElements() async throws {
        #expect(try await Fix.check({ $0.friends.count { $0.address.city == "Portland" } == 2 }, swift: { $0.friends.count { $0.address.city == "Portland" } == 2 }) == ["José"])
        #expect(try await Fix.check({ $0.friends.sum { $0.pet.age ?? 0 } == 5 }, swift: { $0.friends.map { $0.pet?.age ?? 0 }.reduce(0, +) == 5 }) == ["José", "👨‍👩‍👧"])
    }

    @Test
    func onlyStoredCollectionsHaveAggregates() throws {
        guard case .unsupportedKeyPath(_, "name", _)? = try Fix.error({ $0.name.count { $0 == "a" } == 1 }) else { Issue.record("expected an error"); return }
        guard case .unsupportedKeyPath? = try Fix.error({ ($0.nickname ?? "").max() == "a" }) else { Issue.record("expected an error"); return }
    }
}
