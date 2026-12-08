//
//  OperatorFilterTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import Testing
@testable import SwiftStorage

/// Two properties of the same type. At file scope so its table name is stable (see RelationshipTableTests).
struct OperatorRow<V: Sendable>: Identifiable, Sendable {
    let id: Int
    let a: V
    let b: V
}

/// The comparison operators, which every type that can be stored has its own copies of.
struct OperatorFilterTests {

    private typealias Match<V: Sendable> = (Matcher<OperatorRow<V>, OperatorRow<V>>) -> SwiftStorage.Filter<OperatorRow<V>>

    /// The ways to write a comparison: a property with a value, a value with a property, and two properties.
    private typealias Forms<V: Sendable> = (Match<V>, Match<V>, Match<V>)

    /// Checks that each form fetches the rows that `swift` picks, out of every pair of `values`. The value compared with is `values[1]`.
    private func check<V: Sendable>(_ values: Array<V>, _ forms: Forms<V>, _ swift: (V, V) -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        var rows = Array<OperatorRow<V>>()
        for a in values {
            for b in values { rows.append(OperatorRow(id: rows.count, a: a, b: b)) }
        }
        let store = try Store(schema: try Schema(OperatorRow<V>.self))
        for row in rows { try await store.save(row) }

        func ids(_ match: Match<V>) async throws -> Array<Int> { try await store.fetch(OperatorRow<V>.self, where: match).map(\.id) }
        #expect(try await ids(forms.0) == rows.filter { swift($0.a, values[1]) }.map(\.id), sourceLocation: sourceLocation)
        #expect(try await ids(forms.1) == rows.filter { swift(values[1], $0.a) }.map(\.id), sourceLocation: sourceLocation)
        #expect(try await ids(forms.2) == rows.filter { swift($0.a, $0.b) }.map(\.id), sourceLocation: sourceLocation)
    }

    // MARK: - Types with an order

    @Test
    func int8() async throws {
        let values: Array<Int8> = [1, 2, 3]
        let v = values[1]
        try await check(values, ({ $0.a == v }, { v == $0.a }, { $0.a == $0.b }), ==)
        try await check(values, ({ $0.a != v }, { v != $0.a }, { $0.a != $0.b }), !=)
        try await check(values, ({ $0.a < v }, { v < $0.a }, { $0.a < $0.b }), <)
        try await check(values, ({ $0.a <= v }, { v <= $0.a }, { $0.a <= $0.b }), <=)
        try await check(values, ({ $0.a > v }, { v > $0.a }, { $0.a > $0.b }), >)
        try await check(values, ({ $0.a >= v }, { v >= $0.a }, { $0.a >= $0.b }), >=)
    }

    @Test
    func int16() async throws {
        let values: Array<Int16> = [-1, 0, 1]
        let v = values[1]
        try await check(values, ({ $0.a == v }, { v == $0.a }, { $0.a == $0.b }), ==)
        try await check(values, ({ $0.a != v }, { v != $0.a }, { $0.a != $0.b }), !=)
        try await check(values, ({ $0.a < v }, { v < $0.a }, { $0.a < $0.b }), <)
        try await check(values, ({ $0.a <= v }, { v <= $0.a }, { $0.a <= $0.b }), <=)
        try await check(values, ({ $0.a > v }, { v > $0.a }, { $0.a > $0.b }), >)
        try await check(values, ({ $0.a >= v }, { v >= $0.a }, { $0.a >= $0.b }), >=)
    }

    @Test
    func int32() async throws {
        let values: Array<Int32> = [1, 2, 3]
        let v = values[1]
        try await check(values, ({ $0.a == v }, { v == $0.a }, { $0.a == $0.b }), ==)
        try await check(values, ({ $0.a != v }, { v != $0.a }, { $0.a != $0.b }), !=)
        try await check(values, ({ $0.a < v }, { v < $0.a }, { $0.a < $0.b }), <)
        try await check(values, ({ $0.a <= v }, { v <= $0.a }, { $0.a <= $0.b }), <=)
        try await check(values, ({ $0.a > v }, { v > $0.a }, { $0.a > $0.b }), >)
        try await check(values, ({ $0.a >= v }, { v >= $0.a }, { $0.a >= $0.b }), >=)
    }

