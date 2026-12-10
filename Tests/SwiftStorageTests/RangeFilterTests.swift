//
//  RangeFilterTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

import Foundation
import Testing
@testable import SwiftStorage

struct RangeFilterTests {

    // MARK: - Generated SQL

    @Test
    func rangesCompareTheBounds() throws {
        let halfOpen = try Fix.sql { (18 ..< 65).contains($0.age) }
        #expect(halfOpen.where == "Q_FixPerson.age >= ?1 AND Q_FixPerson.age < ?2")
        #expect(halfOpen.bindings == [.integer(18), .integer(65)])
        #expect(try Fix.sql { (18 ... 65).contains($0.age) }.where == "Q_FixPerson.age >= ?1 AND Q_FixPerson.age <= ?2")
        #expect(try Fix.sql { (18...).contains($0.age) }.where == "Q_FixPerson.age >= ?1")
        #expect(try Fix.sql { (..<65).contains($0.age) }.where == "Q_FixPerson.age < ?1")
        #expect(try Fix.sql { (...65).contains($0.age) }.where == "Q_FixPerson.age <= ?1")
    }

    @Test
    func optionalsAreCheckedForNil() throws {
        let sql = try Fix.sql { (0 ..< 10).contains($0.score) }
        #expect(sql.where == "Q_FixPerson.score IS NOT ?1 AND Q_FixPerson.score >= ?2 AND Q_FixPerson.score < ?3")
        #expect(sql.bindings == [.null, .integer(0), .integer(10)])
    }

    @Test
    func aHugeRangeBindsTwoValues() throws {
        #expect(try Fix.sql { (Int.min ... Int.max).contains($0.age) }.bindings.count == 2)
    }

    // MARK: - Each kind of range

    @Test
    func boundsAreIncludedAsInSwift() async throws {
        #expect(try await Fix.check({ (17 ..< 65).contains($0.age) }, swift: { (17 ..< 65).contains($0.age) }) == ["Ann", "ben", "👨‍👩‍👧"])
        #expect(try await Fix.check({ (18 ... 65).contains($0.age) }, swift: { (18 ... 65).contains($0.age) }) == ["Ann", "José", "👨‍👩‍👧"])
        #expect(try await Fix.check({ (34...).contains($0.age) }, swift: { (34...).contains($0.age) }) == ["Ann", "José"])
        #expect(try await Fix.check({ (..<34).contains($0.age) }, swift: { (..<34).contains($0.age) }) == ["ben", "👨‍👩‍👧"])
        #expect(try await Fix.check({ (...34).contains($0.age) }, swift: { (...34).contains($0.age) }) == ["Ann", "ben", "👨‍👩‍👧"])
    }

    @Test
    func emptyRangesMatchNothing() async throws {
        #expect(try await Fix.check({ (34 ..< 34).contains($0.age) }, swift: { _ in false }) == [])
        #expect(try await Fix.check({ (0 ..< 0).contains($0.score) }, swift: { _ in false }) == [])
    }

    @Test
    func singleValueRanges() async throws {
        #expect(try await Fix.check({ (34 ... 34).contains($0.age) }, swift: { $0.age == 34 }) == ["Ann"])
    }

    // MARK: - Types

