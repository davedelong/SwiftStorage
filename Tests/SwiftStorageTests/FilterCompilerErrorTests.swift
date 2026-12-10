//
//  FilterCompilerErrorTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import Testing
@testable import SwiftStorage

extension Dictionary {
    fileprivate var keyList: Array<Key> { Array(keys) }
}

/// Filters that can't be compiled. The operators don't allow some of them, so those are built by hand.
struct FilterCompilerErrorTests {

    private typealias Operand = FilterOperand

    private func error(_ node: FilterNode) throws -> StoreError? { try Fix.error { _ in SwiftStorage.Filter(node) } }

    /// Checks that a filter throws `unsupportedKeyPath`.
    private func expectUnsupported(_ error: StoreError?, _ expectedField: String, _ expectedReason: String, sourceLocation: SourceLocation = #_sourceLocation) {
        guard case .unsupportedKeyPath(_, let field, let reason)? = error else {
            Issue.record("got \(String(describing: error))", sourceLocation: sourceLocation)
            return
        }
        #expect(field == expectedField, sourceLocation: sourceLocation)
        #expect(reason.contains(expectedReason), sourceLocation: sourceLocation)
    }

    private func expectUnsupportedValue(_ error: StoreError?, _ expected: any Any.Type, sourceLocation: SourceLocation = #_sourceLocation) {
        guard case .unsupportedValue(let type)? = error else {
            Issue.record("got \(String(describing: error))", sourceLocation: sourceLocation)
            return
        }
        #expect(isEqual(type, expected), sourceLocation: sourceLocation)
    }

    private func expectUnknown(_ error: StoreError?, _ expected: AnyKeyPath, sourceLocation: SourceLocation = #_sourceLocation) {
        guard case .unknownKeyPath(_, let keyPath)? = error else {
            Issue.record("got \(String(describing: error))", sourceLocation: sourceLocation)
            return
        }
        #expect(keyPath == expected, sourceLocation: sourceLocation)
    }

    // MARK: - Paths

    @Test
    func wholeCollectionsOfStoredValues() throws {
        expectUnsupported(try Fix.error { $0.pets[0].referrers(\FixPerson.pets) == [] }, "self", "collections can only be filtered with")
    }

    @Test
    func propertiesOfADictionaryThatIsNotStored() throws {
        expectUnsupported(try Fix.error { $0.scores.keyList.contains("math") }, "scores", "a collection's elements")
    }

    @Test
    func propertiesOfADictionaryElement() throws {
        expectUnsupported(try Fix.error { $0.scores.contains { $0.value.magnitude == 1 } }, "scores", "only the properties of a stored type")
        typealias Element = Dictionary<String, Int>.Element
        expectUnsupported(try Fix.error { $0.scores.contains { $0[dynamicMember: \Element.self].key == "" } }, "scores", "only the properties of a stored type")
    }

    @Test
    func wholeDictionaryElements() throws {
        typealias Element = Dictionary<String, Int>.Element
        let scores = Operand.path([.property(\FixPerson.scores)])
        let one = Operand.value(.integer(1))
        expectUnknown(try error(.quantified(scores, .any, .compare(.path([.property(\Element.self)]), .equal, one))), \Element.self)
        expectUnsupported(try error(.quantified(scores, .any, .quantified(.path([.property(\Element.value)]), .any, .and([])))), "scores", "its elements aren't collections")
    }

    @Test
    func keysThatAreNotValues() throws {
        for key in [Operand.value(.null), .path([.property(\FixPerson.name)])] {
            expectUnsupported(try error(.compare(.path([.property(\FixPerson.scores), .key(key)]), .equal, .value(.integer(1)))), "scores", "only be looked up by value")
        }
    }

    @Test
    func keyPathsOfMoreThanOneProperty() throws {
        expectUnknown(try Fix.error { $0[dynamicMember: \FixPerson.address.city] == "Portland" }, \FixPerson.address.city)
    }

    @Test
    func lookingUpSomethingThatIsNotACollection() throws {
        let age = PathComponent.property(\FixPerson.age)
        let one = Operand.value(.integer(1))
        expectUnsupported(try error(.compare(.path([.index(0)]), .equal, one)), "[key]", "only a stored dictionary or array")
        expectUnsupported(try error(.compare(.path([.index(0), age]), .equal, one)), "[key]", "only a stored dictionary or array")
        expectUnsupported(try error(.compare(.path([age, .index(0)]), .equal, one)), "age", "only a stored dictionary or array")
        expectUnsupported(try error(.compare(.path([age, .key(one)]), .equal, one)), "age", "only a stored dictionary or array")
    }

    @Test
    func referrersThroughAPrimitive() throws {
        let people = Operand.referrers(.path([.property(\FixPerson.pet)]), owner: .for(FixPerson.self), \FixPerson.name)
        expectUnsupported(try error(.quantified(people, .any, .and([]))), "name", "doesn't refer to a stored value")
    }

    // MARK: - Stored values

    @Test
    func defaultsForRelationships() throws {
        expectUnsupportedValue(try Fix.error { ($0.pet ?? Fix.rex) == Fix.rex }, FixPet.self)
    }

    @Test
    func comparingTwoConstants() throws {
        let address = Operand(FixAddress())
        expectUnsupportedValue(try error(.compare(address, .equal, address)), FixAddress.self)
    }

    @Test
    func referrersOfAValueWithoutAnID() throws {
        let people = Operand.referrers(Operand(FixAddress()), owner: .for(FixPerson.self), \FixPerson.address)
        expectUnsupportedValue(try error(.quantified(people, .any, .and([]))), FixAddress.self)
    }

    @Test
    func valuesWithTheWrongFields() throws {
        func compare(_ name: String, _ value: Operand) throws -> StoreError? {
            try error(.compare(.path([.property(\FixPerson.address)]), .equal, .record(.for(FixAddress.self), .fields([(name, value)]))))
        }
        expectUnsupported(try compare("planet", .value(.text("Earth"))), "planet", "isn't a stored field")
        expectUnsupportedValue(try compare("city", .unsupported(.for(FixItem.self))), FixItem.self)
        expectUnsupported(try compare("city", .path([])), "city", "can't be compared")
    }

    // MARK: - Projections

    @Test
    func onlyPropertiesHaveAPath() {
        let person = Projection<FixPerson, FixPerson>()
        #expect(person.address.city.path == [\FixPerson.address, \FixAddress.city])
        #expect((person.nickname ?? "").path == [])
        let root: FilterRoot? = (person.nickname ?? "").root
        #expect(root == nil)
    }
}