    @Test
    func int64() async throws {
        let values: Array<Int64> = [.min, 0, .max]
        let v = values[1]
        try await check(values, ({ $0.a == v }, { v == $0.a }, { $0.a == $0.b }), ==)
        try await check(values, ({ $0.a != v }, { v != $0.a }, { $0.a != $0.b }), !=)
        try await check(values, ({ $0.a < v }, { v < $0.a }, { $0.a < $0.b }), <)
        try await check(values, ({ $0.a <= v }, { v <= $0.a }, { $0.a <= $0.b }), <=)
        try await check(values, ({ $0.a > v }, { v > $0.a }, { $0.a > $0.b }), >)
        try await check(values, ({ $0.a >= v }, { v >= $0.a }, { $0.a >= $0.b }), >=)
    }

    @Test
    func int() async throws {
        let values: Array<Int> = [-5, 0, 5]
        let v = values[1]
        try await check(values, ({ $0.a == v }, { v == $0.a }, { $0.a == $0.b }), ==)
        try await check(values, ({ $0.a != v }, { v != $0.a }, { $0.a != $0.b }), !=)
        try await check(values, ({ $0.a < v }, { v < $0.a }, { $0.a < $0.b }), <)
        try await check(values, ({ $0.a <= v }, { v <= $0.a }, { $0.a <= $0.b }), <=)
        try await check(values, ({ $0.a > v }, { v > $0.a }, { $0.a > $0.b }), >)
        try await check(values, ({ $0.a >= v }, { v >= $0.a }, { $0.a >= $0.b }), >=)
    }

    @Test
    func uint8() async throws {
        let values: Array<UInt8> = [0, 1, 255]
        let v = values[1]
        try await check(values, ({ $0.a == v }, { v == $0.a }, { $0.a == $0.b }), ==)
        try await check(values, ({ $0.a != v }, { v != $0.a }, { $0.a != $0.b }), !=)
        try await check(values, ({ $0.a < v }, { v < $0.a }, { $0.a < $0.b }), <)
        try await check(values, ({ $0.a <= v }, { v <= $0.a }, { $0.a <= $0.b }), <=)
        try await check(values, ({ $0.a > v }, { v > $0.a }, { $0.a > $0.b }), >)
        try await check(values, ({ $0.a >= v }, { v >= $0.a }, { $0.a >= $0.b }), >=)
    }

    @Test
    func uint16() async throws {
        let values: Array<UInt16> = [1, 2, 3]
        let v = values[1]
        try await check(values, ({ $0.a == v }, { v == $0.a }, { $0.a == $0.b }), ==)
        try await check(values, ({ $0.a != v }, { v != $0.a }, { $0.a != $0.b }), !=)
        try await check(values, ({ $0.a < v }, { v < $0.a }, { $0.a < $0.b }), <)
        try await check(values, ({ $0.a <= v }, { v <= $0.a }, { $0.a <= $0.b }), <=)
        try await check(values, ({ $0.a > v }, { v > $0.a }, { $0.a > $0.b }), >)
        try await check(values, ({ $0.a >= v }, { v >= $0.a }, { $0.a >= $0.b }), >=)
    }

    @Test
    func uint32() async throws {
        let values: Array<UInt32> = [0, 1, .max]
        let v = values[1]
        try await check(values, ({ $0.a == v }, { v == $0.a }, { $0.a == $0.b }), ==)
        try await check(values, ({ $0.a != v }, { v != $0.a }, { $0.a != $0.b }), !=)
        try await check(values, ({ $0.a < v }, { v < $0.a }, { $0.a < $0.b }), <)
        try await check(values, ({ $0.a <= v }, { v <= $0.a }, { $0.a <= $0.b }), <=)
        try await check(values, ({ $0.a > v }, { v > $0.a }, { $0.a > $0.b }), >)
        try await check(values, ({ $0.a >= v }, { v >= $0.a }, { $0.a >= $0.b }), >=)
    }

    @Test
    func uint64() async throws {
        let values: Array<UInt64> = [1, 2, 3]
        let v = values[1]
        try await check(values, ({ $0.a == v }, { v == $0.a }, { $0.a == $0.b }), ==)
        try await check(values, ({ $0.a != v }, { v != $0.a }, { $0.a != $0.b }), !=)
        try await check(values, ({ $0.a < v }, { v < $0.a }, { $0.a < $0.b }), <)
        try await check(values, ({ $0.a <= v }, { v <= $0.a }, { $0.a <= $0.b }), <=)
        try await check(values, ({ $0.a > v }, { v > $0.a }, { $0.a > $0.b }), >)
        try await check(values, ({ $0.a >= v }, { v >= $0.a }, { $0.a >= $0.b }), >=)
    }

