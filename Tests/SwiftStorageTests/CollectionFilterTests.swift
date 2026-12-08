//
//  CollectionFilterTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

import Foundation
import Testing
@testable import SwiftStorage

/// Comparing whole sets, searching a dictionary's elements, and picking out an array's.
struct CollectionFilterTests {

    // MARK: - Generated SQL

    @Test
    func setAlgebraSQL() throws {
        let subset = try Fix.sql { $0.tags.isSubset(of: ["a", "b"]) }
        #expect(subset.where == "NOT EXISTS ( SELECT 1 FROM Q_FixPerson_tags AS j1 WHERE j1.owner == Q_FixPerson.id AND j1.value IN ( ?1 , ?2 ) IS NOT TRUE )")
        #expect(subset.bindings == [.text("a"), .text("b")])
    }

    @Test
    func dictionaryEntriesShareOneRow() throws {
        let sql = try Fix.sql { $0.scores.contains { $0.key.hasPrefix("m") && $0.value > 90 } }
        #expect(sql.where == "EXISTS ( SELECT 1 FROM Q_FixPerson_scores AS j1 WHERE j1.owner == Q_FixPerson.id AND ( substr ( j1.\"key\" , 1 , length ( ?1 ) ) == ?1 AND j1.value > ?2 ) )")
        #expect(sql.where.contains("j2") == false)
        #expect(sql.from == "Q_FixPerson")
    }

    @Test
    func anElementIsJoinedOnce() throws {
        let sql = try Fix.sql { $0.pets[0].name == "Rex" && $0.pets.first.age == 5 && $0.pets[0] != nil }
        #expect(sql.from.components(separatedBy: "JOIN Q_FixPerson_pets").count == 2)
        #expect(sql.from.components(separatedBy: "Q_FixPet").count == 2)
    }

    // MARK: - Sets and values

    @Test
    func supersets() async throws {
        #expect(try await Fix.check({ $0.tags.isSuperset(of: ["swift", "sql"]) }, swift: { $0.tags.isSuperset(of: ["swift", "sql"]) }) == ["Ann"])
        #expect(try await Fix.check({ $0.tags.isSuperset(of: ["sql"]) }, swift: { $0.tags.isSuperset(of: ["sql"]) }) == ["Ann", "José"])
        #expect(try await Fix.check({ $0.tags.isSuperset(of: ["SQL"]) }, swift: { _ in false }) == [])
        #expect(try await Fix.check({ $0.tags.isSuperset(of: []) }, swift: { _ in true }).count == 4)
    }

    @Test
    func subsets() async throws {
        #expect(try await Fix.check({ $0.tags.isSubset(of: ["swift", "sql"]) }, swift: { $0.tags.isSubset(of: ["swift", "sql"]) }) == ["Ann", "ben", "José"])
        #expect(try await Fix.check({ $0.tags.isSubset(of: []) }, swift: { $0.tags.isEmpty }) == ["ben"])
    }

    @Test
    func disjointSets() async throws {
        #expect(try await Fix.check({ $0.tags.isDisjoint(with: ["sql", "c"]) }, swift: { $0.tags.isDisjoint(with: ["sql", "c"]) }) == ["ben", "👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.tags.isDisjoint(with: []) }, swift: { _ in true }).count == 4)
    }

    @Test
    func anySequenceWorks() async throws {
        let set: Set<String> = ["swift", "sql"]
        #expect(try await Fix.check({ $0.tags.isSuperset(of: set) }, swift: { $0.tags.isSuperset(of: set) }) == ["Ann"])
        #expect(try await Fix.check({ $0.tags.isSubset(of: set.lazy.filter { $0 == "sql" }) }, swift: { $0.tags.isSubset(of: ["sql"]) }) == ["ben", "José"])
        #expect(try await Fix.check({ $0.numbers.isSubset(of: 1 ... 3) }, swift: { Set($0.numbers).isSubset(of: 1 ... 3) }) == ["Ann", "ben"])
    }

