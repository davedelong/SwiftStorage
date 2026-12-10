//
//  ArithmeticFilterTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

import Foundation
import Testing
@testable import SwiftStorage

struct ArithmeticFilterTests {

    // MARK: - Generated SQL

    @Test
    func operatorsAreSQLOperators() throws {
        #expect(try Fix.sql { $0.age + $0.shoe == 1 }.where == "Q_FixPerson.age + Q_FixPerson.shoe IS ?1")
        #expect(try Fix.sql { $0.age - 2 == 1 }.where == "Q_FixPerson.age - ?1 IS ?2")
        #expect(try Fix.sql { 2 * $0.age < 1 }.where == "?1 * Q_FixPerson.age < ?2")
        #expect(try Fix.sql { $0.age / 2 == 1 }.where == "Q_FixPerson.age / ?1 IS ?2")
        #expect(try Fix.sql { $0.age % 2 == 1 }.where == "Q_FixPerson.age % ?1 IS ?2")
        #expect(try Fix.sql { $0.name + "!" == "x" }.where == "Q_FixPerson.name || ?1 IS ?2")
        #expect(try Fix.sql { -$0.age == 1 }.where == "?1 - Q_FixPerson.age IS ?2")
    }

    @Test
    func groupingIsKept() throws {
        #expect(try Fix.sql { ($0.age + 1) * 2 == 1 }.where == "( Q_FixPerson.age + ?1 ) * ?2 IS ?3")
        #expect(try Fix.sql { $0.age + 1 * $0.shoe == 1 }.where == "Q_FixPerson.age + ?1 * Q_FixPerson.shoe IS ?2")
        #expect(try Fix.sql { $0.age - ($0.shoe - 1) == 1 }.where == "Q_FixPerson.age - ( Q_FixPerson.shoe - ?1 ) IS ?2")
    }

    @Test
    func valuesAreBoundAsTheirOwnType() throws {
        #expect(try Fix.sql { $0.height * 2 > 1 }.bindings == [.real(2), .real(1)])
        #expect(try Fix.sql { $0.age * 2 > 1 }.bindings == [.integer(2), .integer(1)])
    }

    // MARK: - Integers

    @Test
    func addition() async throws {
        #expect(try await Fix.check({ $0.age + $0.shoe == 34 }, swift: { $0.age + $0.shoe == 34 }) == ["ben"])
        #expect(try await Fix.check({ $0.age + 1 > 35 }, swift: { $0.age + 1 > 35 }) == ["José"])
        #expect(try await Fix.check({ 100 + $0.age < 118 }, swift: { 100 + $0.age < 118 }) == ["ben"])
    }

    @Test
    func subtraction() async throws {
        #expect(try await Fix.check({ $0.age - $0.shoe == 0 }, swift: { $0.age - $0.shoe == 0 }) == ["ben"])
        #expect(try await Fix.check({ $0.age - 40 > 0 }, swift: { $0.age - 40 > 0 }) == ["José"])
        #expect(try await Fix.check({ 18 - $0.age >= 0 }, swift: { 18 - $0.age >= 0 }) == ["ben", "👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.age - ($0.shoe - 1) == 1 }, swift: { $0.age - ($0.shoe - 1) == 1 }) == ["ben"])
    }

    @Test
    func multiplication() async throws {
        #expect(try await Fix.check({ $0.age * $0.shoe > 250 }, swift: { $0.age * $0.shoe > 250 }) == ["Ann", "ben", "José"])
        #expect(try await Fix.check({ ($0.age + 1) * 2 == 36 }, swift: { ($0.age + 1) * 2 == 36 }) == ["ben"])
        #expect(try await Fix.check({ 3 * $0.age == 54 }, swift: { 3 * $0.age == 54 }) == ["👨‍👩‍👧"])
    }

    @Test
    func divisionRoundsTowardZero() async throws {
        #expect(try await Fix.check({ $0.age / 10 == 3 }, swift: { $0.age / 10 == 3 }) == ["Ann"])
        #expect(try await Fix.check({ ($0.score ?? 1) / 2 == -3 }, swift: { ($0.score ?? 1) / 2 == -3 }) == ["👨‍👩‍👧"])
        #expect(try await Fix.check({ 100 / $0.age == 5 }, swift: { 100 / $0.age == 5 }) == ["ben", "👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.age / $0.shoe == 1 }, swift: { $0.age / $0.shoe == 1 }) == ["ben"])
    }

