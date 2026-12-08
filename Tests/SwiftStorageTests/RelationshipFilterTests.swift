//
//  RelationshipFilterTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/3/26.
//

import Foundation
import Testing
import SQLiteSyntax
@testable import SwiftStorage

// Declared at file scope so their table names are stable (see RelationshipTableTests).

enum RelMood: String {
    case happy, grumpy, calm
}

struct RelToy: Equatable {
    let name: String
    let squeaks: Bool
}

struct RelAddress: Equatable {
    let city: String
    let zip: String?
}

struct RelPet: Identifiable, Equatable {
    let id: Int
    let name: String
    let age: Int
    let nickname: String?
    let favoriteToy: RelToy?
    let toys: Array<RelToy>
}

struct RelPerson: Identifiable, Equatable {
    let id: Int
    let name: String
    let age: Int
    let address: RelAddress
    let pet: RelPet?
    let pets: Array<RelPet>
    let tags: Array<String>
    let moods: Set<RelMood>
    let scores: Dictionary<String, Int>
    let toysByRoom: Dictionary<String, RelToy>
}

private let ball = RelToy(name: "ball", squeaks: true)
private let rope = RelToy(name: "rope", squeaks: false)
private let stick = RelToy(name: "stick", squeaks: false)

private let rex = RelPet(id: 1, name: "Rex", age: 5, nickname: nil, favoriteToy: ball, toys: [ball])
private let tom = RelPet(id: 2, name: "Tom", age: 2, nickname: "Tommy", favoriteToy: nil, toys: [])
private let max = RelPet(id: 3, name: "Max", age: 12, nickname: "Maxie", favoriteToy: nil, toys: [rope])
private let bo = RelPet(id: 4, name: "Bo", age: 1, nickname: nil, favoriteToy: rope, toys: [])
private let zed = RelPet(id: 5, name: "Zed", age: 9, nickname: "Z", favoriteToy: stick, toys: [ball, stick])

private let ann = RelPerson(id: 1, name: "Ann", age: 30, address: RelAddress(city: "Portland", zip: "97201"),
                            pet: rex, pets: [rex, tom], tags: ["swift", "rust"], moods: [.happy], scores: ["math": 90],
                            toysByRoom: ["den": ball])
private let ben = RelPerson(id: 2, name: "Ben", age: 17, address: RelAddress(city: "Seattle", zip: nil),
                            pet: nil, pets: [], tags: [], moods: [], scores: [:], toysByRoom: [:])
private let cat = RelPerson(id: 3, name: "Cat", age: 45, address: RelAddress(city: "Portland", zip: nil),
                            pet: max, pets: [max], tags: ["swift"], moods: [.grumpy, .calm], scores: ["math": 70, "art": 95],
                            toysByRoom: ["den": rope, "yard": stick])
private let dan = RelPerson(id: 4, name: "Dan", age: 60, address: RelAddress(city: "Boston", zip: "02101"),
                            pet: bo, pets: [bo, zed], tags: ["go"], moods: [.calm], scores: [:],
                            toysByRoom: ["yard": ball])

private let everyone = [ann, ben, cat, dan]

struct RelationshipFilterTests {

    private func people() async throws -> Store {
        let store = try Store(schema: try Schema(RelPerson.self))
        try await store.save(ann, ben, cat, dan)
        return store
    }

    /// Fetches with `filter` and checks the result is what `swift` picks out of the same values,
    /// so the database is held to Swift's semantics rather than to hand-picked answers.
    @discardableResult
    private func names(_ filter: (Matcher<RelPerson, RelPerson>) -> SwiftStorage.Filter<RelPerson>, swift: (RelPerson) -> Bool,
                       sourceLocation: SourceLocation = #_sourceLocation) async throws -> Array<String> {
        let store = try await people()
        let fetched = try await store.fetch(RelPerson.self, where: filter)
        #expect(fetched == everyone.filter(swift), sourceLocation: sourceLocation)
        return fetched.map(\.name)
    }

    private func sql(_ filter: (Matcher<RelPerson, RelPerson>) -> SwiftStorage.Filter<RelPerson>) throws -> (from: String, where: String, bindings: Array<SQLiteValue>) {
        let schema = try Schema(RelPerson.self)
        let compiled = try FilterCompiler.compile(filter(Matcher()), schema: schema)
        return (try compiled.from.sql(), try compiled.condition.sql(), compiled.bindings)
    }

    private func compileError(_ filter: (Matcher<RelPerson, RelPerson>) -> SwiftStorage.Filter<RelPerson>) throws -> StoreError? {
        // built outside the do, so the catch only sees the compiler's typed StoreError
        let schema = try Schema(RelPerson.self)
        do {
            _ = try FilterCompiler.compile(filter(Matcher()), schema: schema)
            return nil
        } catch {
            return error
        }
    }

    // MARK: - Capturing

    @Test
    func rootMatcherHasAnEmptyPath() {
        #expect(Matcher<RelPerson, RelPerson>().path.isEmpty)
    }

    @Test
    func filtersCanBeBuiltOutsideAFetch() async throws {
        let person = Matcher<RelPerson, RelPerson>()
        let filter = person.pets.contains { $0.age > 8 } && person.address.city == "Portland"
        let store = try await people()
        #expect(try await store.fetch(RelPerson.self, matching: filter).map(\.name) == ["Cat"])
    }

    @Test
    func elementFiltersStartAtTheElement() {
        #expect(Matcher<RelPet, RelPet>().path.isEmpty)
        #expect(Matcher<RelPet, RelPet>().age.path == [\RelPet.age])
    }

    @Test
    func memberLookupRecordsEachHop() {
        let matcher = Matcher<RelPerson, RelPerson>().pet.favoriteToy.name
        #expect(matcher.path == [\RelPerson.pet, \RelPet.favoriteToy, \RelToy.name])
        #expect(Matcher<RelPerson, RelPerson>().address.city.path == [\RelPerson.address, \RelAddress.city])
    }

