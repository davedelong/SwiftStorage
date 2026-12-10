//
//  OverloadFilterTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import Testing
@testable import SwiftStorage

// Declared at file scope so their table names are stable (see RelationshipTableTests).

// not Equatable
struct OverloadTag: Identifiable {
    let id: Int
    var name = "tag"
}

struct OverloadItem: Identifiable {
    let id: Int
    var first: OverloadTag? = nil
    var second: OverloadTag? = nil
    var tags = Set<String>()
    var scores = Dictionary<String, Int>()
    var odds = Array<Int>()
    var evens = Array<Int>()
}

struct OverloadInner: Equatable { var name: String }
struct OverloadMiddle: Equatable { var label: String; var inner: OverloadInner; var spare: OverloadInner? }
struct OverloadOuter: Equatable { var name: String; var left: OverloadMiddle; var right: OverloadMiddle }

/// The less common ways of writing filters.
struct OverloadFilterTests {

    private func ids(_ items: Array<OverloadItem>, _ filter: (Projection<OverloadItem, OverloadItem>) -> SwiftStorage.Filter<OverloadItem>) async throws -> Array<Int> {
        let store = try Store(schema: try Schema(OverloadItem.self), location: .memory)
        for item in items { try await store.save(item) }
        return try await store.fetch(OverloadItem.self, where: filter).map(\.id)
    }

    // MARK: - Optionals of types that aren't Equatable

    @Test
    func optionalsThatAreNotEquatable() async throws {
        let red: OverloadTag? = OverloadTag(id: 1)
        let blue = OverloadTag(id: 2)
        let none: OverloadTag? = nil
        let items = [OverloadItem(id: 1), OverloadItem(id: 2, first: red), OverloadItem(id: 3, first: red, second: red),
                     OverloadItem(id: 4, first: blue, second: red)]

        #expect(try await ids(items) { $0.first == red } == [2, 3])
        #expect(try await ids(items) { red == $0.first } == [2, 3])
        #expect(try await ids(items) { $0.first == none } == [1])
        #expect(try await ids(items) { $0.first == $0.second } == [1, 3])
        #expect(try await ids(items) { $0.first != red } == [1, 4])
        #expect(try await ids(items) { red != $0.first } == [1, 4])
        #expect(try await ids(items) { none != $0.first } == [2, 3, 4])
        #expect(try await ids(items) { $0.first != $0.second } == [2, 4])
    }

    // MARK: - An optional and something that isn't

    @Test
    func optionalsAndNonOptionals() async throws {
        try await Fix.check({ $0.nickname != $0.name }, swift: { $0.nickname != $0.name })
        try await Fix.check({ $0.score != $0.age }, swift: { $0.score != $0.age })
        #expect(try await Fix.check({ $0.score != ($0.age + 56) }, swift: { $0.score != $0.age + 56 }) == ["ben", "José", "👨‍👩‍👧"])
    }

    @Test
    func optionalsFromAnEnclosingClosure() async throws {
        let rex = FixPet(id: 1, name: "Rex", nickname: "R")
        let people = [FixPerson(id: 1, name: "R", nickname: "Rex", pets: [rex]), FixPerson(id: 2, name: "x", nickname: nil, pets: [rex]),
                      FixPerson(id: 3, name: "R", nickname: "R", pets: [])]
        let store = try Store(schema: try Schema(FixPerson.self), location: .memory)
        for person in people { try await store.save(person) }
        func ids(_ filter: (Projection<FixPerson, FixPerson>) -> SwiftStorage.Filter<FixPerson>) async throws -> Array<Int> {
            try await store.fetch(FixPerson.self, where: filter).map(\.id)
        }

        #expect(try await ids { person in person.pets.contains { pet in pet.name == person.nickname } } == [1])
        #expect(try await ids { person in person.pets.contains { pet in person.nickname == pet.name } } == [1])
        #expect(try await ids { person in person.pets.contains { pet in pet.name != person.nickname } } == [2])
        #expect(try await ids { person in person.pets.contains { pet in person.nickname != pet.name } } == [2])
    }

