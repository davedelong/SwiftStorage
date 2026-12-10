//
//  TextFunctionFilterTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

import Foundation
import Testing
@testable import SwiftStorage

/// Case-insensitive, accent-insensitive and localized text.
struct TextFunctionFilterTests {

    // MARK: - Generated SQL

    @Test
    func searchesCallSwift() throws {
        let sql = try Fix.sql { $0.name.localizedStandardContains("jose") }
        #expect(sql.where == "swift_call ( ?1 , Q_FixPerson.name , ?2 ) IS ?3")
        #expect(Array(sql.bindings.dropFirst()) == [.text("jose"), .integer(1)])
        guard case .function? = sql.bindings.first else { Issue.record("expected a function"); return }
    }

    @Test
    func comparisonsBindTheirResult() throws {
        let sql = try Fix.sql { $0.name.caseInsensitiveCompare("x") == .orderedDescending }
        #expect(sql.where == "swift_call ( ?1 , Q_FixPerson.name , ?2 ) IS ?3")
        #expect(sql.bindings.last == .integer(1))
        #expect(try Fix.sql { $0.name.caseInsensitiveCompare("x") == .orderedAscending }.bindings.last == .integer(-1))
    }

    // MARK: - Searching

    @Test
    func localizedStandardContains() async throws {
        #expect(try await Fix.check({ $0.name.localizedStandardContains("jose") }, swift: { $0.name.localizedStandardContains("jose") }) == ["José"])
        #expect(try await Fix.check({ $0.name.localizedStandardContains("N") }, swift: { $0.name.localizedStandardContains("N") }) == ["Ann", "ben"])
        #expect(try await Fix.check({ $0.name.localizedStandardContains("") }, swift: { $0.name.localizedStandardContains("") }).count
                == Fix.everyone.count { $0.name.localizedStandardContains("") })
        #expect(try await Fix.check({ $0.name.localizedStandardContains("zzz") }, swift: { _ in false }) == [])
    }

    @Test
    func wildcardsAreLiteral() async throws {
        #expect(try await Fix.check({ $0.name.localizedStandardContains("%") }, swift: { _ in false }) == [])
        #expect(try await Fix.check({ $0.name.localizedCaseInsensitiveContains("_") }, swift: { _ in false }) == [])
    }

    @Test
    func localizedCaseInsensitiveContains() async throws {
        // the accent still counts
        #expect(try await Fix.check({ $0.name.localizedCaseInsensitiveContains("jose") }, swift: { $0.name.localizedCaseInsensitiveContains("jose") }) == [])
        #expect(try await Fix.check({ $0.name.localizedCaseInsensitiveContains("JOSÉ") }, swift: { $0.name.localizedCaseInsensitiveContains("JOSÉ") }) == ["José"])
    }

    @Test
    func composedAndDecomposedAccentsMatch() async throws {
        let store = try Store(schema: try Schema(FixItem.self), location: .memory)
        try await store.save(FixItem(name: "caf\u{e9}"), FixItem(name: "cafe\u{301}"), FixItem(name: "cafe"))
        #expect(try await store.fetch(FixItem.self) { $0.name.localizedStandardContains("cafe") }.count == 3)
        #expect(try await store.fetch(FixItem.self) { $0.name.caseInsensitiveCompare("CAF\u{c9}") == .orderedSame }.count == 2)
    }

    // MARK: - Comparing

    @Test
    func caseInsensitiveCompare() async throws {
        #expect(try await Fix.check({ $0.email.caseInsensitiveCompare("jose@example.com") == .orderedSame },
                                    swift: { $0.email.caseInsensitiveCompare("jose@example.com") == .orderedSame }) == ["José"])
        #expect(try await Fix.check({ $0.email.caseInsensitiveCompare("jose@example.com") != .orderedSame },
                                    swift: { $0.email.caseInsensitiveCompare("jose@example.com") != .orderedSame }).count == 3)
        #expect(try await Fix.check({ $0.name.caseInsensitiveCompare("B") == .orderedAscending },
                                    swift: { $0.name.caseInsensitiveCompare("B") == .orderedAscending })
                == Fix.everyone.filter { $0.name.caseInsensitiveCompare("B") == .orderedAscending }.map(\.name))
    }

    @Test
    func comparisonResultsWorkWithMembership() async throws {
        #expect(try await Fix.check({ [.orderedSame, .orderedDescending].contains($0.name.caseInsensitiveCompare("BEN")) },
                                    swift: { [.orderedSame, .orderedDescending].contains($0.name.caseInsensitiveCompare("BEN")) }).contains("ben"))
    }

    @Test
    func localizedComparisons() async throws {
        #expect(try await Fix.check({ $0.name.localizedCompare("ben") == .orderedSame }, swift: { $0.name.localizedCompare("ben") == .orderedSame }) == ["ben"])
        #expect(try await Fix.check({ $0.name.localizedCaseInsensitiveCompare("BEN") == .orderedSame },
                                    swift: { $0.name.localizedCaseInsensitiveCompare("BEN") == .orderedSame }) == ["ben"])
        try await Fix.check({ $0.name.localizedStandardCompare("Bz") == .orderedAscending }, swift: { $0.name.localizedStandardCompare("Bz") == .orderedAscending })
        try await Fix.check({ $0.name.localizedCompare("Bz") == .orderedDescending }, swift: { $0.name.localizedCompare("Bz") == .orderedDescending })
    }

    @Test
    func localizedStandardCompareOrdersNumbersLikeTheFinder() async throws {
        let store = try Store(schema: try Schema(FixItem.self), location: .memory)
        try await store.save(FixItem(name: "file 2"), FixItem(name: "file 10"))
        #expect(try await store.fetch(FixItem.self) { $0.name.localizedStandardCompare("file 9") == .orderedAscending }.map(\.name) == ["file 2"])
    }

    @Test
    func compareWithOptions() async throws {
        #expect(try await Fix.check({ $0.name.compare("jose", options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame },
                                    swift: { $0.name.compare("jose", options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) == ["José"])
        #expect(try await Fix.check({ $0.name.compare("jose", options: .caseInsensitive) == .orderedSame }, swift: { _ in false }) == [])
        #expect(try await Fix.check({ $0.name.compare("Ann") == .orderedSame }, swift: { $0.name.compare("Ann") == .orderedSame }) == ["Ann"])
    }

    @Test
    func compareWithALocale() async throws {
        // in Turkish, a lowercase I has no dot
        let store = try Store(schema: try Schema(FixItem.self), location: .memory)
        try await store.save(FixItem(name: "TITLE"))
        let turkish = Locale(identifier: "tr_TR"), english = Locale(identifier: "en_US")
        for locale in [turkish, english] {
            let swift = "TITLE".compare("title", options: .caseInsensitive, locale: locale)
            #expect(try await store.fetch(FixItem.self) { $0.name.compare("title", options: .caseInsensitive, locale: locale) == swift }.count == 1)
        }
    }

    // MARK: - Converting

    @Test
    func lowercased() async throws {
        #expect(try await Fix.check({ $0.email.lowercased() == "jose@example.com" }, swift: { $0.email.lowercased() == "jose@example.com" }) == ["José"])
        #expect(try await Fix.check({ $0.address.city.lowercased() == "boston" }, swift: { $0.address.city.lowercased() == "boston" }) == ["José", "👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.name.lowercased().hasPrefix("jos") }, swift: { $0.name.lowercased().hasPrefix("jos") }) == ["José"])
        #expect(try await Fix.check({ $0.email.lowercased().contains($0.username) }, swift: { $0.email.lowercased().contains($0.username) || $0.username.isEmpty })
                == ["Ann", "José", "👨‍👩‍👧"])
    }

    @Test
    func uppercased() async throws {
        #expect(try await Fix.check({ $0.name.uppercased() == "JOSÉ" }, swift: { $0.name.uppercased() == "JOSÉ" }) == ["José"])
        #expect(try await Fix.check({ ["ANN", "BEN"].contains($0.name.uppercased()) }, swift: { ["ANN", "BEN"].contains($0.name.uppercased()) }) == ["Ann", "ben"])
        #expect(try await Fix.check({ $0.name.uppercased().contains(/^B/) }, swift: { $0.name.uppercased().contains(/^B/) }) == ["ben"])
        #expect(try await Fix.check({ $0.name.uppercased().lowercased().count == 3 }, swift: { $0.name.uppercased().lowercased().count == 3 }) == ["Ann", "ben"])
    }

    // MARK: - Elsewhere in a filter

    @Test
    func againstOtherProperties() async throws {
        #expect(try await Fix.check({ $0.name.caseInsensitiveCompare($0.username) == .orderedSame },
                                    swift: { $0.name.caseInsensitiveCompare($0.username) == .orderedSame }) == ["Ann"])
        try await Fix.check({ $0.email.localizedStandardContains($0.username) }, swift: { $0.email.localizedStandardContains($0.username) })
        try await Fix.check({ $0.email.localizedCaseInsensitiveContains($0.username) }, swift: { $0.email.localizedCaseInsensitiveContains($0.username) })
        #expect(try await Fix.check({ $0.name.compare($0.username, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame },
                                    swift: { $0.name.compare($0.username, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) == ["Ann", "José"])
        try await Fix.check({ $0.name.localizedCompare($0.username) == .orderedSame }, swift: { $0.name.localizedCompare($0.username) == .orderedSame })
        try await Fix.check({ $0.name.localizedStandardCompare($0.username) == .orderedSame }, swift: { $0.name.localizedStandardCompare($0.username) == .orderedSame })
        try await Fix.check({ $0.name.localizedCaseInsensitiveCompare($0.username) == .orderedSame },
                            swift: { $0.name.localizedCaseInsensitiveCompare($0.username) == .orderedSame })
    }

    @Test
    func ofACoalescedValue() async throws {
        #expect(try await Fix.check({ ($0.nickname ?? $0.name).localizedStandardContains("BE") },
                                    swift: { ($0.nickname ?? $0.name).localizedStandardContains("BE") }) == ["ben"])
    }

    @Test
    func throughANilRelationship() async throws {
        #expect(try await Fix.check({ ($0.pet.name ?? "none").localizedStandardContains("REX") }, swift: { ($0.pet?.name ?? "none").localizedStandardContains("REX") }) == ["Ann"])
    }

    @Test
    func onElements() async throws {
        #expect(try await Fix.check({ $0.tags.contains { $0.localizedStandardContains("SQL") } }, swift: { $0.tags.contains { $0.localizedStandardContains("SQL") } }) == ["Ann", "José"])
        #expect(try await Fix.check({ $0.pets.allSatisfy { $0.name.uppercased() == "MAX" } }, swift: { $0.pets.allSatisfy { $0.name.uppercased() == "MAX" } })
                == ["ben", "José", "👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.scores.keys.contains { $0.caseInsensitiveCompare("ART") == .orderedSame } },
                                    swift: { $0.scores.keys.contains { $0.caseInsensitiveCompare("ART") == .orderedSame } }) == ["Ann", "👨‍👩‍👧"])
    }

    @Test
    func filtersCanBeReused() async throws {
        let filter = Projection<FixPerson, FixPerson>().name.localizedStandardContains("jose")
        for _ in 0 ..< 2 {
            let store = try await Fix.store()
            #expect(try await store.fetch(FixPerson.self, matching: filter).map(\.id) == [3])
            #expect(try await store.fetch(FixPerson.self, matching: filter && filter).map(\.id) == [3])
        }
    }
}