    @Test
    func optionalHopsFlattenLikeOptionalChaining() {
        let base = Matcher<RelPerson, RelPerson>()
        // each of these only compiles with the expected type
        let _: Matcher<RelPerson, String> = base.address.city
        let _: Matcher<RelPerson, String?> = base.address.zip
        let _: Matcher<RelPerson, String?> = base.pet.name
        let _: Matcher<RelPerson, String?> = base.pet.nickname
        let _: Matcher<RelPerson, RelToy?> = base.pet.favoriteToy
        let _: Matcher<RelPerson, Bool?> = base.pet.favoriteToy.squeaks
        let _: Matcher<RelPerson, Int?> = base.pet.toys.count
    }

    @Test
    func sizeKeyPathsMatchTheCollectionsOwn() {
        #expect(Matcher<RelPerson, RelPerson>().pets.count.path == [\RelPerson.pets, \Array<RelPet>.count])
        #expect(\Array<RelPet>.count == Array<RelPet>.countKeyPath)
        #expect(\Array<RelPet>.isEmpty == Array<RelPet>.isEmptyKeyPath)
        #expect(\Set<RelMood>.count == Set<RelMood>.countKeyPath)
        #expect(\Dictionary<String, Int>.isEmpty == Dictionary<String, Int>.isEmptyKeyPath)
        #expect(\Array<RelPet>.count != Array<RelToy>.countKeyPath)
    }

    @Test
    func containsWhereCapturesTheElementFilter() {
        let filter = Matcher<RelPerson, RelPerson>().pets.contains { $0.age > 3 }
        guard case .quantified(.path(let path), .any, .compare(.path(let inner), .greater, .value(.integer(3))), _) = filter.node else {
            Issue.record("got \(filter.node)"); return
        }
        #expect(path.keyPaths == [\RelPerson.pets])
        #expect(inner.keyPaths == [\RelPet.age])
    }

    @Test
    func containsElementComparesTheElementItself() {
        let filter = Matcher<RelPerson, RelPerson>().tags.contains("swift")
        guard case .quantified(.path, .any, .compare(.path(let inner), .equal, .value(.text("swift"))), _) = filter.node else {
            Issue.record("got \(filter.node)"); return
        }
        #expect(inner.isEmpty)
    }

    @Test
    func allSatisfyCapturesAll() {
        let filter = Matcher<RelPerson, RelPerson>().moods.allSatisfy { $0 == .calm }
        guard case .quantified(_, .all, _, _) = filter.node else { Issue.record("got \(filter.node)"); return }
    }

    @Test
    func coalesceCapturesItsFallback() {
        let filter = (Matcher<RelPerson, RelPerson>().pet.age ?? 0) > 3
        guard case .compare(.coalesce(.path(let path), .value(.integer(0))), .greater, _) = filter.node else {
            Issue.record("got \(filter.node)"); return
        }
        #expect(path.keyPaths == [\RelPerson.pet, \RelPet.age])
    }

    // MARK: - Generated SQL

    @Test
    func noRelationshipsMeansNoJoins() throws {
        let (from, _, _) = try sql { $0.age > 1 }
        #expect(from == "Q_RelPerson")
    }

    @Test
    func toOneJoinsTheJoinTableThenTheTarget() throws {
        let (from, condition, bindings) = try sql { $0.address.city == "Portland" }
        #expect(from == "Q_RelPerson LEFT JOIN Q_RelPerson_address AS j1 ON j1.owner == Q_RelPerson.id LEFT JOIN Q_RelAddress AS t1 ON t1.id == j1.value")
        #expect(condition == "t1.city IS ?1")
        #expect(bindings == [.text("Portland")])
    }

    @Test
    func aRelationshipIsJoinedOnce() throws {
        let (from, condition, _) = try sql { $0.address.city == "Portland" && $0.address.zip != nil || $0.address.city == "Boston" }
        #expect(from == "Q_RelPerson LEFT JOIN Q_RelPerson_address AS j1 ON j1.owner == Q_RelPerson.id LEFT JOIN Q_RelAddress AS t1 ON t1.id == j1.value")
        #expect(condition == "t1.city IS ?1 AND t1.zip IS NOT ?2 OR t1.city IS ?3")
    }

    @Test
    func twoHopsChainJoins() throws {
        let (from, condition, _) = try sql { $0.pet.favoriteToy.name == "ball" }
        #expect(from == "Q_RelPerson LEFT JOIN Q_RelPerson_pet AS j1 ON j1.owner == Q_RelPerson.id LEFT JOIN Q_RelPet AS t1 ON t1.id == j1.value LEFT JOIN Q_RelPet_favoriteToy AS j2 ON j2.owner == t1.id LEFT JOIN Q_RelToy AS t2 ON t2.id == j2.value")
        #expect(condition == "t2.name IS ?1")
    }

    @Test
    func comparingARelationshipToNilOnlyJoinsTheJoinTable() throws {
        let (from, condition, bindings) = try sql { $0.pet == nil }
        #expect(from == "Q_RelPerson LEFT JOIN Q_RelPerson_pet AS j1 ON j1.owner == Q_RelPerson.id")
        #expect(condition == "j1.value IS ?1")
        #expect(bindings == [.null])
    }

    @Test
    func containsWhereIsExists() throws {
        let (from, condition, bindings) = try sql { $0.pets.contains { $0.age > 3 } }
        #expect(from == "Q_RelPerson")
        #expect(condition == "EXISTS ( SELECT 1 FROM Q_RelPerson_pets AS j1 JOIN Q_RelPet AS t1 ON t1.id == j1.value WHERE j1.owner == Q_RelPerson.id AND t1.age > ?1 )")
        #expect(bindings == [.integer(3)])
    }

    @Test
    func primitiveElementsCompareTheValueColumn() throws {
        let (_, condition, _) = try sql { $0.tags.contains("swift") }
        #expect(condition == "EXISTS ( SELECT 1 FROM Q_RelPerson_tags AS j1 WHERE j1.owner == Q_RelPerson.id AND j1.value IS ?1 )")
    }

    @Test
    func allSatisfyIsNotExistsAFailure() throws {
        let (_, condition, _) = try sql { $0.pets.allSatisfy { $0.age > 3 } }
        #expect(condition == "NOT EXISTS ( SELECT 1 FROM Q_RelPerson_pets AS j1 JOIN Q_RelPet AS t1 ON t1.id == j1.value WHERE j1.owner == Q_RelPerson.id AND t1.age > ?1 IS NOT TRUE )")
    }