    @Test
    func orderingWithAnEnclosingClosure() async throws {
        #expect(try await Fix.check({ person in person.pets.contains { pet in person.age <= pet.age } },
                                    swift: { person in person.pets.contains { person.age <= $0.age } }) == [])
        #expect(try await Fix.check({ person in person.pets.contains { pet in person.shoe <= pet.age } },
                                    swift: { person in person.pets.contains { person.shoe <= $0.age } }) == ["Ann", "José"])
        #expect(try await Fix.check({ person in person.pets.contains { pet in person.shoe > pet.age } },
                                    swift: { person in person.pets.contains { person.shoe > $0.age } }) == ["Ann"])
    }

    // MARK: - Floating point

    @Test
    func floatingPoint() async throws {
        try await Fix.check({ $0.height + $0.height > 3.5 }, swift: { $0.height + $0.height > 3.5 })
        try await Fix.check({ 0.5 + $0.height > 2.2 }, swift: { 0.5 + $0.height > 2.2 })
        try await Fix.check({ $0.height - $0.height == 0 }, swift: { $0.height - $0.height == 0 })
        try await Fix.check({ $0.height - 1 > 0.75 }, swift: { $0.height - 1 > 0.75 })
        try await Fix.check({ 2 * $0.height > 3.5 }, swift: { 2 * $0.height > 3.5 })
        try await Fix.check({ $0.height / $0.height == 1 }, swift: { $0.height / $0.height == 1 })
        #expect(try await Fix.check({ 3 / $0.height < 1.6 }, swift: { 3 / $0.height < 1.6 }) == ["👨‍👩‍👧"])
    }

    // MARK: - Collections

    @Test
    func boolPropertiesOfElements() async throws {
        let items = [OverloadItem(id: 1), OverloadItem(id: 2, tags: [""], scores: ["": 1]), OverloadItem(id: 3, tags: ["", "a"], scores: ["": 1, "a": 2]),
                     OverloadItem(id: 4, tags: ["a"], scores: ["a": 1])]

        #expect(try await ids(items) { $0.tags.contains { $0.isEmpty } } == [2, 3])
        #expect(try await ids(items) { $0.tags.allSatisfy { $0.isEmpty } } == [1, 2])
        #expect(try await ids(items) { $0.scores.contains { $0.key.isEmpty } } == [2, 3])
        #expect(try await ids(items) { $0.scores.allSatisfy { $0.key.isEmpty } } == [1, 2])
        #expect(try await ids(items) { $0.scores.keys.contains { $0.isEmpty } } == [2, 3])
        #expect(try await ids(items) { $0.scores.keys.allSatisfy { $0.isEmpty } } == [1, 2])
    }

    @Test
    func supersetsOfAnotherArray() async throws {
        let items = [OverloadItem(id: 1), OverloadItem(id: 2, odds: [1, 3, 5], evens: [5, 1, 1]), OverloadItem(id: 3, odds: [1], evens: [1, 2]),
                     OverloadItem(id: 4, odds: [1], evens: [])]
        #expect(try await ids(items) { $0.odds.isSuperset(of: $0.evens) } == [1, 2, 4])
    }

    @Test
    func countingStoredValuesByABoolProperty() async throws {
        try await Fix.check({ $0.id == Stored(FixPerson.self).count { $0.isActive } }, swift: { $0.id == Fix.everyone.count { $0.isActive } })
        #expect(try await Fix.check({ $0.id > Stored(FixPerson.self).count { $0.isActive } }, swift: { $0.id > 2 }) == ["José", "👨‍👩‍👧"])
    }

    @Test
    func aggregatesOfStoredValues() async throws {
        let people = Stored(FixPerson.self)
        #expect(try await Fix.check({ $0.height * 4 > people.sum { $0.height } }, swift: { $0.height * 4 > Fix.everyone.map(\.height).reduce(0, +) }) == ["ben", "👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.height == people.min { $0.height } }, swift: { $0.height == 1.65 }) == ["Ann"])
        #expect(try await Fix.check({ $0.height == people.max { $0.height } }, swift: { $0.height == 2 }) == ["👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.age > people.sum { $0.shoe } }, swift: { $0.age > Fix.everyone.map(\.shoe).reduce(0, +) }) == ["José"])
    }

    // MARK: - Stored values

    @Test
    func valuesHoldingOtherValues() async throws {
        let a = OverloadMiddle(label: "x", inner: OverloadInner(name: "a"), spare: nil)
        let b = OverloadMiddle(label: "x", inner: OverloadInner(name: "b"), spare: nil)
        let spare = OverloadMiddle(label: "x", inner: OverloadInner(name: "a"), spare: OverloadInner(name: "a"))
        let all = [OverloadOuter(name: "same", left: a, right: a), OverloadOuter(name: "inner differs", left: a, right: b),
                   OverloadOuter(name: "one spare", left: a, right: spare), OverloadOuter(name: "two spares", left: spare, right: spare)]
        let store = try Store(schema: try Schema(OverloadOuter.self), location: .memory)
        for outer in all { try await store.save(outer) }

        #expect(try await store.fetch(OverloadOuter.self) { $0.left == $0.right } == all.filter { $0.left == $0.right })
        #expect(try await store.fetch(OverloadOuter.self) { $0.left != $0.right } == all.filter { $0.left != $0.right })
        #expect(try await store.fetch(OverloadOuter.self) { $0.right == spare } == all.filter { $0.right == spare })
    }

    // MARK: - SQL

    @Test
    func sqlWithBracketsAroundAName() async throws {
        #expect(try await Fix.check({ _ in .sql("[age] > 60") }, swift: { $0.age > 60 }) == ["José"])
        guard case .invalidSQL? = try Fix.error({ .sql("[\($0.age)] > 60") }) else { Issue.record("allowed inside of brackets"); return }
    }

    @Test
    func sqlWithAProjectionMadeOutsideTheFilter() async throws {
        let store = try await Fix.store()
        let person = Projection<FixPerson, FixPerson>()
        let filter = SwiftStorage.Filter<FixPerson>.sql("\(person.age) > \(30) AND \(person.isActive == true) AND \(person.id) IN \([1, 2])")
        #expect(try await store.fetch(FixPerson.self, matching: filter).map(\.id) == [1])

        // being used outside of the subquery is what says which person it is
        let younger = SwiftStorage.Filter<FixPerson>.sql("\(person.age) > 0") && person.friends.contains { $0.age > person.age }
        #expect(try await store.fetch(FixPerson.self, matching: younger).map(\.id) == [4])
        let filtered = SwiftStorage.Filter<FixPerson>.sql("\(person.age > 0)") && Stored(FixPerson.self).contains { $0.age > person.age }
        #expect(try await store.fetch(FixPerson.self, matching: filtered).map(\.id) == [1, 2, 4])
    }
}