    @Test
    func arraysIgnoreOrderAndDuplicates() async throws {
        #expect(try await Fix.check({ $0.codes.isSuperset(of: ["ccc", "a", "a"]) }, swift: { Set($0.codes).isSuperset(of: ["ccc", "a"]) }) == ["Ann"])
        #expect(try await Fix.check({ $0.numbers.isSubset(of: [10]) }, swift: { Set($0.numbers).isSubset(of: [10]) }) == ["ben", "👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.codes.isDisjoint(with: ["bb"]) }, swift: { Set($0.codes).isDisjoint(with: ["bb"]) }) == ["ben", "👨‍👩‍👧"])
    }

    @Test
    func storedValuesAreElementsToo() async throws {
        // Identifiable values by id, others field by field
        #expect(try await Fix.check({ $0.pets.isSuperset(of: [Fix.rex, Fix.tom]) }, swift: { $0.pets.contains(Fix.rex) && $0.pets.contains(Fix.tom) }) == ["Ann"])
        #expect(try await Fix.check({ $0.pets.isSubset(of: [Fix.max]) }, swift: { $0.pets.allSatisfy { $0 == Fix.max } }) == ["ben", "José", "👨‍👩‍👧"])
        let pen = FixItem(name: "pen", price: 2, quantity: 1)
        #expect(try await Fix.check({ $0.items.isDisjoint(with: [pen]) }, swift: { $0.items.contains(pen) == false }) == ["Ann", "ben", "👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.items.isSuperset(of: [pen]) }, swift: { $0.items.contains(pen) }) == ["José"])
    }

    // MARK: - Two collections

    @Test
    func twoSets() async throws {
        #expect(try await Fix.check({ $0.tags.isSuperset(of: $0.wishes) }, swift: { $0.tags.isSuperset(of: $0.wishes) }) == ["Ann", "ben", "👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.tags.isSubset(of: $0.wishes) }, swift: { $0.tags.isSubset(of: $0.wishes) }) == ["ben", "👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.tags.isDisjoint(with: $0.wishes) }, swift: { $0.tags.isDisjoint(with: $0.wishes) }) == ["ben", "José"])
    }

    @Test
    func twoArrays() async throws {
        #expect(try await Fix.check({ $0.codes.isSubset(of: $0.codes) }, swift: { _ in true }).count == 4)
        #expect(try await Fix.check({ $0.friends.isDisjoint(with: $0.friends) }, swift: { $0.friends.isEmpty }) == ["Ann", "ben"])
    }