    @Test
    func subqueriesKeepTheirJoinsAndAliasesApart() throws {
        let (from, condition, _) = try sql { $0.pet.name == "Rex" && $0.pets.contains { $0.favoriteToy.name == "ball" } }
        #expect(from == "Q_RelPerson LEFT JOIN Q_RelPerson_pet AS j1 ON j1.owner == Q_RelPerson.id LEFT JOIN Q_RelPet AS t1 ON t1.id == j1.value")
        #expect(condition == "t1.name IS ?1 AND EXISTS ( SELECT 1 FROM Q_RelPerson_pets AS j2 JOIN Q_RelPet AS t2 ON t2.id == j2.value LEFT JOIN Q_RelPet_favoriteToy AS j3 ON j3.owner == t2.id LEFT JOIN Q_RelToy AS t3 ON t3.id == j3.value WHERE j2.owner == Q_RelPerson.id AND t3.name IS ?2 )")
    }

    @Test
    func nestedContainsCorrelatesToTheEnclosingElement() throws {
        let (_, condition, _) = try sql { $0.pets.contains { $0.toys.contains { $0.squeaks == true } } }
        #expect(condition == "EXISTS ( SELECT 1 FROM Q_RelPerson_pets AS j1 JOIN Q_RelPet AS t1 ON t1.id == j1.value WHERE j1.owner == Q_RelPerson.id AND EXISTS ( SELECT 1 FROM Q_RelPet_toys AS j2 JOIN Q_RelToy AS t2 ON t2.id == j2.value WHERE j2.owner == t1.id AND t2.squeaks IS ?1 ) )")
    }

    @Test
    func countIsASubquery() throws {
        let (_, condition, _) = try sql { $0.pets.count >= 2 }
        #expect(condition == "( SELECT count ( * ) FROM Q_RelPerson_pets AS j1 WHERE j1.owner == Q_RelPerson.id ) >= ?1")
    }

    @Test
    func isEmptyIsNotExists() throws {
        let (_, condition, _) = try sql { $0.tags.isEmpty == true }
        // parenthesized: NOT binds more loosely than IS
        #expect(condition == "( NOT EXISTS ( SELECT 1 FROM Q_RelPerson_tags AS j1 WHERE j1.owner == Q_RelPerson.id ) ) IS ?1")
    }

    @Test
    func coalesceIsCoalesce() throws {
        let (_, condition, bindings) = try sql { ($0.pet.age ?? 0) > 3 }
        #expect(condition == "coalesce ( t1.age , ?1 ) > ?2")
        #expect(bindings == [.integer(0), .integer(3)])
    }

    // MARK: - To-one

    @Test
    func toOneProperty() async throws {
        let found = try await names({ $0.address.city == "Portland" }, swift: { $0.address.city == "Portland" })
        #expect(found == ["Ann", "Cat"])
    }

    @Test
    func toOneOptionalProperty() async throws {
        let found = try await names({ $0.address.zip == nil }, swift: { $0.address.zip == nil })
        #expect(found == ["Ben", "Cat"])
    }

    @Test
    func toOneOrdering() async throws {
        let found = try await names({ $0.address.city < "Q" }, swift: { $0.address.city < "Q" })
        #expect(found == ["Ann", "Cat", "Dan"])
    }

    @Test
    func toOneStringMatching() async throws {
        let found = try await names({ $0.address.city.hasPrefix("Po") }, swift: { $0.address.city.hasPrefix("Po") })
        #expect(found == ["Ann", "Cat"])
    }

    @Test
    func toOneMembership() async throws {
        let found = try await names({ ["Boston", "Seattle"].contains($0.address.city) }, swift: { ["Boston", "Seattle"].contains($0.address.city) })
        #expect(found == ["Ben", "Dan"])
    }

    @Test
    func optionalRelationshipEqualsNil() async throws {
        let found = try await names({ $0.pet == nil }, swift: { $0.pet == nil })
        #expect(found == ["Ben"])
    }

    @Test
    func optionalRelationshipNotEqualToNil() async throws {
        let found = try await names({ $0.pet != nil }, swift: { $0.pet != nil })
        #expect(found == ["Ann", "Cat", "Dan"])
    }

    @Test
    func propertyThroughAnOptionalRelationship() async throws {
        let found = try await names({ $0.pet.name == "Max" }, swift: { $0.pet?.name == "Max" })
        #expect(found == ["Cat"])
    }

    @Test
    func nilRelationshipMakesItsPropertiesNil() async throws {
        // Ben has no pet, so his pet's name is nil, as `?.` makes it
        let found = try await names({ $0.pet.nickname == nil }, swift: { $0.pet?.nickname == nil })
        #expect(found == ["Ann", "Ben", "Dan"])
    }

    @Test
    func notEqualKeepsNilRelationships() async throws {
        let found = try await names({ $0.pet.name != "Rex" }, swift: { $0.pet?.name != "Rex" })
        #expect(found == ["Ben", "Cat", "Dan"])
    }

    @Test
    func negationKeepsNilRelationships() async throws {
        let found = try await names({ !($0.pet.name == "Rex") }, swift: { !($0.pet?.name == "Rex") })
        #expect(found == ["Ben", "Cat", "Dan"])
    }

    @Test
    func optionalMembershipThroughARelationship() async throws {
        let found = try await names({ ["Rex", "Bo"].contains($0.pet.name) }, swift: { ["Rex", "Bo"].contains($0.pet?.name) })
        #expect(found == ["Ann", "Dan"])
    }

    @Test
    func twoOptionalHops() async throws {
        let found = try await names({ $0.pet.favoriteToy.name == "rope" }, swift: { $0.pet?.favoriteToy?.name == "rope" })
        #expect(found == ["Dan"])
    }

    @Test
    func twoOptionalHopsToNil() async throws {
        let found = try await names({ $0.pet.favoriteToy == nil }, swift: { $0.pet?.favoriteToy == nil })
        #expect(found == ["Ben", "Cat"])
    }