    @Test
    func dates() async throws {
        let start = Date(timeIntervalSince1970: 100 * Fix.day), end = Date(timeIntervalSince1970: 200 * Fix.day)
        #expect(try await Fix.check({ (start ..< end).contains($0.born) }, swift: { (start ..< end).contains($0.born) }) == ["Ann"])
        #expect(try await Fix.check({ (start ... end).contains($0.born) }, swift: { (start ... end).contains($0.born) }) == ["Ann", "👨‍👩‍👧"])
        #expect(try await Fix.check({ (...Date(timeIntervalSince1970: 0)).contains($0.died) },
                                    swift: { $0.died.map { $0 <= Date(timeIntervalSince1970: 0) } ?? false }) == ["José"])
    }

    @Test
    func floatingPoint() async throws {
        #expect(try await Fix.check({ (1.65 ..< 1.8).contains($0.height) }, swift: { (1.65 ..< 1.8).contains($0.height) }) == ["Ann", "José"])
        #expect(try await Fix.check({ (Float(0.5)...).contains($0.width) }, swift: { $0.width >= 0.5 }) == ["ben", "José", "👨‍👩‍👧"])
    }

    @Test
    func text() async throws {
        #expect(try await Fix.check({ ("A" ..< "K").contains($0.name) }, swift: { ("A" ..< "K").contains($0.name) }) == ["Ann", "José"])
        let grades: ClosedRange<Character> = "A" ... "B"
        #expect(try await Fix.check({ grades.contains($0.grade) }, swift: { grades.contains($0.grade) }) == ["Ann"])
    }

    @Test
    func comparableEnums() async throws {
        #expect(try await Fix.check({ (FixLevel.middle...).contains($0.level) }, swift: { $0.level >= .middle }) == ["Ann", "ben", "👨‍👩‍👧"])
    }

    @Test
    func optionals() async throws {
        #expect(try await Fix.check({ (0 ... 100).contains($0.score) }, swift: { $0.score.map((0 ... 100).contains) ?? false }) == ["Ann", "José"])
        #expect(try await Fix.check({ (0...).contains($0.score) }, swift: { $0.score.map { $0 >= 0 } ?? false }) == ["Ann", "José"])
        #expect(try await Fix.check({ (..<0).contains($0.score) }, swift: { $0.score.map { $0 < 0 } ?? false }) == ["👨‍👩‍👧"])
        #expect(try await Fix.check({ (...0).contains($0.score) }, swift: { $0.score.map { $0 <= 0 } ?? false }) == ["José", "👨‍👩‍👧"])
        #expect(try await Fix.check({ (0 ..< 90).contains($0.score) }, swift: { $0.score.map((0 ..< 90).contains) ?? false }) == ["José"])
    }

    @Test
    func typesWithNoStoredFormThrow() throws {
        struct Unstorable: Comparable {
            let raw: Int
            static func < (lhs: Self, rhs: Self) -> Bool { lhs.raw < rhs.raw }
        }
        let projection = Projection<FixPerson, Unstorable>(operand: .path([.property(\FixPerson.age)]))
        guard case .unsupportedValue? = try Fix.error({ _ in (Unstorable(raw: 1)...).contains(projection) }) else { Issue.record("expected an error"); return }
    }

    // MARK: - Elsewhere in a filter

    @Test
    func throughRelationships() async throws {
        #expect(try await Fix.check({ (1 ... 10).contains($0.pet.age) }, swift: { $0.pet.map { (1 ... 10).contains($0.age) } ?? false }) == ["Ann"])
        #expect(try await Fix.check({ (3...).contains($0.pets.count) }, swift: { $0.pets.count >= 3 }) == [])
        #expect(try await Fix.check({ (1 ... 2).contains($0.pets.count) }, swift: { (1 ... 2).contains($0.pets.count) }) == ["Ann", "José"])
        #expect(try await Fix.check({ (30...).contains($0.pet.age ?? 100) }, swift: { ($0.pet?.age ?? 100) >= 30 }) == ["ben", "José", "👨‍👩‍👧"])
    }

    @Test
    func onElements() async throws {
        #expect(try await Fix.check({ $0.numbers.contains { (2 ... 3).contains($0) } }, swift: { $0.numbers.contains { (2 ... 3).contains($0) } }) == ["Ann"])
        #expect(try await Fix.check({ $0.pets.allSatisfy { (10...).contains($0.age) } }, swift: { $0.pets.allSatisfy { $0.age >= 10 } }) == ["ben", "José", "👨‍👩‍👧"])
        #expect(try await Fix.check({ (50 ..< 95).contains($0.scores["math"]) }, swift: { $0.scores["math"].map { (50 ..< 95).contains($0) } ?? false }) == ["Ann"])
    }

    @Test
    func combinedWithOtherFilters() async throws {
        #expect(try await Fix.check({ (18...).contains($0.age) && $0.isActive || !(..<60).contains($0.age) },
                                    swift: { $0.age >= 18 && $0.isActive || $0.age >= 60 }) == ["Ann", "José"])
    }
}