    @Test
    func remaindersHaveTheSignOfTheDividend() async throws {
        #expect(try await Fix.check({ $0.age % 2 == 0 }, swift: { $0.age % 2 == 0 }) == ["Ann", "👨‍👩‍👧"])
        #expect(try await Fix.check({ ($0.score ?? 0) % 4 == -3 }, swift: { ($0.score ?? 0) % 4 == -3 }) == ["👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.age % $0.shoe == 0 }, swift: { $0.age % $0.shoe == 0 }) == ["ben"])
        #expect(try await Fix.check({ 70 % $0.age == 2 }, swift: { 70 % $0.age == 2 }) == ["Ann", "ben"])
    }

    @Test
    func negation() async throws {
        #expect(try await Fix.check({ -$0.age < -34 }, swift: { -$0.age < -34 }) == ["José"])
        #expect(try await Fix.check({ -($0.age - $0.shoe) == 0 }, swift: { -($0.age - $0.shoe) == 0 }) == ["ben"])
    }

    @Test
    func dividingByZeroNeverMatches() async throws {
        let store = try await Fix.store()
        #expect(try await store.fetch(FixPerson.self) { 1 / ($0.age - $0.age) == 0 }.isEmpty)
        #expect(try await store.fetch(FixPerson.self) { 1 / ($0.age - $0.age) < 1 }.isEmpty)
        #expect(try await store.fetch(FixPerson.self) { $0.age % ($0.age - $0.age) >= 0 }.isEmpty)
    }

    @Test
    func overflowDoesNotTrap() async throws {
        let store = try await Fix.store()
        #expect(try await store.fetch(FixPerson.self) { $0.age + Int.max > 0 }.count == 4)
    }

    @Test
    func otherIntegerTypes() async throws {
        struct Sizes: Equatable {
            let int8: Int8, int16: Int16, int32: Int32, int64: Int64, uint8: UInt8, uint16: UInt16, uint32: UInt32, uint64: UInt64, uint: UInt
        }
        let store = try Store(schema: try Schema(Sizes.self), location: .memory)
        let sizes = Sizes(int8: 1, int16: 2, int32: 3, int64: 4, uint8: 5, uint16: 6, uint32: 7, uint64: 8, uint: 9)
        try await store.save(sizes)
        #expect(try await store.fetch(Sizes.self) { $0.int8 + 1 == 2 && $0.int16 - 1 == 1 && $0.int32 * 2 == 6 && $0.int64 / 2 == 2 } == [sizes])
        #expect(try await store.fetch(Sizes.self) { $0.uint8 % 2 == 1 && $0.uint16 + 1 == 7 && $0.uint32 - 1 == 6 && $0.uint64 * 2 == 16 && $0.uint / 2 == 4 } == [sizes])
    }

    // MARK: - Floating point

    @Test
    func doubles() async throws {
        #expect(try await Fix.check({ $0.height + 1 == 3 }, swift: { $0.height + 1 == 3 }) == ["👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.height / 2 == 1 }, swift: { $0.height / 2 == 1 }) == ["👨‍👩‍👧"])
        #expect(try await Fix.check({ 2 - $0.height < 0.25 }, swift: { 2 - $0.height < 0.25 }) == ["ben", "👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.height * $0.height > 3 }, swift: { $0.height * $0.height > 3 }) == ["ben", "👨‍👩‍👧"])
        #expect(try await Fix.check({ -$0.height <= -1.8 }, swift: { -$0.height <= -1.8 }) == ["ben", "👨‍👩‍👧"])
    }

    @Test
    func wholeDoublesDivideAsDoubles() async throws {
        let store = try Store(schema: try Schema(FixItem.self), location: .memory)
        try await store.save(FixItem(name: "a", price: 5))
        #expect(try await store.fetch(FixItem.self) { $0.price / 2 == 2.5 }.count == 1)
    }

    @Test
    func floats() async throws {
        #expect(try await Fix.check({ $0.width * 4 == 1 }, swift: { $0.width * 4 == 1 }) == ["Ann"])
        #expect(try await Fix.check({ $0.width + 0.25 > 0.75 }, swift: { $0.width + 0.25 > 0.75 }) == ["👨‍👩‍👧"])
    }

    // MARK: - Dates