    @Test
    func coalesceOrdersThroughAnOptionalRelationship() async throws {
        let found = try await names({ ($0.pet.age ?? 0) > 3 }, swift: { ($0.pet?.age ?? 0) > 3 })
        #expect(found == ["Ann", "Cat"])
    }

    @Test
    func coalesceFallbackApplies() async throws {
        let found = try await names({ ($0.pet.age ?? 100) > 50 }, swift: { ($0.pet?.age ?? 100) > 50 })
        #expect(found == ["Ben"])
    }

    @Test
    func relationshipPropertiesCompareToRootColumns() async throws {
        let found = try await names({ $0.pet.age == 5 || ($0.pet.age ?? 0) < $0.age }, swift: { $0.pet?.age == 5 || ($0.pet?.age ?? 0) < $0.age })
        #expect(found == ["Ann", "Ben", "Cat", "Dan"])
    }

    @Test
    func theSameTypeThroughDifferentRelationships() async throws {
        let found = try await names({ $0.pet.name == "Bo" && $0.pets.contains { $0.name == "Zed" } },
                                    swift: { $0.pet?.name == "Bo" && $0.pets.contains { $0.name == "Zed" } })
        #expect(found == ["Dan"])
    }

    // MARK: - To-many

    @Test
    func containsWhere() async throws {
        let found = try await names({ $0.pets.contains { $0.age > 8 } }, swift: { $0.pets.contains { $0.age > 8 } })
        #expect(found == ["Cat", "Dan"])
    }

    @Test
    func containsWhereOnAnEmptyCollectionIsFalse() async throws {
        let found = try await names({ $0.pets.contains { $0.age >= 0 } }, swift: { $0.pets.contains { $0.age >= 0 } })
        #expect(found == ["Ann", "Cat", "Dan"])
    }

    @Test
    func allSatisfy() async throws {
        let found = try await names({ $0.pets.allSatisfy { $0.age < 10 } }, swift: { $0.pets.allSatisfy { $0.age < 10 } })
        #expect(found == ["Ann", "Ben", "Dan"])
    }

    @Test
    func allSatisfyCountsNilAsFailing() async throws {
        // Tom has a nickname and Rex doesn't; nil != "Tommy" is true in Swift, and must be here too
        let found = try await names({ $0.pets.allSatisfy { $0.nickname != "Tommy" } }, swift: { $0.pets.allSatisfy { $0.nickname != "Tommy" } })
        #expect(found == ["Ben", "Cat", "Dan"])
        let named = try await names({ $0.pets.allSatisfy { ($0.nickname ?? "").hasPrefix("M") } }, swift: { $0.pets.allSatisfy { ($0.nickname ?? "").hasPrefix("M") } })
        #expect(named == ["Ben", "Cat"])
    }

    @Test
    func negatedContainsWhere() async throws {
        let found = try await names({ !$0.pets.contains { $0.name == "Rex" } }, swift: { !$0.pets.contains { $0.name == "Rex" } })
        #expect(found == ["Ben", "Cat", "Dan"])
    }

    @Test
    func containsWhereWithSeveralConditions() async throws {
        // the same pet must match both: Dan has a young pet and a pet named Zed, but they aren't the same pet
        let found = try await names({ $0.pets.contains { $0.age < 3 && $0.name == "Zed" } }, swift: { $0.pets.contains { $0.age < 3 && $0.name == "Zed" } })
        #expect(found == [])
        let either = try await names({ $0.pets.contains { $0.age < 3 } && $0.pets.contains { $0.name == "Zed" } },
                                     swift: { $0.pets.contains { $0.age < 3 } && $0.pets.contains { $0.name == "Zed" } })
        #expect(either == ["Dan"])
    }

    @Test
    func containsWhereThroughAToOneHop() async throws {
        let found = try await names({ $0.pets.contains { $0.favoriteToy.squeaks == true } }, swift: { $0.pets.contains { $0.favoriteToy?.squeaks == true } })
        #expect(found == ["Ann"])
    }

    @Test
    func nestedContainsWhere() async throws {
        let found = try await names({ $0.pets.contains { $0.toys.contains { $0.name == "stick" } } },
                                    swift: { $0.pets.contains { $0.toys.contains { $0.name == "stick" } } })
        #expect(found == ["Dan"])
    }

    @Test
    func countThroughAnOptionalRelationship() async throws {
        let found = try await names({ $0.pet.toys.count == 1 }, swift: { $0.pet?.toys.count == 1 })
        #expect(found == ["Ann", "Cat"])
    }

    @Test
    func primitiveContains() async throws {
        let found = try await names({ $0.tags.contains("swift") }, swift: { $0.tags.contains("swift") })
        #expect(found == ["Ann", "Cat"])
    }

    @Test
    func primitiveContainsWhere() async throws {
        let found = try await names({ $0.tags.contains { $0.hasPrefix("r") || $0 == "go" } }, swift: { $0.tags.contains { $0.hasPrefix("r") || $0 == "go" } })
        #expect(found == ["Ann", "Dan"])
    }

    @Test
    func primitiveAllSatisfy() async throws {
        let found = try await names({ $0.tags.allSatisfy { $0.hasSuffix("t") } }, swift: { $0.tags.allSatisfy { $0.hasSuffix("t") } })
        #expect(found == ["Ann", "Ben", "Cat"])
    }

    @Test
    func setOfEnumsContains() async throws {
        let found = try await names({ $0.moods.contains(.calm) }, swift: { $0.moods.contains(.calm) })
        #expect(found == ["Cat", "Dan"])
    }

    @Test
    func setOfEnumsAllSatisfy() async throws {
        let found = try await names({ $0.moods.allSatisfy { $0 != .happy } }, swift: { $0.moods.allSatisfy { $0 != .happy } })
        #expect(found == ["Ben", "Cat", "Dan"])
    }

    @Test
    func count() async throws {
        let found = try await names({ $0.pets.count >= 2 }, swift: { $0.pets.count >= 2 })
        #expect(found == ["Ann", "Dan"])
        let one = try await names({ $0.tags.count == 1 }, swift: { $0.tags.count == 1 })
        #expect(one == ["Cat", "Dan"])
    }

