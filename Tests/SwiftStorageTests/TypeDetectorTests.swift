//
//  TypeDetectorTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import Testing
@testable import SwiftStorage

struct TypeDetectorTests {

    @Test
    func primitives() {
        #expect(isAnyPrimitiveType(Int.self))
        #expect(isAnyPrimitiveType(Int?.self))
        #expect(isAnyPrimitiveType(String??.self))
        #expect(isAnyPrimitiveType(FilterMood.self))
        #expect(isAnyPrimitiveType(FilterMood?.self))
        #expect(isAnyPrimitiveType(FilterPet.self) == false)
        #expect(isAnyPrimitiveType(Array<Int>.self) == false)
        #expect(isAnyPrimitiveType(FilterPet?.self) == false)
    }

    @Test
    func optionalsOfPrimitivesAreStoredTheSameWay() {
        #expect(Optional<Int>.storageType == .integer)
        #expect(Optional<Double>.storageType == .real)
        #expect(Optional<String>.storageType == .text)
        #expect(Optional<Data>.storageType == .blob)
        #expect(Optional<Int>.isOptional)
    }

    @Test
    func optionals() {
        #expect(isOptional(Int?.self))
        #expect(isOptional(FilterPet??.self))
        #expect(isOptional(Int.self) == false)
        #expect(Optional<Int>.none.isNull)
        #expect(Optional(1).isNull == false)
    }

    @Test
    func nils() {
        #expect(isNil(Optional<Int>.none as Any))
        #expect(isNil(Optional(Optional<Int>.none) as Any))
        #expect(isNil(Optional(1) as Any) == false)
        #expect(isNil(1) == false)
    }

    @Test
    func multipleValues() {
        #expect(isMultiValue(Array<Int>.self))
        #expect(isMultiValue(Set<String>.self))
        #expect(isMultiValue(Dictionary<String, Int>.self))
        // sequences, but each is stored as one value
        #expect(isMultiValue(String.self) == false)
        #expect(isMultiValue(Data.self) == false)
        #expect(isMultiValue(FilterPet.self) == false)
    }

    @Test
    func collectionsAreOnlyMadeFromTheRightElements() {
        #expect(Array<Int>.make(from: [1, 2]) as? Array<Int> == [1, 2])
        #expect(Array<Int>.make(from: [1, "2"]) == nil)
        #expect(Set<Int>.make(from: [1, 2]) as? Set<Int> == [1, 2])
        #expect(Set<Int>.make(from: [1, "2"]) == nil)
        #expect(Dictionary<String, Int>.make(from: [("a", 1)]) as? Dictionary<String, Int> == ["a": 1])
        #expect(Dictionary<String, Int>.make(from: [("a", 1), (2, 2)]) == nil)
        #expect(Dictionary<String, Int>.make(from: [("a", "1")]) == nil)
    }

    @Test
    func identifiers() {
        #expect(isEqual(FilterPerson.identifierType, Int.self))
        #expect(isEqual(Author.identifierType, String.self))
    }

    @Test
    func kinds() {
        func kind(_ type: any Any.Type) -> TypeDescriptor.Kind { TypeDescriptor.for(type).kind }

        let different: Array<any Any.Type> = [Int.self, Set<Int>.self, Set<String>.self, Array<Int>.self, Array<String>.self, Dictionary<Int, Int>.self,
                                              Dictionary<Int, String>.self, Dictionary<String, Int>.self, FilterPet.self, FilterPerson.self, (() -> Void).self]
        for (i, l) in different.enumerated() {
            for (j, r) in different.enumerated() {
                #expect((kind(l) == kind(r)) == (i == j), "\(l) and \(r)")
            }
        }
        // the same kind of thing, even though they're different types
        #expect(kind(Int.self) == kind(String?.self))
        #expect(kind(FilterPet.self) == kind(FilterPet?.self))
    }
}