    @Test
    func uint() async throws {
        let values: Array<UInt> = [1, 2, 3]
        let v = values[1]
        try await check(values, ({ $0.a == v }, { v == $0.a }, { $0.a == $0.b }), ==)
        try await check(values, ({ $0.a != v }, { v != $0.a }, { $0.a != $0.b }), !=)
        try await check(values, ({ $0.a < v }, { v < $0.a }, { $0.a < $0.b }), <)
        try await check(values, ({ $0.a <= v }, { v <= $0.a }, { $0.a <= $0.b }), <=)
        try await check(values, ({ $0.a > v }, { v > $0.a }, { $0.a > $0.b }), >)
        try await check(values, ({ $0.a >= v }, { v >= $0.a }, { $0.a >= $0.b }), >=)
    }

    @Test
    func float() async throws {
        let values: Array<Float> = [-0.5, 0, 0.5]
        let v = values[1]
        try await check(values, ({ $0.a == v }, { v == $0.a }, { $0.a == $0.b }), ==)
        try await check(values, ({ $0.a != v }, { v != $0.a }, { $0.a != $0.b }), !=)
        try await check(values, ({ $0.a < v }, { v < $0.a }, { $0.a < $0.b }), <)
        try await check(values, ({ $0.a <= v }, { v <= $0.a }, { $0.a <= $0.b }), <=)
        try await check(values, ({ $0.a > v }, { v > $0.a }, { $0.a > $0.b }), >)
        try await check(values, ({ $0.a >= v }, { v >= $0.a }, { $0.a >= $0.b }), >=)
    }

    @Test
    func double() async throws {
        let values: Array<Double> = [-0.1, 0, 0.1]
        let v = values[1]
        try await check(values, ({ $0.a == v }, { v == $0.a }, { $0.a == $0.b }), ==)
        try await check(values, ({ $0.a != v }, { v != $0.a }, { $0.a != $0.b }), !=)
        try await check(values, ({ $0.a < v }, { v < $0.a }, { $0.a < $0.b }), <)
        try await check(values, ({ $0.a <= v }, { v <= $0.a }, { $0.a <= $0.b }), <=)
        try await check(values, ({ $0.a > v }, { v > $0.a }, { $0.a > $0.b }), >)
        try await check(values, ({ $0.a >= v }, { v >= $0.a }, { $0.a >= $0.b }), >=)
    }

    @Test
    func date() async throws {
        let values: Array<Date> = [Date(timeIntervalSince1970: -1), Date(timeIntervalSince1970: 0), Date(timeIntervalSince1970: 1.5)]
        let v = values[1]
        try await check(values, ({ $0.a == v }, { v == $0.a }, { $0.a == $0.b }), ==)
        try await check(values, ({ $0.a != v }, { v != $0.a }, { $0.a != $0.b }), !=)
        try await check(values, ({ $0.a < v }, { v < $0.a }, { $0.a < $0.b }), <)
        try await check(values, ({ $0.a <= v }, { v <= $0.a }, { $0.a <= $0.b }), <=)
        try await check(values, ({ $0.a > v }, { v > $0.a }, { $0.a > $0.b }), >)
        try await check(values, ({ $0.a >= v }, { v >= $0.a }, { $0.a >= $0.b }), >=)
    }

    @Test
    func decimal() async throws {
        let values: Array<Decimal> = [1, 2, 3]
        let v = values[1]
        try await check(values, ({ $0.a == v }, { v == $0.a }, { $0.a == $0.b }), ==)
        try await check(values, ({ $0.a != v }, { v != $0.a }, { $0.a != $0.b }), !=)
        try await check(values, ({ $0.a < v }, { v < $0.a }, { $0.a < $0.b }), <)
        try await check(values, ({ $0.a <= v }, { v <= $0.a }, { $0.a <= $0.b }), <=)
        try await check(values, ({ $0.a > v }, { v > $0.a }, { $0.a > $0.b }), >)
        try await check(values, ({ $0.a >= v }, { v >= $0.a }, { $0.a >= $0.b }), >=)
    }

    @Test
    func character() async throws {
        let values: Array<Character> = ["a", "b", "c"]
        let v = values[1]
        try await check(values, ({ $0.a == v }, { v == $0.a }, { $0.a == $0.b }), ==)
        try await check(values, ({ $0.a != v }, { v != $0.a }, { $0.a != $0.b }), !=)
        try await check(values, ({ $0.a < v }, { v < $0.a }, { $0.a < $0.b }), <)
        try await check(values, ({ $0.a <= v }, { v <= $0.a }, { $0.a <= $0.b }), <=)
        try await check(values, ({ $0.a > v }, { v > $0.a }, { $0.a > $0.b }), >)
        try await check(values, ({ $0.a >= v }, { v >= $0.a }, { $0.a >= $0.b }), >=)
    }