    @Test
    func isEmpty() async throws {
        let found = try await names({ $0.pets.isEmpty == true }, swift: { $0.pets.isEmpty })
        #expect(found == ["Ben"])
        let moods = try await names({ $0.moods.isEmpty == false }, swift: { !$0.moods.isEmpty })
        #expect(moods == ["Ann", "Cat", "Dan"])
    }

    @Test
    func dictionarySize() async throws {
        let found = try await names({ $0.scores.count == 2 }, swift: { $0.scores.count == 2 })
        #expect(found == ["Cat"])
        let empty = try await names({ $0.scores.isEmpty == true }, swift: { $0.scores.isEmpty })
        #expect(empty == ["Ben", "Dan"])
    }

    @Test
    func countThroughANilRelationshipIsNil() async throws {
        let found = try await names({ $0.pet.toys.count == nil }, swift: { $0.pet?.toys.count == nil })
        #expect(found == ["Ben"])
    }

    @Test
    func filtersOnElementTypesDirectly() async throws {
        let store = try await people()
        let pets = try await store.fetch(RelPet.self) { $0.toys.contains { $0.squeaks == true } }
        #expect(pets.map(\.name) == ["Rex", "Zed"])
    }

    // MARK: - Comparing stored values

    @Test
    func identifiableValuesCompareById() throws {
        let (from, condition, bindings) = try sql { $0.pet == rex }
        #expect(from == "Q_RelPerson LEFT JOIN Q_RelPerson_pet AS j1 ON j1.owner == Q_RelPerson.id")
        #expect(condition == "j1.value IS ?1")
        #expect(bindings == [.integer(1)])
    }

    @Test
    func otherValuesCompareFieldByField() throws {
        let (from, condition, bindings) = try sql { $0.address == RelAddress(city: "Portland", zip: nil) }
        #expect(from == "Q_RelPerson LEFT JOIN Q_RelPerson_address AS j1 ON j1.owner == Q_RelPerson.id LEFT JOIN Q_RelAddress AS t1 ON t1.id == j1.value")
        #expect(condition == "j1.value NOT NULL AND ( t1.city IS ?1 AND t1.zip IS ?2 )")
        #expect(bindings == [.text("Portland"), .null])
    }

    @Test
    func relationshipsCompareToRelationships() throws {
        let (_, condition, _) = try sql { $0.pet == $0.pet }
        #expect(condition == "j1.value IS j1.value")
    }

    @Test
    func identifiableRelationshipEqualsValue() async throws {
        let found = try await names({ $0.pet == rex }, swift: { $0.pet == rex })
        #expect(found == ["Ann"])
    }

    @Test
    func identifiableRelationshipNotEqualToValueKeepsNils() async throws {
        let found = try await names({ $0.pet != rex }, swift: { $0.pet != rex })
        #expect(found == ["Ben", "Cat", "Dan"])
    }

    @Test
    func identifiableValuesMatchTheirRowWhateverTheirFields() async throws {
        // the id says which row it is; the stored copy is the one being compared
        let renamed = RelPet(id: 1, name: "Rexy", age: 6, nickname: "R", favoriteToy: nil, toys: [])
        let store = try await people()
        #expect(try await store.fetch(RelPerson.self) { $0.pet == renamed }.map(\.name) == ["Ann"])
    }

    @Test
    func valueRelationshipEqualsValue() async throws {
        let portland = RelAddress(city: "Portland", zip: nil)
        let found = try await names({ $0.address == portland }, swift: { $0.address == portland })
        #expect(found == ["Cat"])
        let downtown = RelAddress(city: "Portland", zip: "97201")
        #expect(try await names({ $0.address == downtown }, swift: { $0.address == downtown }) == ["Ann"])
    }

    @Test
    func valueRelationshipNotEqualToValue() async throws {
        let portland = RelAddress(city: "Portland", zip: nil)
        let found = try await names({ $0.address != portland }, swift: { $0.address != portland })
        #expect(found == ["Ann", "Ben", "Dan"])
    }

    @Test
    func valueThroughAnOptionalRelationship() async throws {
        let found = try await names({ $0.pet.favoriteToy == ball }, swift: { $0.pet?.favoriteToy == ball })
        #expect(found == ["Ann"])
        let quiet = RelToy(name: "ball", squeaks: false)
        #expect(try await names({ $0.pet.favoriteToy == quiet }, swift: { $0.pet?.favoriteToy == quiet }) == [])
    }

    @Test
    func notEqualThroughAnOptionalRelationshipKeepsNils() async throws {
        let found = try await names({ $0.pet.favoriteToy != ball }, swift: { $0.pet?.favoriteToy != ball })
        #expect(found == ["Ben", "Cat", "Dan"])
    }

    @Test
    func collectionContainsAValue() async throws {
        let found = try await names({ $0.pets.contains(tom) }, swift: { $0.pets.contains(tom) })
        #expect(found == ["Ann"])
    }

    @Test
    func elementEqualsAValue() async throws {
        let found = try await names({ $0.pets.contains { $0 == zed } }, swift: { $0.pets.contains { $0 == zed } })
        #expect(found == ["Dan"])
    }

    @Test
    func elementRelationshipEqualsAValue() async throws {
        let found = try await names({ $0.pets.contains { $0.favoriteToy == stick } }, swift: { $0.pets.contains { $0.favoriteToy == stick } })
        #expect(found == ["Dan"])
    }

    @Test
    func relationshipIsOneOfSeveralValues() async throws {
        let found = try await names({ [rex, max].contains($0.pet) }, swift: { $0.pet.map { [rex, max].contains($0) } ?? false })
        #expect(found == ["Ann", "Cat"])
        let orNone = try await names({ ([nil, rex] as Array<RelPet?>).contains($0.pet) }, swift: { [nil, rex].contains($0.pet) })
        #expect(orNone == ["Ann", "Ben"])
    }

