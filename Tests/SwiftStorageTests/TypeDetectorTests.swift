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
        #expect(underlyingPrimitiveType(Int.self) != nil)
        #expect(underlyingPrimitiveType(Int?.self) != nil)
        #expect(underlyingPrimitiveType(String??.self) != nil)
        #expect(underlyingPrimitiveType(FilterMood.self) != nil)
        #expect(underlyingPrimitiveType(FilterMood?.self) != nil)
        #expect(underlyingPrimitiveType(FilterPet.self) == nil)
        #expect(underlyingPrimitiveType(Array<Int>.self) == nil)
        #expect(underlyingPrimitiveType(FilterPet?.self) == nil)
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
}
