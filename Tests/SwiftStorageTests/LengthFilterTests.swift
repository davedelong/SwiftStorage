//
//  LengthFilterTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

import Foundation
import Testing
@testable import SwiftStorage

/// `count` and `isEmpty` of text and data.
struct LengthFilterTests {

    // MARK: - Generated SQL

    @Test
    func countCallsSwift() throws {
        let sql = try Fix.sql { $0.name.count > 3 }
        #expect(sql.where == "swift_call ( ?1 , Q_FixPerson.name ) > ?2")
        #expect(sql.bindings == [.function(.characterCount), .integer(3)])
    }

    @Test
    func isEmptyComparesToAnEmptyString() throws {
        let sql = try Fix.sql { $0.name.isEmpty == true }
        #expect(sql.where == "Q_FixPerson.name == ?1 IS ?2")
        #expect(sql.bindings == [.text(""), .integer(1)])
    }

    @Test
    func dataCountIsLength() throws {
        #expect(try Fix.sql { $0.photo.count == 3 }.where == "length ( Q_FixPerson.photo ) IS ?1")
    }

    @Test
    func typesFollowOptionalChaining() {
        let p = Projection<FixPerson, FixPerson>()
        let _: Projection<FixPerson, Int> = p.name.count
        let _: Projection<FixPerson, Bool> = p.name.isEmpty
        let _: Projection<FixPerson, Int?> = p.nickname.count
        let _: Projection<FixPerson, Bool?> = p.pet.name.isEmpty
    }

    // MARK: - count

    @Test
    func countsCharactersLikeSwift() async throws {
        // one character, however many unicode scalars it's made of
        #expect(try await Fix.check({ $0.name.count == 1 }, swift: { $0.name.count == 1 }) == ["👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.name.count >= 4 }, swift: { $0.name.count >= 4 }) == ["José"])
        #expect(try await Fix.check({ $0.username.count == 0 }, swift: { $0.username.count == 0 }) == ["👨‍👩‍👧"])
    }

    @Test
    func composedAndDecomposedAccentsCountTheSame() async throws {
        let store = try Store(schema: try Schema(FixItem.self), location: .memory)
        try await store.save(FixItem(name: "caf\u{e9}"), FixItem(name: "cafe\u{301}"), FixItem(name: "cafes"))
        #expect(try await store.fetch(FixItem.self) { $0.name.count == 4 }.count == 2)
    }

    @Test
    func textContainingNULIsCountedWhole() async throws {
        let store = try Store(schema: try Schema(FixItem.self), location: .memory)
        try await store.save(FixItem(name: "\0abc"), FixItem(name: ""))
        #expect(try await store.fetch(FixItem.self) { $0.name.count == 4 }.map(\.name) == ["\0abc"])
        #expect(try await store.fetch(FixItem.self) { $0.name.isEmpty }.map(\.name) == [""])
    }

    @Test
    func countOfOptionals() async throws {
        #expect(try await Fix.check({ $0.nickname.count == 5 }, swift: { $0.nickname?.count == 5 }) == ["Ann"])
        #expect(try await Fix.check({ $0.nickname.count == nil }, swift: { $0.nickname?.count == nil }) == ["ben"])
        #expect(try await Fix.check({ $0.nickname.count != 0 }, swift: { $0.nickname?.count != 0 }).count == 3)
        #expect(try await Fix.check({ ($0.nickname.count ?? 100) > 6 }, swift: { ($0.nickname?.count ?? 100) > 6 }) == ["ben", "👨‍👩‍👧"])
    }

    @Test
    func countsCompareWithEachOther() async throws {
        #expect(try await Fix.check({ $0.name.count < $0.username.count }, swift: { $0.name.count < $0.username.count }) == [])
        #expect(try await Fix.check({ $0.name.count == $0.username.count }, swift: { $0.name.count == $0.username.count }) == ["Ann", "ben", "José"])
        #expect(try await Fix.check({ $0.name.count == $0.pets.count }, swift: { $0.name.count == $0.pets.count }) == [])
    }

    @Test
    func countsWorkWithRangesAndMembership() async throws {
        #expect(try await Fix.check({ (1 ... 3).contains($0.name.count) }, swift: { (1 ... 3).contains($0.name.count) }) == ["Ann", "ben", "👨‍👩‍👧"])
        #expect(try await Fix.check({ [0, 4].contains($0.name.count) }, swift: { [0, 4].contains($0.name.count) }) == ["José"])
    }

    // MARK: - isEmpty

    @Test
    func isEmpty() async throws {
        let store = try await Fix.store()
        #expect(try await store.fetch(FixPerson.self) { $0.username.isEmpty }.map(\.id) == [4])
        #expect(try await Fix.check({ $0.username.isEmpty == true }, swift: { $0.username.isEmpty }) == ["👨‍👩‍👧"])
        #expect(try await Fix.check({ !$0.username.isEmpty }, swift: { $0.username.isEmpty == false }).count == 3)
        #expect(try await Fix.check({ $0.username.isEmpty || $0.isActive }, swift: { $0.username.isEmpty || $0.isActive }) == ["Ann", "José", "👨‍👩‍👧"])
        #expect(try await Fix.check({ SwiftStorage.Filter(and: [$0.username.isEmpty, $0.age == 18]) }, swift: { $0.username.isEmpty && $0.age == 18 }) == ["👨‍👩‍👧"])
    }