    @Test
    func valueRelationshipIsOneOfSeveralValues() async throws {
        let places = [ann.address, dan.address]
        let found = try await names({ places.contains($0.address) }, swift: { places.contains($0.address) })
        #expect(found == ["Ann", "Dan"])
        let toys = try await names({ [ball, rope].contains($0.pet.favoriteToy) }, swift: { [ball, rope].contains($0.pet?.favoriteToy) })
        #expect(toys == ["Ann", "Dan"])
        let orNone = try await names({ ([nil, ball] as Array<RelToy?>).contains($0.pet.favoriteToy) },
                                     swift: { [nil, ball].contains($0.pet.flatMap(\.favoriteToy)) })
        #expect(orNone == ["Ann", "Ben", "Cat"])
        let neither = try await names({ ![ball, rope].contains($0.pet.favoriteToy) }, swift: { ![ball, rope].contains($0.pet?.favoriteToy) })
        #expect(neither == ["Ben", "Cat"])
    }

    @Test
    func valuesHoldingCollectionsCannotBeSearchedFor() throws {
        let matcher = Matcher<RelPerson, Array<String>>(operand: .path([.property(\RelPerson.tags)]))
        let filter = [["swift"]].contains(matcher)
        #expect(throws: (any Error).self) { try FilterCompiler.compile(filter, schema: try Schema(RelPerson.self)) }
    }

    @Test
    func relationshipEqualsItself() async throws {
        let found = try await names({ $0.pet == $0.pet }, swift: { $0.pet == $0.pet })
        #expect(found == ["Ann", "Ben", "Cat", "Dan"])
    }

    @Test
    func valueRelationshipsCompareFieldByField() async throws {
        let pairs = [
            RelPair(name: "same", first: ball, second: ball),
            RelPair(name: "different", first: ball, second: rope),
            RelPair(name: "both nil", first: nil, second: nil),
            RelPair(name: "one nil", first: rope, second: nil),
            RelPair(name: "one field differs", first: RelToy(name: "ball", squeaks: false), second: ball),
        ]
        let store = try Store(schema: try Schema(RelPair.self))
        try await store.save(pairs[0], pairs[1], pairs[2], pairs[3], pairs[4])
        let equal = try await store.fetch(RelPair.self) { $0.first == $0.second }
        #expect(equal == pairs.filter { $0.first == $0.second })
        #expect(equal.map(\.name) == ["same", "both nil"])
        let unequal = try await store.fetch(RelPair.self) { $0.first != $0.second }
        #expect(unequal == pairs.filter { $0.first != $0.second })
    }

    @Test
    func elementTypesCompareToValuesDirectly() async throws {
        let store = try await people()
        #expect(try await store.fetch(RelPet.self) { $0.favoriteToy == rope }.map(\.name) == ["Bo"])
    }

    // MARK: - Dictionaries

    @Test
    func subscriptCapturesTheKey() {
        let matcher = Matcher<RelPerson, RelPerson>().scores["math"]
        guard case .path(let components) = matcher.operand, components.count == 2,
              case .key(.value(.text("math"))) = components[1] else { Issue.record("got \(matcher.operand)"); return }
        #expect(matcher.path == [\RelPerson.scores])
    }

    @Test
    func aKeyIsALeftJoinOnItsRow() throws {
        let (from, condition, bindings) = try sql { $0.scores["math"] == 90 }
        #expect(from == "Q_RelPerson LEFT JOIN Q_RelPerson_scores AS j1 ON j1.owner == Q_RelPerson.id AND j1.\"key\" == ?1")
        #expect(condition == "j1.value IS ?2")
        #expect(bindings == [.text("math"), .integer(90)])
    }

    @Test
    func eachKeyIsJoinedOnce() throws {
        let (from, condition, bindings) = try sql { $0.scores["math"] == 50 && $0.scores["art"] != $0.scores["math"] }
        #expect(from == "Q_RelPerson LEFT JOIN Q_RelPerson_scores AS j1 ON j1.owner == Q_RelPerson.id AND j1.\"key\" == ?1 LEFT JOIN Q_RelPerson_scores AS j2 ON j2.owner == Q_RelPerson.id AND j2.\"key\" == ?3")
        #expect(condition == "j1.value IS ?2 AND j2.value IS NOT j1.value")
        #expect(bindings == [.text("math"), .integer(50), .text("art")])
    }

    @Test
    func keysAndValuesAreSearchedLikeCollections() throws {
        let (_, keys, _) = try sql { $0.scores.keys.contains("art") }
        #expect(keys == "EXISTS ( SELECT 1 FROM Q_RelPerson_scores AS j1 WHERE j1.owner == Q_RelPerson.id AND j1.\"key\" IS ?1 )")
        let (_, values, _) = try sql { $0.toysByRoom.values.contains { $0.squeaks == true } }
        #expect(values == "EXISTS ( SELECT 1 FROM Q_RelPerson_toysByRoom AS j1 JOIN Q_RelToy AS t1 ON t1.id == j1.value WHERE j1.owner == Q_RelPerson.id AND t1.squeaks IS ?1 )")
    }

    @Test
    func valueForAKey() async throws {
        let found = try await names({ $0.scores["math"] == 90 }, swift: { $0.scores["math"] == 90 })
        #expect(found == ["Ann"])
    }

    @Test
    func aMissingKeyIsNil() async throws {
        let missing = try await names({ $0.scores["math"] == nil }, swift: { $0.scores["math"] == nil })
        #expect(missing == ["Ben", "Dan"])
        let other = try await names({ $0.scores["math"] != 90 }, swift: { $0.scores["math"] != 90 })
        #expect(other == ["Ben", "Cat", "Dan"])
    }

    @Test
    func aMissingKeyCanBeDefaulted() async throws {
        let found = try await names({ ($0.scores["art"] ?? 0) < 50 }, swift: { $0.scores["art", default: 0] < 50 })
        #expect(found == ["Ann", "Ben", "Dan"])
    }

    @Test
    func valueForAKeyInAList() async throws {
        let found = try await names({ [70, 95].contains($0.scores["math"]) }, swift: { [70, 95].contains($0.scores["math"]) })
        #expect(found == ["Cat"])
    }

    @Test
    func valuesForTwoKeys() async throws {
        let found = try await names({ ($0.scores["art"] ?? 0) > ($0.scores["math"] ?? 0) },
                                    swift: { $0.scores["art", default: 0] > $0.scores["math", default: 0] })
        #expect(found == ["Cat"])
    }