    @Test
    func string() async throws {
        let values: Array<String> = ["a", "ab", "b"]
        let v = values[1]
        try await check(values, ({ $0.a == v }, { v == $0.a }, { $0.a == $0.b }), ==)
        try await check(values, ({ $0.a != v }, { v != $0.a }, { $0.a != $0.b }), !=)
        try await check(values, ({ $0.a < v }, { v < $0.a }, { $0.a < $0.b }), <)
        try await check(values, ({ $0.a <= v }, { v <= $0.a }, { $0.a <= $0.b }), <=)
        try await check(values, ({ $0.a > v }, { v > $0.a }, { $0.a > $0.b }), >)
        try await check(values, ({ $0.a >= v }, { v >= $0.a }, { $0.a >= $0.b }), >=)
    }

    @Test
    func uuid() async throws {
        let values: Array<UUID> = [UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, UUID(uuidString: "00000000-0000-0000-0000-0000000000AB")!, UUID(uuidString: "F0000000-0000-0000-0000-000000000000")!]
        let v = values[1]
        try await check(values, ({ $0.a == v }, { v == $0.a }, { $0.a == $0.b }), ==)
        try await check(values, ({ $0.a != v }, { v != $0.a }, { $0.a != $0.b }), !=)
        try await check(values, ({ $0.a < v }, { v < $0.a }, { $0.a < $0.b }), <)
        try await check(values, ({ $0.a <= v }, { v <= $0.a }, { $0.a <= $0.b }), <=)
        try await check(values, ({ $0.a > v }, { v > $0.a }, { $0.a > $0.b }), >)
        try await check(values, ({ $0.a >= v }, { v >= $0.a }, { $0.a >= $0.b }), >=)
    }

    @Test
    func rawValues() async throws {
        let values: Array<FixLevel> = [.low, .middle, .high]
        let v = values[1]
        try await check(values, ({ $0.a == v }, { v == $0.a }, { $0.a == $0.b }), ==)
        try await check(values, ({ $0.a != v }, { v != $0.a }, { $0.a != $0.b }), !=)
        try await check(values, ({ $0.a < v }, { v < $0.a }, { $0.a < $0.b }), <)
        try await check(values, ({ $0.a <= v }, { v <= $0.a }, { $0.a <= $0.b }), <=)
        try await check(values, ({ $0.a > v }, { v > $0.a }, { $0.a > $0.b }), >)
        try await check(values, ({ $0.a >= v }, { v >= $0.a }, { $0.a >= $0.b }), >=)
    }

    // MARK: - Types without one

    @Test
    func bool() async throws {
        let values: Array<Bool> = [false, true]
        let v = values[1]
        try await check(values, ({ $0.a == v }, { v == $0.a }, { $0.a == $0.b }), ==)
        try await check(values, ({ $0.a != v }, { v != $0.a }, { $0.a != $0.b }), !=)
    }

    @Test
    func url() async throws {
        let values: Array<URL> = [URL(string: "a:b")!, URL(string: "https://example.com/x?y=1")!]
        let v = values[1]
        try await check(values, ({ $0.a == v }, { v == $0.a }, { $0.a == $0.b }), ==)
        try await check(values, ({ $0.a != v }, { v != $0.a }, { $0.a != $0.b }), !=)
    }

    @Test
    func data() async throws {
        let values: Array<Data> = [Data(), Data([0]), Data([1, 2])]
        let v = values[1]
        try await check(values, ({ $0.a == v }, { v == $0.a }, { $0.a == $0.b }), ==)
        try await check(values, ({ $0.a != v }, { v != $0.a }, { $0.a != $0.b }), !=)
    }

    @Test
    func rawValuesWithoutAnOrder() async throws {
        let values: Array<FilterMood> = [.happy, .calm]
        let v = values[1]
        try await check(values, ({ $0.a == v }, { v == $0.a }, { $0.a == $0.b }), ==)
        try await check(values, ({ $0.a != v }, { v != $0.a }, { $0.a != $0.b }), !=)
    }

    @Test
    func storedValues() async throws {
        let values: Array<FilterPet> = [FilterPet(name: "Rex"), FilterPet(name: "Tom")]
        let v = values[1]
        try await check(values, ({ $0.a == v }, { v == $0.a }, { $0.a == $0.b }), ==)
        try await check(values, ({ $0.a != v }, { v != $0.a }, { $0.a != $0.b }), !=)
    }
}