    @Test
    func isEmptyOfOptionals() async throws {
        #expect(try await Fix.check({ $0.nickname.isEmpty == true }, swift: { $0.nickname?.isEmpty == true }) == ["José"])
        #expect(try await Fix.check({ $0.nickname.isEmpty == false }, swift: { $0.nickname?.isEmpty == false }) == ["Ann", "👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.nickname.isEmpty == nil }, swift: { $0.nickname?.isEmpty == nil }) == ["ben"])
        #expect(try await Fix.check({ ($0.nickname.isEmpty ?? true) == true }, swift: { $0.nickname?.isEmpty ?? true }) == ["ben", "José"])
    }

    // MARK: - Elsewhere in a filter

    @Test
    func throughRelationships() async throws {
        #expect(try await Fix.check({ $0.address.city.count == 6 }, swift: { $0.address.city.count == 6 }) == ["José", "👨‍👩‍👧"])
        #expect(try await Fix.check({ !$0.address.street.isEmpty }, swift: { $0.address.street.isEmpty == false }).count == 3)
        #expect(try await Fix.check({ $0.pet.name.count == 3 }, swift: { $0.pet?.name.count == 3 }) == ["Ann", "José"])
        #expect(try await Fix.check({ $0.pet.nickname.isEmpty == true }, swift: { $0.pet?.nickname?.isEmpty == true }) == ["José"])
    }

    @Test
    func onElements() async throws {
        #expect(try await Fix.check({ $0.codes.contains { $0.count == 3 } }, swift: { $0.codes.contains { $0.count == 3 } }) == ["Ann", "👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.codes.contains { $0.isEmpty } }, swift: { $0.codes.contains { $0.isEmpty } }) == ["👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.tags.allSatisfy { $0.count == 3 } }, swift: { $0.tags.allSatisfy { $0.count == 3 } }) == ["ben", "José"])
        #expect(try await Fix.check({ $0.scores.keys.contains { $0.count > 5 } }, swift: { $0.scores.keys.contains { $0.count > 5 } }) == ["José"])
        #expect(try await Fix.check({ $0.pets.contains { $0.name.count == 3 } }, swift: { $0.pets.contains { $0.name.count == 3 } }) == ["Ann", "José"])
    }

    @Test
    func ofACoalescedValue() async throws {
        #expect(try await Fix.check({ ($0.nickname ?? $0.name).count == 3 }, swift: { ($0.nickname ?? $0.name).count == 3 }) == ["ben"])
        #expect(try await Fix.check({ ($0.nickname ?? "").isEmpty }, swift: { ($0.nickname ?? "").isEmpty }) == ["ben", "José"])
    }

    @Test
    func collectionsStillUseTheirOwnCounts() async throws {
        #expect(try await Fix.check({ $0.codes.count == 2 }, swift: { $0.codes.count == 2 }) == ["👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.codes.isEmpty }, swift: { $0.codes.isEmpty }) == ["ben"])
    }

    @Test
    func data() async throws {
        #expect(try await Fix.check({ $0.photo.count == 3 }, swift: { $0.photo.count == 3 }) == ["Ann"])
        #expect(try await Fix.check({ $0.photo.isEmpty }, swift: { $0.photo.isEmpty }) == ["ben", "👨‍👩‍👧"])
    }

    // MARK: - Functions

    @Test
    func sqlCannotCallFunctionsWithoutAFilter() async throws {
        let store = try Store(schema: try Schema(FixItem.self), location: .memory)
        await #expect(throws: StoreError.self) { try await store.rows("SELECT swift_call()") }
        await #expect(throws: StoreError.self) { try await store.rows("SELECT swift_call('x', 1)") }
    }

    @Test
    func functionsRoundTripEveryKindOfValue() async throws {
        let store = try Store(schema: try Schema(FixItem.self), location: .memory)
        let echo = FilterFunction { $0[0] }
        for value: SQLiteValue in [.null, .integer(.min), .real(1.5), .text("a\0é"), .text(""), .blob(Data([0, 1])), .blob(Data())] {
            #expect(try await store.rows("SELECT swift_call(?1, ?2)", [.function(echo), value]) == [[value]])
        }
    }

    @Test
    func anErrorInAFunctionFailsTheQuery() async throws {
        struct Failure: Error { }
        let store = try Store(schema: try Schema(FixItem.self), location: .memory)
        await #expect(throws: StoreError.self) { try await store.rows("SELECT swift_call(?1, 1)", [.function(FilterFunction { _ in throw Failure() })]) }
    }
}