    @Test
    func propertyOfAStoredValueForAKey() async throws {
        let found = try await names({ $0.toysByRoom["den"].name == "rope" }, swift: { $0.toysByRoom["den"]?.name == "rope" })
        #expect(found == ["Cat"])
        let missing = try await names({ $0.toysByRoom["den"].squeaks == nil }, swift: { $0.toysByRoom["den"]?.squeaks == nil })
        #expect(missing == ["Ben", "Dan"])
    }

    @Test
    func storedValueForAKeyComparesToAValue() async throws {
        let found = try await names({ $0.toysByRoom["yard"] == ball }, swift: { $0.toysByRoom["yard"] == ball })
        #expect(found == ["Dan"])
        let others = try await names({ $0.toysByRoom["yard"] != ball }, swift: { $0.toysByRoom["yard"] != ball })
        #expect(others == ["Ann", "Ben", "Cat"])
    }

    @Test
    func storedValueForAKeyComparesToNil() async throws {
        let found = try await names({ $0.toysByRoom["den"] == nil }, swift: { $0.toysByRoom["den"] == nil })
        #expect(found == ["Ben", "Dan"])
    }

    @Test
    func storedValueForAKeyComparesToARelationship() async throws {
        // Ann's den toy and Rex's favorite are both a squeaky ball; Dan's Bo likes rope but Dan has no den
        let found = try await names({ $0.toysByRoom["den"] == $0.pet.favoriteToy }, swift: { $0.toysByRoom["den"] == $0.pet?.favoriteToy })
        #expect(found == ["Ann", "Ben"])
    }

    @Test
    func keysContains() async throws {
        let found = try await names({ $0.scores.keys.contains("art") }, swift: { $0.scores.keys.contains("art") })
        #expect(found == ["Cat"])
    }

    @Test
    func valuesContains() async throws {
        let found = try await names({ $0.scores.values.contains(90) }, swift: { $0.scores.values.contains(90) })
        #expect(found == ["Ann"])
        let toys = try await names({ $0.toysByRoom.values.contains(ball) }, swift: { $0.toysByRoom.values.contains(ball) })
        #expect(toys == ["Ann", "Dan"])
    }

    @Test
    func keysAndValuesContainsWhere() async throws {
        let keys = try await names({ $0.toysByRoom.keys.contains { $0.hasPrefix("y") } }, swift: { $0.toysByRoom.keys.contains { $0.hasPrefix("y") } })
        #expect(keys == ["Cat", "Dan"])
        let values = try await names({ $0.toysByRoom.values.contains { $0.squeaks == false } }, swift: { $0.toysByRoom.values.contains { $0.squeaks == false } })
        #expect(values == ["Cat"])
    }

    @Test
    func valuesAllSatisfy() async throws {
        let found = try await names({ $0.scores.values.allSatisfy { $0 > 80 } }, swift: { $0.scores.values.allSatisfy { $0 > 80 } })
        #expect(found == ["Ann", "Ben", "Dan"])
        let keys = try await names({ $0.scores.keys.allSatisfy { $0 == "math" } }, swift: { $0.scores.keys.allSatisfy { $0 == "math" } })
        #expect(keys == ["Ann", "Ben", "Dan"])
    }

    @Test
    func countOfADictionary() async throws {
        let found = try await names({ $0.toysByRoom.count == 2 }, swift: { $0.toysByRoom.count == 2 })
        #expect(found == ["Cat"])
    }

    // MARK: - Bool properties

    @Test
    func boolPropertiesOfElements() async throws {
        let some = try await names({ $0.toysByRoom.values.contains { $0.squeaks } }, swift: { $0.toysByRoom.values.contains { $0.squeaks } })
        #expect(some == ["Ann", "Dan"])
        let every = try await names({ $0.toysByRoom.values.allSatisfy { $0.squeaks } }, swift: { $0.toysByRoom.values.allSatisfy { $0.squeaks } })
        #expect(every == ["Ann", "Ben", "Dan"])
        let nested = try await names({ $0.pets.contains { $0.toys.contains { $0.squeaks } } }, swift: { $0.pets.contains { $0.toys.contains { $0.squeaks } } })
        #expect(nested == ["Ann", "Dan"])
        let negated = try await names({ $0.pets.contains { $0.toys.contains { !$0.squeaks } } }, swift: { $0.pets.contains { $0.toys.contains { !$0.squeaks } } })
        #expect(negated == ["Cat", "Dan"])
    }

    @Test
    func boolPropertiesOfElementsFillFilterArrays() async throws {
        let mixed = try await names({ $0.toysByRoom.values.contains { SwiftStorage.Filter(and: [$0.squeaks, $0.name == "ball"]) } },
                                    swift: { $0.toysByRoom.values.contains { $0.squeaks && $0.name == "ball" } })
        #expect(mixed == ["Ann", "Dan"])
        let either = try await names({ $0.toysByRoom.values.allSatisfy { SwiftStorage.Filter(or: [$0.squeaks, $0.name == "rope"]) } },
                                     swift: { $0.toysByRoom.values.allSatisfy { $0.squeaks || $0.name == "rope" } })
        #expect(either == ["Ann", "Ben", "Dan"])
        let nested = try await names({ $0.pets.contains { SwiftStorage.Filter(and: [$0.toys.contains { $0.squeaks }, $0.age > 6]) } },
                                     swift: { $0.pets.contains { $0.toys.contains { $0.squeaks } && $0.age > 6 } })
        #expect(nested == ["Dan"])
        let bareOnly = try await names({ $0.pets.contains { $0.toys.contains { SwiftStorage.Filter(or: [$0.squeaks]) } } },
                                       swift: { $0.pets.contains { $0.toys.contains { $0.squeaks } } })
        #expect(bareOnly == ["Ann", "Dan"])
    }

    // MARK: - Errors

    @Test
    func propertiesOfAPrimitiveValueForAKeyThrow() throws {
        let error = try compileError { $0.scores["math"].description == "90" }
        guard case .unsupportedKeyPath(let type, let field, _)? = error else { Issue.record("got \(String(describing: error))"); return }
        #expect(ObjectIdentifier(type) == ObjectIdentifier(RelPerson.self))
        #expect(field == "scores")
    }

