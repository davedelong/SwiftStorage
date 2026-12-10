//
//  OuterFilterTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

import Foundation
import Testing
@testable import SwiftStorage

/// Nested closures that use the value of an enclosing one.
struct OuterFilterTests {

    private let person = Projection<FixPerson, FixPerson>()

    // MARK: - Capturing

    @Test
    func everyProjectionIsADifferentRoot() {
        #expect(Projection<FixPerson, FixPerson>().root != Projection<FixPerson, FixPerson>().root)
        #expect(person.pet.name.root == person.root)
        #expect(person.scores["math"].root == person.root)
    }

    @Test
    func elementsAreNamed() {
        var element: FilterRoot?
        let filter = person.pets.contains { pet in
            element = pet.root
            return pet.age > 1
        }
        guard case .quantified(_, _, _, let captured) = filter.node else { Issue.record("got \(filter.node)"); return }
        #expect(element != nil)
        #expect(captured == element)
    }

    // MARK: - Generated SQL

    @Test
    func outerPathsUseTheOuterTable() throws {
        let sql = try Fix.sql { person in person.pets.contains { pet in pet.name == person.favoritePet } }
        #expect(sql.from == "Q_FixPerson")
        #expect(sql.where == "EXISTS ( SELECT 1 FROM Q_FixPerson_pets AS j1 JOIN Q_FixPet AS t1 ON t1.id == j1.value WHERE j1.owner == Q_FixPerson.id AND t1.name IS Q_FixPerson.favoritePet )")
    }

    @Test
    func outerRelationshipsAreJoinedOutside() throws {
        let sql = try Fix.sql { person in person.codes.contains { code in code == person.address.city } }
        #expect(sql.from == "Q_FixPerson LEFT JOIN Q_FixPerson_address AS j2 ON j2.owner == Q_FixPerson.id LEFT JOIN Q_FixAddress AS t2 ON t2.id == j2.value")
        #expect(sql.where == "EXISTS ( SELECT 1 FROM Q_FixPerson_codes AS j1 WHERE j1.owner == Q_FixPerson.id AND j1.value IS t2.city )")
    }

    @Test
    func outerRelationshipsAreJoinedOnce() throws {
        let sql = try Fix.sql { person in
            person.address.city == "Boston" && person.codes.contains { $0 == person.address.city } && person.tags.contains { $0 == person.address.street }
        }
        #expect(sql.from.components(separatedBy: "Q_FixAddress").count == 2)
    }

    // MARK: - The same type at both levels

