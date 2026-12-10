//
//  SQLFilterTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

import Foundation
import Testing
@testable import SwiftStorage

/// Conditions written in SQL.
struct SQLFilterTests {

    private typealias PersonFilter = SwiftStorage.Filter<FixPerson>

    /// The reason the SQL was rejected, or nil if it wasn't.
    private func reason(_ filter: (Projection<FixPerson, FixPerson>) -> PersonFilter) throws -> String? {
        guard let error = try Fix.error(filter) else { return nil }
        guard case .invalidSQL(_, let reason) = error else { Issue.record(error); return nil }
        return reason
    }

    // MARK: - Interpolation

    @Test
    func propertiesAreColumnsAndValuesAreParameters() throws {
        let sql = try Fix.sql { .sql("\($0.name) GLOB \("A*")") }
        #expect(sql.where == "( Q_FixPerson.name ) GLOB ( ?1 )")
        #expect(sql.bindings == [.text("A*")])
    }

    @Test
    func conditions() async throws {
        #expect(try await Fix.check({ .sql("\($0.name) GLOB \("A*")") }, swift: { $0.name.hasPrefix("A") }) == ["Ann"])
        #expect(try await Fix.check({ .sql("\($0.age) % 2 = 0 AND length(\($0.username)) = 3") }, swift: { $0.age % 2 == 0 && $0.username.count == 3 }) == ["Ann"])
        #expect(try await Fix.check({ .sql("\($0.age) BETWEEN \(17) AND \(20)") }, swift: { (17 ... 20).contains($0.age) }) == ["ben", "👨‍👩‍👧"])
        #expect(try await Fix.check({ .sql("CASE WHEN \($0.isActive) THEN \($0.age) > 40 ELSE \($0.age) < 18 END") }, swift: { $0.isActive ? $0.age > 40 : $0.age < 18 }) == ["ben", "José"])
        #expect(try await Fix.check({ _ in .sql("1") }, swift: { _ in true }).count == 4)
        #expect(try await Fix.check({ _ in .sql("0") }, swift: { _ in false }) == [])
    }

    @Test
    func valuesAreEncodedAsTheyAreStored() async throws {
        #expect(try await Fix.check({ .sql("\($0.level) = \(FixLevel.high)") }, swift: { $0.level == .high }) == ["Ann", "👨‍👩‍👧"])
        #expect(try await Fix.check({ .sql("\($0.born) < \(Fix.ann.born)") }, swift: { $0.born < Fix.ann.born }) == ["José"])
        #expect(try await Fix.check({ .sql("\($0.isActive) = \(false)") }, swift: { $0.isActive == false }) == ["ben", "👨‍👩‍👧"])
        #expect(try await Fix.check({ .sql("\($0.photo) = \(Data([0]))") }, swift: { $0.photo == Data([0]) }) == ["José"])
        #expect(try await Fix.check({ .sql("\($0.nickname) IS \(String?.none)") }, swift: { $0.nickname == nil }) == ["ben"])
    }

    @Test
    func lists() async throws {
        let names = ["Ann", "ben", "x') OR 1 --"]
        #expect(try await Fix.check({ .sql("\($0.name) IN \(names)") }, swift: { names.contains($0.name) }) == ["Ann", "ben"])
        #expect(try await Fix.check({ .sql("\($0.age) NOT IN \(Set([17, 18]))") }, swift: { [17, 18].contains($0.age) == false }) == ["Ann", "José"])
        #expect(try await Fix.check({ .sql("\($0.name) IN \(Array<String>())") }, swift: { _ in false }) == [])
    }

    @Test
    func calculationsRelationshipsAndCollections() async throws {
        #expect(try await Fix.check({ .sql("\($0.age * 2) > \($0.shoe + 100)") }, swift: { $0.age * 2 > $0.shoe + 100 }) == ["José"])
        #expect(try await Fix.check({ .sql("\($0.address.city) = 'Boston'") }, swift: { $0.address.city == "Boston" }) == ["José"])
        #expect(try await Fix.check({ .sql("\($0.pets.count) = 2") }, swift: { $0.pets.count == 2 }) == ["Ann"])
        #expect(try await Fix.check({ .sql("\($0.name.count) = 1") }, swift: { $0.name.count == 1 }) == ["👨‍👩‍👧"])
        #expect(try await Fix.check({ .sql("coalesce(\($0.scores["art"]), 0) > 50") }, swift: { ($0.scores["art"] ?? 0) > 50 }) == ["Ann", "👨‍👩‍👧"])
        // a relationship is the id of what it refers to
        #expect(try await Fix.check({ .sql("\($0.pet) IS 1") }, swift: { $0.pet?.id == 1 }) == ["Ann"])
    }

