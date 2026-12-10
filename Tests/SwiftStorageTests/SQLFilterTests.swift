//
//  SQLFilterTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

import Foundation
import SQLiteSyntax
import Testing
@testable import SwiftStorage

/// Conditions built with SQLiteSyntax.
struct SQLFilterTests {

    private typealias SQL = SQLiteSyntax.Expression

    private static func call(_ name: Name<Function>, _ arguments: SQL...) -> SQL {
        .function(name, .arguments(expressions: List(arguments)), nil, nil)
    }

    // MARK: - Arguments

    @Test
    func propertiesAreColumnsAndValuesAreParameters() throws {
        let sql = try Fix.sql { .sql($0.name, "A*") { name, pattern in .glob(name, negated: false, glob: pattern) } }
        #expect(sql.where == "Q_FixPerson.name GLOB ?1")
        #expect(sql.bindings == [.text("A*")])
    }

    @Test
    func conditions() async throws {
        #expect(try await Fix.check({ .sql($0.name, "A*") { name, pattern in .glob(name, negated: false, glob: pattern) } },
                                    swift: { $0.name.hasPrefix("A") }) == ["Ann"])
        #expect(try await Fix.check({ .sql($0.age, $0.username) { age, username in age % 2 == 0 && Self.call("length", username) == 3 } },
                                    swift: { $0.age % 2 == 0 && $0.username.count == 3 }) == ["Ann"])
        #expect(try await Fix.check({ .sql($0.age, 17, 20) { age, lower, upper in .between(age, negated: false, lower: lower, upper: upper) } },
                                    swift: { (17 ... 20).contains($0.age) }) == ["ben", "👨‍👩‍👧"])
        #expect(try await Fix.check({ .sql($0.isActive, $0.age) { active, age in .when(nil, [SQL.Branch(when: active, then: age > 40)], else: age < 18) } },
                                    swift: { $0.isActive ? $0.age > 40 : $0.age < 18 }) == ["ben", "José"])
        #expect(try await Fix.check({ _ in .sql { 1 } }, swift: { _ in true }).count == 4)
        #expect(try await Fix.check({ _ in .sql { 0 } }, swift: { _ in false }) == [])
    }

    @Test
    func valuesAreEncodedAsTheyAreStored() async throws {
        #expect(try await Fix.check({ .sql($0.level, FixLevel.high) { $0 == $1 } }, swift: { $0.level == .high }) == ["Ann", "👨‍👩‍👧"])
        #expect(try await Fix.check({ .sql($0.born, Fix.ann.born) { $0 < $1 } }, swift: { $0.born < Fix.ann.born }) == ["José"])
        #expect(try await Fix.check({ .sql($0.isActive, false) { $0 == $1 } }, swift: { $0.isActive == false }) == ["ben", "👨‍👩‍👧"])
        #expect(try await Fix.check({ .sql($0.photo, Data([0])) { $0 == $1 } }, swift: { $0.photo == Data([0]) }) == ["José"])
        #expect(try await Fix.check({ .sql($0.nickname, String?.none) { .equals($0, negated: false, distinct: false, from: $1) } },
                                    swift: { $0.nickname == nil }) == ["ben"])
    }

    @Test
    func lists() async throws {
        let names = ["Ann", "ben", "x') OR 1 --"]
        #expect(try await Fix.check({ .sql($0.name, names) { $0.isIn($1) } }, swift: { names.contains($0.name) }) == ["Ann", "ben"])
        #expect(try await Fix.check({ .sql($0.age, Set([17, 18])) { $0.isIn($1, negated: true) } },
                                    swift: { [17, 18].contains($0.age) == false }) == ["Ann", "José"])
        #expect(try await Fix.check({ .sql($0.name, Array<String>()) { $0.isIn($1) } }, swift: { _ in false }) == [])
    }

    @Test
    func calculationsRelationshipsAndCollections() async throws {
        #expect(try await Fix.check({ .sql($0.age * 2, $0.shoe + 100) { $0 > $1 } }, swift: { $0.age * 2 > $0.shoe + 100 }) == ["José"])
        #expect(try await Fix.check({ .sql($0.address.city) { $0 == "Boston" } }, swift: { $0.address.city == "Boston" }) == ["José"])
        #expect(try await Fix.check({ .sql($0.pets.count) { $0 == 2 } }, swift: { $0.pets.count == 2 }) == ["Ann"])
        #expect(try await Fix.check({ .sql($0.name.count) { $0 == 1 } }, swift: { $0.name.count == 1 }) == ["👨‍👩‍👧"])
        #expect(try await Fix.check({ .sql($0.scores["art"]) { Self.call("coalesce", $0, 0) > 50 } },
                                    swift: { ($0.scores["art"] ?? 0) > 50 }) == ["Ann", "👨‍👩‍👧"])
        // a relationship is the id of what it refers to
        #expect(try await Fix.check({ .sql($0.pet) { .equals($0, negated: false, distinct: false, from: 1) } }, swift: { $0.pet?.id == 1 }) == ["Ann"])
    }

    @Test
    func filtersAreConditions() async throws {
        #expect(try await Fix.check({ .sql($0.age > 18, $0.isActive == true, $0.name.contains("n")) { $0 + $1 + $2 >= 2 } },
                                    swift: { ($0.age > 18 ? 1 : 0) + ($0.isActive ? 1 : 0) + ($0.name.contains("n") ? 1 : 0) >= 2 }) == ["Ann", "José"])
    }

    // MARK: - With other filters

    @Test
    func precedenceIsKept() async throws {
        // the OR must not swallow the rest of the filter
        #expect(try await Fix.check({ $0.isActive == false && .sql($0.age) { $0 == 34 || $0 == 17 } },
                                    swift: { $0.isActive == false && ($0.age == 34 || $0.age == 17) }) == ["ben"])
        #expect(try await Fix.check({ !.sql($0.age) { $0 == 34 || $0 == 17 } }, swift: { !($0.age == 34 || $0.age == 17) }) == ["José", "👨‍👩‍👧"])
        #expect(try await Fix.check({ .sql($0.age) { $0 == 34 && 1 } || $0.age == 17 && .sql { 0 || 1 } },
                                    swift: { $0.age == 34 || $0.age == 17 }) == ["Ann", "ben"])
    }

    @Test
    func parametersKeepTheirOrder() async throws {
        let sql = try Fix.sql { $0.age > 1 && .sql($0.name, "Ann", 7, $0.shoe) { $0 == $1 || $2 == $3 } && $0.age < 99 }
        #expect(sql.bindings == [.integer(1), .text("Ann"), .integer(7), .integer(99)])
        #expect(try await Fix.check({ $0.age > 1 && .sql($0.name, "Ann", 17, $0.shoe) { $0 == $1 || $2 == $3 } && $0.age < 99 },
                                    swift: { $0.name == "Ann" || $0.shoe == 17 }) == ["Ann", "ben"])
    }

    @Test
    func nestedClosures() async throws {
        #expect(try await Fix.check({ p in p.pets.contains { .sql($0.age, p.shoe, $0.name) { age, shoe, name in age > shoe && .like(name, negated: false, like: "t%", escape: nil) } } },
                                    swift: { p in p.pets.contains { $0.age > p.shoe && $0.name.hasPrefix("T") } }) == ["Ann"])
        #expect(try await Fix.check({ $0.codes.contains { .sql($0) { .glob($0, negated: false, glob: "[ab]*") } } },
                                    swift: { $0.codes.contains { $0.hasPrefix("a") || $0.hasPrefix("b") } }) == ["Ann", "José"])
        #expect(try await Fix.check({ $0.pets.count { .sql($0.age) { $0 > 1 } } == 2 }, swift: { $0.pets.count == 2 }) == ["Ann"])
    }

    @Test
    func nilFollowsSQL() async throws {
        let store = try await Fix.store()
        #expect(try await store.fetch(FixPerson.self) { .sql($0.score) { $0 > 50 } }.map(\.name) == ["Ann"])
        // ben's is nil, so neither
        #expect(try await store.fetch(FixPerson.self) { !.sql($0.score) { $0 > 50 } }.map(\.name) == ["José", "👨‍👩‍👧"])
        // Swift's closure can't return nil, so this counts as false
        #expect(try await store.fetch(FixPerson.self) { $0.friends.allSatisfy { .sql($0.score) { $0 > 50 } } }.map(\.name) == ["Ann", "ben", "👨‍👩‍👧"])
    }

    @Test
    func subqueries() async throws {
        let oldest = Select.results([Self.call("max", .column("age"))], from: "Q_FixPerson")
        #expect(try await Fix.check({ .sql($0.age) { $0 == .select(oldest) } }, swift: { $0.age == 65 }) == ["José"])
    }

    // MARK: - Safety

    @Test
    func valuesCannotBeSQL() async throws {
        for attack in ["' OR 1=1 --", "x') OR ('1'='1", "\"; DROP TABLE Q_FixPerson; --", "*/ 1 /*"] {
            #expect(try await Fix.check({ .sql($0.name, attack) { $0 == $1 } }, swift: { $0.name == attack }) == [])
        }
    }

    @Test
    func unsupportedArguments() throws {
        guard case .unsupportedValue = try Fix.error({ .sql($0.name, URLSession.shared) { $0 == $1 } }) else { Issue.record("expected an error"); return }
        guard case .unsupportedKeyPath = try Fix.error({ .sql($0.tags) { $0 == 1 } }) else { Issue.record("expected an error"); return }
    }

    @Test
    func anUnknownColumnThrowsWhenItRuns() async throws {
        let store = try await Fix.store()
        do {
            _ = try await store.fetch(FixPerson.self) { _ in .sql { .column("nonsense") == 1 } }
            Issue.record("expected an error")
        } catch {
            guard case .sqlite = error else { Issue.record(error); return }
        }
    }
}