    @Test
    func secondsBetweenDates() async throws {
        let epoch = Date(timeIntervalSince1970: 0)
        #expect(try await Fix.check({ ($0.died ?? epoch) - $0.born == 30 * Fix.day }, swift: { ($0.died ?? epoch).timeIntervalSince($0.born) == 30 * Fix.day }) == ["Ann"])
        #expect(try await Fix.check({ $0.born - epoch > 150 * Fix.day }, swift: { $0.born.timeIntervalSince(epoch) > 150 * Fix.day }) == ["ben", "👨‍👩‍👧"])
        #expect(try await Fix.check({ epoch - $0.born > 0 }, swift: { epoch.timeIntervalSince($0.born) > 0 }) == ["José"])
        #expect(try await Fix.check({ $0.born.timeIntervalSince(epoch) < 0 }, swift: { $0.born.timeIntervalSince(epoch) < 0 }) == ["José"])
        #expect(try await Fix.check({ $0.born.timeIntervalSince($0.died ?? epoch) < 0 }, swift: { $0.born.timeIntervalSince($0.died ?? epoch) < 0 }) == ["Ann", "José"])
    }

    @Test
    func datesMoveBySeconds() async throws {
        let later = Date(timeIntervalSince1970: 101 * Fix.day)
        #expect(try await Fix.check({ $0.born + Fix.day == later }, swift: { $0.born + Fix.day == later }) == ["Ann"])
        #expect(try await Fix.check({ $0.born - Fix.day > later }, swift: { $0.born - Fix.day > later }) == ["ben", "👨‍👩‍👧"])
        #expect(try await Fix.check({ $0.born + $0.height * Fix.day < later }, swift: { $0.born + $0.height * Fix.day < later }) == ["José"])
        #expect(try await Fix.check({ $0.born - $0.height * Fix.day < later }, swift: { $0.born - $0.height * Fix.day < later }) == ["Ann", "José"])
    }

    // MARK: - Text

    @Test
    func concatenation() async throws {
        #expect(try await Fix.check({ $0.name + "@" + $0.username == "José@jose" }, swift: { $0.name + "@" + $0.username == "José@jose" }) == ["José"])
        #expect(try await Fix.check({ "Dr. " + $0.name == "Dr. Ann" }, swift: { "Dr. " + $0.name == "Dr. Ann" }) == ["Ann"])
        #expect(try await Fix.check({ $0.email.hasPrefix($0.username + "@") }, swift: { $0.email.hasPrefix($0.username + "@") }) == ["Ann"])
        #expect(try await Fix.check({ ($0.name + $0.username).count == 6 }, swift: { ($0.name + $0.username).count == 6 }) == ["Ann", "ben"])
    }

    // MARK: - Elsewhere in a filter

    @Test
    func withRangesAndMembership() async throws {
        #expect(try await Fix.check({ (40 ..< 50).contains($0.age + $0.shoe) }, swift: { (40 ..< 50).contains($0.age + $0.shoe) }) == ["Ann"])
        #expect(try await Fix.check({ [34, 22].contains($0.age + $0.shoe) }, swift: { [34, 22].contains($0.age + $0.shoe) }) == ["ben", "👨‍👩‍👧"])
    }

    @Test
    func withCounts() async throws {
        #expect(try await Fix.check({ $0.pets.count * 2 + $0.codes.count == 7 }, swift: { $0.pets.count * 2 + $0.codes.count == 7 }) == ["Ann"])
        #expect(try await Fix.check({ $0.name.count + $0.username.count > 7 }, swift: { $0.name.count + $0.username.count > 7 }) == ["José"])
    }

    @Test
    func throughRelationships() async throws {
        #expect(try await Fix.check({ ($0.pet.age ?? 0) * 2 > $0.age }, swift: { ($0.pet?.age ?? 0) * 2 > $0.age }) == ["José"])
    }

    @Test
    func onElements() async throws {
        #expect(try await Fix.check({ $0.items.contains { $0.price * 2 == 200 } }, swift: { $0.items.contains { $0.price * 2 == 200 } }) == ["Ann"])
        #expect(try await Fix.check({ $0.numbers.contains { $0 % 2 == 0 } }, swift: { $0.numbers.contains { $0 % 2 == 0 } }) == ["Ann", "👨‍👩‍👧"])
    }

    @Test
    func typesWithNoStoredFormThrow() throws {
        let projection = Projection<FixPerson, Float16>(operand: .path([.property(\FixPerson.height)]))
        guard case .unsupportedValue? = try Fix.error({ _ in SwiftStorage.Filter(.compare((projection + 1).operand, .equal, .value(.null))) }) else {
            Issue.record("expected an error"); return
        }
    }
}