    @Test
    func filtersCanBeInterpolated() async throws {
        #expect(try await Fix.check({ .sql("\($0.age > 18) + \($0.isActive == true) + \($0.name.contains("n")) >= 2") },
                                    swift: { ($0.age > 18 ? 1 : 0) + ($0.isActive ? 1 : 0) + ($0.name.contains("n") ? 1 : 0) >= 2 }) == ["Ann", "José"])
    }

    // MARK: - With other filters

    @Test
    func precedenceIsKept() async throws {
        // the OR must not swallow the rest of the filter
        #expect(try await Fix.check({ $0.isActive == false && .sql("\($0.age) = 34 OR \($0.age) = 17") }, swift: { $0.isActive == false && ($0.age == 34 || $0.age == 17) }) == ["ben"])
        #expect(try await Fix.check({ !.sql("\($0.age) = 34 OR \($0.age) = 17") }, swift: { !($0.age == 34 || $0.age == 17) }) == ["José", "👨‍👩‍👧"])
        #expect(try await Fix.check({ .sql("\($0.age) = 34 AND 1") || $0.age == 17 && .sql("0 OR 1") }, swift: { $0.age == 34 || $0.age == 17 }) == ["Ann", "ben"])
    }

    @Test
    func parametersKeepTheirOrder() async throws {
        let sql = try Fix.sql { $0.age > 1 && .sql("\($0.name) = \("Ann") OR \(7) = \($0.shoe)") && $0.age < 99 }
        #expect(sql.bindings == [.integer(1), .text("Ann"), .integer(7), .integer(99)])
        #expect(try await Fix.check({ $0.age > 1 && .sql("\($0.name) = \("Ann") OR \(17) = \($0.shoe)") && $0.age < 99 }, swift: { $0.name == "Ann" || $0.shoe == 17 }) == ["Ann", "ben"])
    }

    @Test
    func nestedClosures() async throws {
        #expect(try await Fix.check({ p in p.pets.contains { .sql("\($0.age) > \(p.shoe) AND \($0.name) LIKE 't%'") } },
                                    swift: { p in p.pets.contains { $0.age > p.shoe && $0.name.hasPrefix("T") } }) == ["Ann"])
        #expect(try await Fix.check({ $0.codes.contains { .sql("\($0) GLOB '[ab]*'") } }, swift: { $0.codes.contains { $0.hasPrefix("a") || $0.hasPrefix("b") } }) == ["Ann", "José"])
        #expect(try await Fix.check({ $0.pets.count { .sql("\($0.age) > 1") } == 2 }, swift: { $0.pets.count == 2 }) == ["Ann"])
    }

    @Test
    func nilFollowsSQL() async throws {
        let store = try await Fix.store()
        #expect(try await store.fetch(FixPerson.self) { .sql("\($0.score) > 50") }.map(\.name) == ["Ann"])
        // ben's is nil, so neither
        #expect(try await store.fetch(FixPerson.self) { !.sql("\($0.score) > 50") }.map(\.name) == ["José", "👨‍👩‍👧"])
        // Swift's closure can't return nil, so this counts as false
        #expect(try await store.fetch(FixPerson.self) { $0.friends.allSatisfy { .sql("\($0.score) > 50") } }.map(\.name) == ["Ann", "ben", "👨‍👩‍👧"])
    }

    @Test
    func subqueriesInTheText() async throws {
        #expect(try await Fix.check({ .sql("\($0.age) = (SELECT max(age) FROM Q_FixPerson)") }, swift: { $0.age == 65 }) == ["José"])
    }

    // MARK: - Safety

    @Test
    func valuesCannotBeSQL() async throws {
        for attack in ["' OR 1=1 --", "x') OR ('1'='1", "\"; DROP TABLE Q_FixPerson; --", "*/ 1 /*"] {
            #expect(try await Fix.check({ .sql("\($0.name) = \(attack)") }, swift: { $0.name == attack }) == [])
        }
    }

    @Test
    func theTextCannotEscapeItsPartOfTheFilter() throws {
        #expect(try reason { $0.age > 1 && .sql("1) OR (1") } != nil)
        #expect(try reason { _ in .sql("1; DROP TABLE Q_FixPerson") } != nil)
        #expect(try reason { _ in .sql("1 ORDER BY 1") } != nil)
        #expect(try reason { _ in .sql("SELECT 1") } != nil)
        #expect(try reason { _ in .sql("'open") } != nil)
        #expect(try reason { _ in .sql("1 +") } != nil)
        #expect(try reason { _ in .sql("") } != nil)
    }

    @Test
    func aCommentStaysInTheText() async throws {
        #expect(try await Fix.check({ .sql("\($0.age) > 20 -- adults") && $0.age < 40 }, swift: { $0.age > 20 && $0.age < 40 }) == ["Ann"])
        #expect(try await Fix.check({ .sql("\($0.age) /* ? it's */ > 20") && $0.age < 40 }, swift: { $0.age > 20 && $0.age < 40 }) == ["Ann"])
    }

    @Test
    func quotingAnInterpolationThrows() throws {
        for reason in [try reason { .sql("\($0.name) = '\("Ann")'") }, try reason { .sql("\($0.name) LIKE '%\("n")%'") }, try reason { .sql("1 /* \($0.name) */") },
                       try reason { .sql("1 = 1 -- \($0.name)") }, try reason { .sql("\"\($0.name)\" = 1") }] {
            #expect(reason?.contains("inside of quotes") == true)
        }
        // closed again, including after an escaped quote
        #expect(try reason { .sql("'it''s' = \($0.name)") } == nil)
    }

    @Test
    func writingAParameterThrows() throws {
        for reason in [try reason { .sql("\($0.age) > ?") }, try reason { .sql("\($0.age) > ?1") }, try reason { .sql("\($0.age) > :age") },
                       try reason { .sql("\($0.age) > @age") }, try reason { .sql("\($0.age) > $age") }] {
            #expect(reason?.contains("interpolated") == true)
        }
        #expect(try reason { .sql("\($0.name) = '?:@$'") } == nil)
    }

    @Test
    func unsupportedInterpolations() throws {
        guard case .unsupportedValue = try Fix.error({ .sql("\($0.name) = \(URLSession.shared)") }) else { Issue.record("expected an error"); return }
        guard case .unsupportedKeyPath = try Fix.error({ .sql("\($0.tags) = 1") }) else { Issue.record("expected an error"); return }
    }

    @Test
    func anUnknownColumnThrowsWhenItRuns() async throws {
        let store = try await Fix.store()
        do {
            _ = try await store.fetch(FixPerson.self) { _ in .sql("nonsense = 1") }
            Issue.record("expected an error")
        } catch {
            guard case .sqlite = error else { Issue.record(error); return }
        }
    }
}