    @Test
    func storedValuesForAKeyOnlyCompareWithEquality() throws {
        let error = try compileError { _ in
            SwiftStorage.Filter<RelPerson>(.compare(.path([.property(\RelPerson.toysByRoom), .key(.value(.text("den")))]), .less, FilterOperand(ball)))
        }
        guard case .unsupportedKeyPath? = error else { Issue.record("got \(String(describing: error))"); return }
    }

    @Test
    func unstorableKeysThrow() throws {
        let error = try compileError { _ in
            SwiftStorage.Filter<RelPerson>(.compare(.path([.property(\RelPerson.scores), .key(.unsupported(TypeDescriptor.for(RelToy.self)))]), .equal, .value(.integer(1))))
        }
        guard case .unsupportedValue? = error else { Issue.record("got \(String(describing: error))"); return }
    }

    @Test
    func comparingARelationshipToAPrimitiveThrows() throws {
        let filter = SwiftStorage.Filter<RelPerson>(.compare(FilterOperand(Matcher<RelPerson, RelPerson>().pet), .equal, .value(.text("Rex"))))
        let error = try compileError { _ in filter }
        guard case .unsupportedKeyPath(let type, let field, _)? = error else { Issue.record("got \(String(describing: error))"); return }
        #expect(ObjectIdentifier(type) == ObjectIdentifier(RelPerson.self))
        #expect(field == "pet")
    }

    @Test
    func comparingARelationshipToAValueHoldingACollectionThrows() throws {
        let crate = RelCrate(label: "a", items: ["x"])
        let filter = SwiftStorage.Filter<RelPerson>(.compare(FilterOperand(Matcher<RelPerson, RelPerson>().address), .equal, FilterOperand(crate)))
        let error = try compileError { _ in filter }
        guard case .unsupportedValue(let type)? = error else { Issue.record("got \(String(describing: error))"); return }
        #expect(ObjectIdentifier(type) == ObjectIdentifier(RelCrate.self))
    }

    @Test
    func comparingRelationshipsHoldingCollectionsThrows() throws {
        let schema = try Schema(RelShelf.self)
        do {
            _ = try FilterCompiler.compile(Matcher<RelShelf, RelShelf>().top == Matcher<RelShelf, RelShelf>().spare, schema: schema)
            Issue.record("expected an error")
        } catch {
            guard case .unsupportedKeyPath(let type, let field, _) = error else { Issue.record("got \(error)"); return }
            #expect(ObjectIdentifier(type) == ObjectIdentifier(RelCrate.self))
            #expect(field == "items")
        }
    }

    @Test
    func orderingStoredValuesThrows() throws {
        let filter = SwiftStorage.Filter<RelPerson>(.compare(FilterOperand(Matcher<RelPerson, RelPerson>().pet), .less, FilterOperand(rex)))
        let error = try compileError { _ in filter }
        guard case .unsupportedKeyPath? = error else { Issue.record("got \(String(describing: error))"); return }
    }

    @Test
    func propertiesOfPrimitivesThrow() throws {
        let error = try compileError { $0.name.utf8.count == 3 }
        guard case .unsupportedKeyPath(_, let field, _)? = error else { Issue.record("got \(String(describing: error))"); return }
        #expect(field == "name")
    }

    @Test
    func propertiesOfPrimitivesPastAHopThrow() throws {
        let error = try compileError { $0.address.city.utf8.count == 3 }
        guard case .unsupportedKeyPath(let type, let field, _)? = error else { Issue.record("got \(String(describing: error))"); return }
        #expect(ObjectIdentifier(type) == ObjectIdentifier(RelAddress.self))
        #expect(field == "city")
    }

    @Test
    func computedPropertiesPastAHopAreUnknown() throws {
        let error = try compileError { $0.pet.debugName == "x" }
        guard case .unknownKeyPath(let type, let keyPath)? = error else { Issue.record("got \(String(describing: error))"); return }
        #expect(ObjectIdentifier(type) == ObjectIdentifier(RelPet.self))
        #expect(keyPath == \RelPet.debugName)
    }

    @Test
    func collectionsMidPathThrow() throws {
        let error = try compileError { $0.pets.first.name == "Rex" }
        guard case .unsupportedKeyPath(_, let field, _)? = error else { Issue.record("got \(String(describing: error))"); return }
        #expect(field == "pets")
    }

    @Test
    func otherCollectionPropertiesThrow() throws {
        let error = try compileError { $0.tags.first == "swift" }
        guard case .unsupportedKeyPath(_, let field, _)? = error else { Issue.record("got \(String(describing: error))"); return }
        #expect(field == "tags")
    }

    @Test
    func dictionariesCantBeSearched() throws {
        let filter = SwiftStorage.Filter<RelPerson>(.quantified(.path([.property(\RelPerson.scores)]), .any, .constant(.integer(1))))
        let error = try compileError { _ in filter }
        guard case .unsupportedKeyPath(_, let field, _)? = error else { Issue.record("got \(String(describing: error))"); return }
        #expect(field == "scores")
    }

    @Test
    func comparingACompositeElementDirectlyThrows() throws {
        let filter = SwiftStorage.Filter<RelPerson>(.quantified(.path([.property(\RelPerson.pets)]), .any, .compare(.path([]), .equal, .value(.null))))
        let error = try compileError { _ in filter }
        guard case .unsupportedKeyPath(let type, let field, _)? = error else { Issue.record("got \(String(describing: error))"); return }
        #expect(ObjectIdentifier(type) == ObjectIdentifier(RelPet.self))
        #expect(field == "self")
    }

    @Test
    func propertiesOfACoalescedValueThrow() throws {
        let error = try compileError { ($0.pet.name ?? "").utf8.count == 3 }
        guard case .unsupportedKeyPath = error else { Issue.record("got \(String(describing: error))"); return }
    }

}

struct RelPair: Equatable {
    let name: String
    let first: RelToy?
    let second: RelToy?
}

struct RelCrate: Equatable {
    let label: String
    let items: Array<String>
}

struct RelShelf {
    let label: String
    let top: RelCrate?
    let spare: RelCrate?
}

extension RelPet {
    var debugName: String { "\(name) (\(id))" }
}
