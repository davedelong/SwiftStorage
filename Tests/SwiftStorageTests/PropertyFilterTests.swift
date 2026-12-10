//
//  PropertyFilterTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

import Foundation
import Testing
@testable import SwiftStorage

/// Text matched against other properties, and `??` between properties.
struct PropertyFilterTests {

    // MARK: - Generated SQL

    @Test
    func textMatchingTakesColumns() throws {
        let contains = try Fix.sql { $0.email.contains($0.username) }
        #expect(contains.where == "instr ( Q_FixPerson.email , Q_FixPerson.username ) > 0")
        #expect(contains.bindings.isEmpty)
        #expect(try Fix.sql { $0.email.hasPrefix($0.username) }.where
                == "substr ( Q_FixPerson.email , 1 , length ( Q_FixPerson.username ) ) == Q_FixPerson.username")
        #expect(try Fix.sql { $0.email.hasSuffix($0.username) }.where
                == "substr ( Q_FixPerson.email , length ( Q_FixPerson.email ) - length ( Q_FixPerson.username ) + 1 ) == Q_FixPerson.username")
    }

    @Test
    func coalesceTakesColumns() throws {
        let sql = try Fix.sql { ($0.nickname ?? $0.name) == "Ann" }
        #expect(sql.where == "coalesce ( Q_FixPerson.nickname , Q_FixPerson.name ) IS ?1")
        #expect(sql.bindings == [.text("Ann")])
    }

    // MARK: - Text

    @Test
    func contains() async throws {
        // an empty string is in every string
        #expect(try await Fix.check({ $0.email.contains($0.username) }, swift: { $0.email.contains($0.username) || $0.username.isEmpty }) == ["Ann", "👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.username.contains($0.email) }, swift: { $0.username.contains($0.email) || $0.email.isEmpty }) == ["👨‍👩‍👧"])
    }

    @Test
    func hasPrefix() async throws {
        #expect(try await Fix.check({ $0.email.hasPrefix($0.username) }, swift: { $0.email.hasPrefix($0.username) || $0.username.isEmpty }) == ["Ann", "👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.address.street.hasPrefix($0.address.city) },
                                    swift: { $0.address.street.hasPrefix($0.address.city) }) == ["Ann"])
    }

    @Test
    func hasSuffix() async throws {
        #expect(try await Fix.check({ $0.name.hasSuffix($0.name) }, swift: { _ in true }).count == 4)
        #expect(try await Fix.check({ $0.email.hasSuffix($0.favoriteTag) }, swift: { $0.email.hasSuffix($0.favoriteTag) || $0.favoriteTag.isEmpty }) == ["ben", "👨‍👩‍👧"])
    }

    @Test
    func wildcardsInAColumnAreLiteral() async throws {
        let store = try Store(schema: try Schema(FixItem.self, FixAddress.self), location: .memory)
        try await store.save(FixAddress(street: "100% sure", city: "%"), FixAddress(street: "sure", city: "%"), FixAddress(street: "a_b", city: "_"))
        #expect(try await store.fetch(FixAddress.self) { $0.street.contains($0.city) }.map(\.street) == ["100% sure", "a_b"])
    }

    @Test
    func throughRelationships() async throws {
        #expect(try await Fix.check({ $0.favoritePet.contains($0.pet.name ?? "nobody") },
                                    swift: { $0.favoritePet.contains($0.pet?.name ?? "nobody") }) == ["Ann", "José"])
    }

    @Test
    func stringsAndRegexesStillPickTheirOwnOverloads() throws {
        #expect(try Fix.sql { $0.name.contains("a") }.bindings == [.text("a")])
        guard case .matches = (Projection<FixPerson, FixPerson>().name.contains(/a/)).node else { Issue.record("expected a regex"); return }
    }

    // MARK: - ??

    @Test
    func coalesceToARequiredProperty() async throws {
        #expect(try await Fix.check({ ($0.nickname ?? $0.name).hasPrefix("A") }, swift: { ($0.nickname ?? $0.name).hasPrefix("A") }) == ["Ann"])
        #expect(try await Fix.check({ ($0.nickname ?? $0.name) == "ben" }, swift: { ($0.nickname ?? $0.name) == "ben" }) == ["ben"])
        #expect(try await Fix.check({ ($0.score ?? $0.age) > 50 }, swift: { ($0.score ?? $0.age) > 50 }) == ["Ann"])
        #expect(try await Fix.check({ ($0.died ?? $0.born) < Date(timeIntervalSince1970: 0) },
                                    swift: { ($0.died ?? $0.born) < Date(timeIntervalSince1970: 0) }) == ["José"])
    }

    @Test
    func coalesceToAnOptionalProperty() async throws {
        #expect(try await Fix.check({ ($0.nickname ?? $0.pet.name) == nil }, swift: { ($0.nickname ?? $0.pet?.name) == nil }) == ["ben"])
        #expect(try await Fix.check({ ($0.pet.nickname ?? $0.nickname) == "Annie" }, swift: { ($0.pet?.nickname ?? $0.nickname) == "Annie" }) == ["Ann"])
        #expect(try await Fix.check({ ($0.score ?? $0.pet.age) != 90 }, swift: { ($0.score ?? $0.pet?.age) != 90 }).count == 3)
    }

    @Test
    func coalesceChains() async throws {
        #expect(try await Fix.check({ ($0.pet.nickname ?? $0.nickname ?? $0.name) == "ben" },
                                    swift: { ($0.pet?.nickname ?? $0.nickname ?? $0.name) == "ben" }) == ["ben"])
        #expect(try await Fix.check({ ($0.pet.nickname ?? $0.nickname ?? "none") == "none" },
                                    swift: { ($0.pet?.nickname ?? $0.nickname ?? "none") == "none" }) == ["ben"])
    }

    @Test
    func coalesceComparesWithAnotherProperty() async throws {
        #expect(try await Fix.check({ ($0.score ?? $0.age) == $0.shoe }, swift: { ($0.score ?? $0.age) == $0.shoe }) == ["ben"])
        #expect(try await Fix.check({ $0.favoritePet == ($0.pet.name ?? $0.favoritePet) }, swift: { $0.favoritePet == ($0.pet?.name ?? $0.favoritePet) }).count == 4)
    }

    @Test
    func coalesceWithMembershipAndRanges() async throws {
        #expect(try await Fix.check({ ["Ann", "ben"].contains($0.nickname ?? $0.name) }, swift: { ["Ann", "ben"].contains($0.nickname ?? $0.name) }) == ["ben"])
        #expect(try await Fix.check({ ["Annie"].contains($0.pet.nickname ?? $0.nickname) }, swift: { ["Annie"].contains($0.pet?.nickname ?? $0.nickname) }) == ["Ann"])
        #expect(try await Fix.check({ (10 ..< 40).contains($0.score ?? $0.age) }, swift: { (10 ..< 40).contains($0.score ?? $0.age) }) == ["ben"])
    }

    @Test
    func coalesceWithAValueStillWorks() async throws {
        #expect(try await Fix.check({ ($0.nickname ?? "").hasPrefix("A") }, swift: { ($0.nickname ?? "").hasPrefix("A") }) == ["Ann"])
    }

    @Test
    func relationshipsCannotBeCoalesced() throws {
        guard case .unsupportedKeyPath? = try Fix.error({ ($0.pet ?? Projection<FixPerson, FixPet?>(operand: $0.pet.operand)).name == "Rex" }) else {
            Issue.record("expected an error"); return
        }
    }
}