    @Test
    func aNestedSetAndAnOuterOne() async throws {
        #expect(try await Fix.check({ p in p.friends.contains { $0.tags.isSubset(of: p.tags) } },
                                    swift: { p in p.friends.contains { $0.tags.isSubset(of: p.tags) } }) == ["José"])
        #expect(try await Fix.check({ p in p.friends.contains { Filter(p.tags.isSuperset(of: $0.tags)) } },
                                    swift: { p in p.friends.contains { p.tags.isSuperset(of: $0.tags) } }) == ["José"])
        #expect(try await Fix.check({ p in p.friends.allSatisfy { $0.tags.isDisjoint(with: p.tags) } },
                                    swift: { p in p.friends.allSatisfy { $0.tags.isDisjoint(with: p.tags) } }) == ["Ann", "ben"])
    }

    // MARK: - Dictionary elements

    @Test
    func keyAndValueTogether() async throws {
        // josé has a key with the prefix and a value over 90, but ann's high score is under another key
        #expect(try await Fix.check({ $0.scores.contains { $0.key == "math" && $0.value > 50 } },
                                    swift: { $0.scores.contains { $0.key == "math" && $0.value > 50 } }) == ["Ann"])
        #expect(try await Fix.check({ $0.scores.contains { $0.key.hasPrefix("math") && $0.value > 90 } },
                                    swift: { $0.scores.contains { $0.key.hasPrefix("math") && $0.value > 90 } }) == ["José"])
        #expect(try await Fix.check({ $0.scores.contains(where: { $0.key.count == 3 || $0.value == 40 }) },
                                    swift: { $0.scores.contains(where: { $0.key.count == 3 || $0.value == 40 }) }) == ["Ann", "José", "👨‍👩‍👧"])
    }

    @Test
    func everyElement() async throws {
        #expect(try await Fix.check({ $0.scores.allSatisfy { $0.key == "art" || $0.value > 80 } },
                                    swift: { $0.scores.allSatisfy { $0.key == "art" || $0.value > 80 } }) == ["Ann", "ben", "👨‍👩‍👧"])
    }

    @Test
    func storedValues() async throws {
        #expect(try await Fix.check({ $0.itemsByRoom.contains { $0.key == "den" && $0.value.name == "lamp" } },
                                    swift: { $0.itemsByRoom.contains { $0.key == "den" && $0.value.name == "lamp" } }) == ["Ann"])
        #expect(try await Fix.check({ $0.itemsByRoom.contains { $0.value.price > 10 && $0.value.quantity == 1 && $0.key != "yard" } },
                                    swift: { $0.itemsByRoom.contains { $0.value.price > 10 && $0.value.quantity == 1 && $0.key != "yard" } }) == ["José"])
        let lamp = FixItem(name: "lamp", price: 5)
        #expect(try await Fix.check({ $0.itemsByRoom.contains { $0.key == "yard" && $0.value == lamp } },
                                    swift: { $0.itemsByRoom.contains { $0.key == "yard" && $0.value == lamp } }) == ["José"])
        #expect(try await Fix.check({ $0.itemsByRoom.contains { $0.key == "den" && $0.value == lamp } },
                                    swift: { $0.itemsByRoom.contains { $0.key == "den" && $0.value == lamp } }) == [])
    }

    @Test
    func elementsAndTheOuterValue() async throws {
        #expect(try await Fix.check({ p in p.scores.contains { $0.value > p.age && $0.key.hasSuffix("t") } },
                                    swift: { p in p.scores.contains { $0.value > p.age && $0.key.hasSuffix("t") } }) == ["Ann", "👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.friends.contains { $0.scores.contains { $0.key == "art" && $0.value == 60 } } },
                                    swift: { $0.friends.contains { $0.scores.contains { $0.key == "art" && $0.value == 60 } } }) == ["José", "👨‍👩‍👧"])
    }

    @Test
    func countingAndSummingElements() async throws {
        #expect(try await Fix.check({ $0.scores.count { $0.value > 50 && $0.key != "art" } == 1 },
                                    swift: { $0.scores.count { $0.value > 50 && $0.key != "art" } == 1 }) == ["Ann", "José"])
        #expect(try await Fix.check({ $0.scores.sum({ $0.value }, where: { $0.key.hasPrefix("math") }) == 135 },
                                    swift: { $0.scores.filter { $0.key.hasPrefix("math") }.map(\.value).reduce(0, +) == 135 }) == ["José"])
        #expect(try await Fix.check({ $0.itemsByRoom.sum { $0.value.price } == 505 },
                                    swift: { $0.itemsByRoom.map(\.value.price).reduce(0, +) == 505 }) == ["José"])
    }

    @Test
    func keysAndValuesAloneStillWork() async throws {
        #expect(try await Fix.check({ $0.scores.keys.contains("art") }, swift: { $0.scores.keys.contains("art") }) == ["Ann", "👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.itemsByRoom.values.contains { $0.name == "lamp" } },
                                    swift: { $0.itemsByRoom.values.contains { $0.name == "lamp" } }) == ["Ann", "José"])
    }

    // MARK: - An array's elements

    private func at<E>(_ array: Array<E>, _ index: Int) -> E? { array.indices.contains(index) ? array[index] : nil }

    @Test
    func indexes() async throws {
        #expect(try await Fix.check({ $0.codes[1] == "bb" }, swift: { at($0.codes, 1) == "bb" }) == ["Ann"])
        #expect(try await Fix.check({ ($0.numbers[0] ?? 0) > 2 }, swift: { (at($0.numbers, 0) ?? 0) > 2 }) == ["Ann", "👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.codes[0] == "" }, swift: { at($0.codes, 0) == "" }) == ["👨‍👩‍👧"])
    }

    @Test
    func outOfRangeIsNil() async throws {
        #expect(try await Fix.check({ $0.codes[2] == nil }, swift: { at($0.codes, 2) == nil }) == ["ben", "José", "👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.codes[2] != "ccc" }, swift: { at($0.codes, 2) != "ccc" }) == ["ben", "José", "👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.codes[-1] == nil }, swift: { _ in true }).count == 4)
        #expect(try await Fix.check({ ($0.codes[2] ?? "none") == "none" }, swift: { (at($0.codes, 2) ?? "none") == "none" }) == ["ben", "José", "👨‍👩‍👧"])
    }

    @Test
    func indexesCloseUpAfterADelete() async throws {
        let store = try await Fix.store()
        try await store.delete(Fix.rex)
        #expect(try await store.fetch(FixPerson.self) { $0.pets.first.name == "Tom" }.map(\.name) == ["Ann"])
        #expect(try await store.fetch(FixPerson.self) { $0.pets[0].name == "Tom" }.map(\.name) == ["Ann"])
        #expect(try await store.fetch(FixPerson.self) { $0.pets[1] != nil }.isEmpty)
    }

    @Test
    func firstAndLast() async throws {
        #expect(try await Fix.check({ $0.codes.first == "bb" }, swift: { $0.codes.first == "bb" }) == ["José"])
        #expect(try await Fix.check({ $0.codes.last == "ccc" }, swift: { $0.codes.last == "ccc" }) == ["Ann", "👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.codes.first == $0.codes.last }, swift: { $0.codes.first == $0.codes.last }) == ["ben", "José"])
        #expect(try await Fix.check({ $0.numbers.last == nil }, swift: { $0.numbers.last == nil }) == ["ben"])
    }

    @Test
    func storedElements() async throws {
        #expect(try await Fix.check({ $0.pets[1].name == "Tom" }, swift: { at($0.pets, 1)?.name == "Tom" }) == ["Ann"])
        #expect(try await Fix.check({ $0.pets.last.nickname == "" }, swift: { $0.pets.last?.nickname == "" }) == ["José"])
        #expect(try await Fix.check({ $0.pets.first == Fix.rex }, swift: { $0.pets.first == Fix.rex }) == ["Ann"])
        #expect(try await Fix.check({ $0.pets.first == nil }, swift: { $0.pets.first == nil }) == ["ben", "👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.items.last == FixItem(name: "pen", price: 2, quantity: 1) }, swift: { $0.items.last == FixItem(name: "pen", price: 2, quantity: 1) }) == ["José"])
        #expect(try await Fix.check({ $0.friends.first.address.city == "Portland" }, swift: { $0.friends.first?.address.city == "Portland" }) == ["José", "👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.friends[0].pets[1].name == "Tom" }, swift: { p in at(p.friends, 0).flatMap { at($0.pets, 1)?.name } == "Tom" }) == ["José", "👨‍👩‍👧"])
    }

    @Test
    func insideNestedClosures() async throws {
        #expect(try await Fix.check({ $0.friends.contains { $0.codes.last == "ccc" } }, swift: { $0.friends.contains { $0.codes.last == "ccc" } }) == ["José", "👨‍👩‍👧"])
        #expect(try await Fix.check({ p in p.friends.contains { $0.numbers.first == p.numbers.last } || p.numbers.first == 3 },
                                    swift: { p in p.friends.contains { $0.numbers.first == p.numbers.last } || p.numbers.first == 3 }) == ["Ann"])
    }

    // MARK: - Unsupported

    @Test
    func aTextPropertyIsNotAnElement() throws {
        guard case .unsupportedKeyPath = try Fix.error({ $0.codes.startIndex == 0 }) else { Issue.record("expected an error"); return }
        guard case .unsupportedKeyPath = try Fix.error({ $0.codes[0].utf8.count == 1 }) else { Issue.record("expected an error"); return }
    }
}