    @Test
    func anElementOfTheSameType() async throws {
        #expect(try await Fix.check({ person in person.friends.contains { friend in friend.age > person.age } },
                                    swift: { person in person.friends.contains { $0.age > person.age } }) == ["👨‍👩‍👧"])
        #expect(try await Fix.check({ person in person.friends.contains { friend in person.age > friend.age } },
                                    swift: { person in person.friends.contains { person.age > $0.age } }) == ["José"])
        #expect(try await Fix.check({ person in person.friends.allSatisfy { friend in friend.shoe > person.shoe } },
                                    swift: { person in person.friends.allSatisfy { $0.shoe > person.shoe } }) == ["Ann", "ben", "👨‍👩‍👧"])
    }

    @Test
    func throughTheStore() async throws {
        let store = try await Fix.store()
        let older = try await store.fetch(FixPerson.self) { person in person.friends.contains { friend in friend.age > person.age } }
        #expect(older.map(\.id) == [4])
    }

    @Test
    func aProjectionMadeOutsideTheFilter() async throws {
        let store = try await Fix.store()
        let filter = person.friends.contains { $0.age > person.age }
        #expect(try await store.fetch(FixPerson.self, matching: filter).map(\.id) == [4])
    }

    @Test
    func aFilterBuiltAheadOfTimeAppliesToTheElement() async throws {
        let old = Projection<FixPerson, FixPerson>().age > 30
        let oldPet = Projection<FixPet, FixPet>().age > 30
        #expect(try await Fix.check({ $0.friends.contains { _ in old } }, swift: { $0.friends.contains { $0.age > 30 } }) == ["José", "👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.pets.contains { _ in oldPet } }, swift: { $0.pets.contains { $0.age > 30 } }) == ["José"])
        #expect(try await Fix.check({ person in old && person.pets.contains { _ in oldPet } }, swift: { $0.age > 30 && $0.pets.contains { $0.age > 30 } }) == ["José"])
    }

    // MARK: - Ambiguous projections

    /// Whether compiling `filter`, which wasn't built by a closure, throws because a projection could mean two people.
    private func isAmbiguous(_ filter: SwiftStorage.Filter<FixPerson>, sort: Array<Sort<FixPerson>> = []) throws -> Bool {
        let schema = try Schema(FixPerson.self)
        do {
            _ = try FilterCompiler.compile(filter, sort: sort, schema: schema)
            return false
        } catch .unsupportedKeyPath(let type, field: "self", let reason) {
            return ObjectIdentifier(type) == ObjectIdentifier(FixPerson.self) && reason.contains("could be the value being filtered")
        }
    }

    @Test
    func aProjectionUsedOnlyInsideASubqueryThrows() throws {
        let people = Stored(FixPerson.self)
        #expect(try isAmbiguous(people.contains { $0.age > person.age }))
        #expect(try isAmbiguous(people.contains { person.age < $0.age }))
        #expect(try isAmbiguous(people.contains { _ in person.age > 30 }))
        #expect(try isAmbiguous(people.allSatisfy { $0.age <= person.age }))
        #expect(try isAmbiguous(!people.contains { $0.age > person.age }))
        #expect(try isAmbiguous(people.count { $0.age > person.age } == 0))
        #expect(try isAmbiguous(people.contains { $0.pets.contains { $0.age > person.age } }))
        #expect(try isAmbiguous(Stored(FixPet.self).contains { pet in people.contains { $0.favoritePet == pet.name && $0.age > person.age } }))
    }

    @Test
    func anotherProjectionOutsideTheSubqueryDoesNotHelp() throws {
        let other = Projection<FixPerson, FixPerson>()
        #expect(try isAmbiguous(other.isActive && Stored(FixPerson.self).contains { $0.age > person.age }))
        #expect(try isAmbiguous(other.friends.contains { $0.age > person.age }))
    }

    @Test
    func ambiguousFiltersThrowFromTheStore() async throws {
        let store = try await Fix.store()
        let oldest: SwiftStorage.Filter<FixPerson> = !Stored(FixPerson.self).contains { $0.age > person.age }
        await #expect(throws: StoreError.self) { try await store.fetch(matching: oldest) }
        await #expect(throws: StoreError.self) { try await store.first(matching: oldest) }
        await #expect(throws: StoreError.self) { try await store.count(matching: oldest) }
        await #expect(throws: StoreError.self) { try await store.exists(matching: oldest) }
        await #expect(throws: StoreError.self) { try await store.delete(matching: oldest) }
        await #expect(throws: StoreError.self) { try await store.deleteAll(matching: oldest) }
        // in particular, nothing was deleted
        #expect(try await store.count(of: FixPerson.self) == 4)
    }

    @Test
    func unambiguousProjectionsDoNotThrow() throws {
        let people = Stored(FixPerson.self)
        // used outside the subquery too, in the filter or a sort
        #expect(try isAmbiguous(person.isActive && people.contains { $0.age > person.age }) == false)
        #expect(try isAmbiguous(person.friends.contains { $0.age > person.age }) == false)
        #expect(try isAmbiguous(people.contains { $0.age > person.age }, sort: [person.name.ascending()]) == false)
        // the subquery is over another type
        #expect(try isAmbiguous(Stored(FixPet.self).contains { $0.age > person.age }) == false)
        let pet = Projection<FixPet, FixPet>()
        #expect(try isAmbiguous(person.pets.contains { _ in pet.age > 3 }) == false)
        // built by a closure, whose argument is the only name for the outer person
        #expect(try isAmbiguous(Filter { p in people.contains { $0.age > p.age } }) == false)
        #expect(try isAmbiguous(Filter { _ in people.contains { _ in person.age > 30 } }) == false)
    }

    @Test
    func sortsAreCheckedToo() throws {
        let everyone = SwiftStorage.Filter<FixPerson>(and: [])
        let older: Projection<FixPerson, Int> = Stored(FixPerson.self).count { $0.age > person.age }
        #expect(try isAmbiguous(everyone, sort: [older.ascending()]))
        // a closure's sort isn't ambiguous, even when the filter wasn't built by one
        #expect(try isAmbiguous(everyone, sort: Sort.sorts { p in [p.friends.count { _ in person.age > 30 }.ascending()] }) == false)
    }

    @Test
    func anUnrelatedTypeThrows() throws {
        let item = Projection<FixItem, FixItem>()
        guard case .unsupportedKeyPath(let type, _, _)? = try Fix.error({ $0.pets.contains { pet in pet.name == item.name } }) else { Issue.record("expected an error"); return }
        #expect(ObjectIdentifier(type) == ObjectIdentifier(FixItem.self))
    }

    // MARK: - Operators

    @Test
    func equality() async throws {
        #expect(try await Fix.check({ p in p.pets.contains { $0.name == p.favoritePet } }, swift: { p in p.pets.contains { $0.name == p.favoritePet } }) == ["Ann", "José"])
        #expect(try await Fix.check({ p in p.pets.contains { p.favoritePet == $0.name } }, swift: { p in p.pets.contains { $0.name == p.favoritePet } }) == ["Ann", "José"])
        #expect(try await Fix.check({ p in p.pets.contains { $0.name != p.favoritePet } }, swift: { p in p.pets.contains { $0.name != p.favoritePet } }) == ["Ann"])
        #expect(try await Fix.check({ p in p.pets.contains { p.favoritePet != $0.name } }, swift: { p in p.pets.contains { $0.name != p.favoritePet } }) == ["Ann"])
    }

    @Test
    func optionalEquality() async throws {
        #expect(try await Fix.check({ p in p.friends.contains { $0.nickname == p.pet.nickname } }, swift: { p in p.friends.contains { $0.nickname == p.pet?.nickname } }) == [])
        // two nils are equal, as in Swift
        #expect(try await Fix.check({ p in p.friends.contains { $0.score != p.score } }, swift: { p in p.friends.contains { $0.score != p.score } }) == ["José", "👨‍👩‍👧"])
        #expect(try await Fix.check({ p in p.pets.contains { $0.nickname == p.pet.nickname } }, swift: { p in p.pets.contains { $0.nickname == p.pet?.nickname } }) == ["Ann", "José"])
    }

    @Test
    func ordering() async throws {
        #expect(try await Fix.check({ p in p.pets.contains { $0.age < p.shoe } }, swift: { p in p.pets.contains { $0.age < p.shoe } }) == ["Ann"])
        #expect(try await Fix.check({ p in p.pets.contains { $0.age <= p.shoe } }, swift: { p in p.pets.contains { $0.age <= p.shoe } }) == ["Ann"])
        #expect(try await Fix.check({ p in p.pets.contains { $0.age > p.shoe } }, swift: { p in p.pets.contains { $0.age > p.shoe } }) == ["Ann", "José"])
        #expect(try await Fix.check({ p in p.pets.contains { $0.age >= p.shoe } }, swift: { p in p.pets.contains { $0.age >= p.shoe } }) == ["Ann", "José"])
        #expect(try await Fix.check({ p in p.pets.contains { p.shoe < $0.age } }, swift: { p in p.pets.contains { p.shoe < $0.age } }) == ["Ann", "José"])
        #expect(try await Fix.check({ p in p.pets.contains { p.shoe >= $0.age } }, swift: { p in p.pets.contains { p.shoe >= $0.age } }) == ["Ann"])
    }

    @Test
    func enumsAndDates() async throws {
        #expect(try await Fix.check({ p in p.friends.contains { $0.level == p.level } }, swift: { p in p.friends.contains { $0.level == p.level } }) == ["👨‍👩‍👧"])
        #expect(try await Fix.check({ p in p.friends.contains { $0.level > p.level } }, swift: { p in p.friends.contains { $0.level > p.level } }) == ["José"])
        #expect(try await Fix.check({ p in p.friends.allSatisfy { $0.born < p.born } }, swift: { p in p.friends.allSatisfy { $0.born < p.born } }) == ["Ann", "ben", "👨‍👩‍👧"])
    }

    @Test
    func relationships() async throws {
        #expect(try await Fix.check({ p in p.friends.contains { $0.address == p.address } }, swift: { p in p.friends.contains { $0.address == p.address } }) == [])
        #expect(try await Fix.check({ p in p.friends.contains { $0.pet == p.pet } }, swift: { p in p.friends.contains { $0.pet == p.pet } }) == [])
        #expect(try await Fix.check({ p in p.friends.contains { $0.pet != p.pet } }, swift: { p in p.friends.contains { $0.pet != p.pet } }) == ["José", "👨‍👩‍👧"])
    }

    @Test
    func calculationsOnTheOuterValue() async throws {
        #expect(try await Fix.check({ p in p.pets.contains { $0.age * 2 > p.age + 20 } }, swift: { p in p.pets.contains { $0.age * 2 > p.age + 20 } }) == [])
        #expect(try await Fix.check({ p in p.pets.contains { $0.age * 2 > p.age - 15 } }, swift: { p in p.pets.contains { $0.age * 2 > p.age - 15 } }) == ["Ann", "José"])
        #expect(try await Fix.check({ p in p.codes.contains { $0.count == p.pets.count } }, swift: { p in p.codes.contains { $0.count == p.pets.count } }) == ["Ann", "👨‍👩‍👧"])
        #expect(try await Fix.check({ p in p.friends.contains { $0.name == (p.nickname ?? "Ann") } }, swift: { p in p.friends.contains { $0.name == (p.nickname ?? "Ann") } }) == [])
    }

    // MARK: - Text

    @Test
    func text() async throws {
        #expect(try await Fix.check({ p in p.pets.contains { $0.name.contains(p.favoritePet) } }, swift: { p in p.pets.contains { $0.name.contains(p.favoritePet) } }) == ["Ann", "José"])
        #expect(try await Fix.check({ p in p.pets.contains { $0.name.hasPrefix(p.favoritePet) } }, swift: { p in p.pets.contains { $0.name.hasPrefix(p.favoritePet) } }) == ["Ann", "José"])
        #expect(try await Fix.check({ p in p.pets.contains { $0.name.hasSuffix(p.favoritePet) } }, swift: { p in p.pets.contains { $0.name.hasSuffix(p.favoritePet) } }) == ["Ann", "José"])
        #expect(try await Fix.check({ p in p.pets.contains { $0.name.caseInsensitiveCompare(p.favoritePet) == .orderedSame } },
                                    swift: { p in p.pets.contains { $0.name.caseInsensitiveCompare(p.favoritePet) == .orderedSame } }) == ["Ann", "José"])
        #expect(try await Fix.check({ p in p.pets.contains { $0.name.localizedStandardContains(p.favoritePet) } },
                                    swift: { p in p.pets.contains { $0.name.localizedStandardContains(p.favoritePet) } }) == ["Ann", "José"])
    }

    // MARK: - contains(property)

    @Test
    func collectionsContainAProperty() async throws {
        #expect(try await Fix.check({ $0.tags.contains($0.favoriteTag) }, swift: { $0.tags.contains($0.favoriteTag) }) == ["Ann"])
        #expect(try await Fix.check({ $0.codes.contains($0.username) }, swift: { $0.codes.contains($0.username) }) == ["👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.numbers.contains($0.pets.count) }, swift: { $0.numbers.contains($0.pets.count) }) == ["Ann"])
        #expect(try await Fix.check({ $0.scores.keys.contains($0.favoriteTag) }, swift: { $0.scores.keys.contains($0.favoriteTag) }) == [])
        #expect(try await Fix.check({ $0.scores.values.contains($0.age + 56) }, swift: { $0.scores.values.contains($0.age + 56) }) == ["Ann"])
    }

    @Test
    func collectionsNeverContainNil() async throws {
        #expect(try await Fix.check({ $0.codes.contains($0.nickname) }, swift: { $0.nickname.map($0.codes.contains) ?? false }) == [])
        #expect(try await Fix.check({ $0.scores.values.contains($0.score) }, swift: { $0.score.map($0.scores.values.contains) ?? false }) == ["Ann"])
        #expect(try await Fix.check({ $0.scores.keys.contains($0.nickname) }, swift: { $0.nickname.map($0.scores.keys.contains) ?? false }) == [])
        #expect(try await Fix.check({ $0.tags.contains($0.nickname) }, swift: { $0.nickname.map($0.tags.contains) ?? false }) == [])
    }

    @Test
    func collectionsContainARelationship() async throws {
        #expect(try await Fix.check({ $0.pets.contains($0.pet) }, swift: { $0.pet.map($0.pets.contains) ?? false }) == ["Ann", "José"])
    }

    @Test
    func anOuterValueInANestedContains() async throws {
        #expect(try await Fix.check({ p in p.friends.contains { $0.tags.contains(p.address.city) } }, swift: { p in p.friends.contains { $0.tags.contains(p.address.city) } }) == [])
        #expect(try await Fix.check({ p in p.friends.contains { f in f.tags.contains { tag in Filter(p.tags.contains(tag)) } } },
                                    swift: { p in p.friends.contains { f in f.tags.contains { p.tags.contains($0) } } }) == ["José", "👨‍👩‍👧"])
    }

    // MARK: - Deeper

    @Test
    func twoLevelsUp() async throws {
        #expect(try await Fix.check({ p in p.friends.contains { f in f.pets.contains { pet in pet.age < f.shoe && pet.age < p.shoe } } },
                                    swift: { p in p.friends.contains { f in f.pets.contains { $0.age < f.shoe && $0.age < p.shoe } } }) == ["José"])
        #expect(try await Fix.check({ p in p.friends.contains { f in f.pets.contains { pet in pet.age < p.age } } },
                                    swift: { p in p.friends.contains { f in f.pets.contains { $0.age < p.age } } }) == ["José", "👨‍👩‍👧"])
    }

    @Test
    func outerFilters() async throws {
        #expect(try await Fix.check({ p in p.friends.contains { f in f.age < 20 || Filter(p.age < 20) } }, swift: { p in p.friends.contains { $0.age < 20 || p.age < 20 } })
                == ["José", "👨‍👩‍👧"])
        #expect(try await Fix.check({ p in p.friends.allSatisfy { f in f.isActive || Filter(p.isActive) } }, swift: { p in p.friends.allSatisfy { $0.isActive || p.isActive } }).count == 4)
        #expect(try await Fix.check({ p in p.pets.contains { _ in Filter(p.isActive) } }, swift: { p in p.pets.contains { _ in p.isActive } }) == ["Ann", "José"])
    }
}
