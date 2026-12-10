//
//  FilterFixtures.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

import Foundation
import Testing
@testable import SwiftStorage

// Values shared by the filter tests. Declared at file scope so their table names are stable (see RelationshipTableTests).

enum FixLevel: Int, Comparable {
    case low = 1, middle, high

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

struct FixAddress: Equatable {
    var street = "1 Main St"
    var city = "Portland"
}

struct FixItem: Equatable {
    var name: String
    var price = 1.0
    var quantity = 1
}

struct FixPet: Identifiable, Equatable {
    let id: Int
    var name: String
    var age = 1
    var nickname: String? = nil
    var toys = Array<FixItem>()
}

struct FixPerson: Identifiable, Equatable {
    let id: Int
    var name: String
    var nickname: String? = nil
    var username = "user"
    var email = "user@example.com"
    var age = 30
    var shoe = 9
    var score: Int? = nil
    var height = 1.5
    var width: Float = 0.5
    var level = FixLevel.low
    var grade: Character = "B"
    var born = Date(timeIntervalSince1970: 0)
    var died: Date? = nil
    var isActive = true
    var photo = Data()
    var favoritePet = ""
    var favoriteTag = ""
    var address = FixAddress()
    var pet: FixPet? = nil
    var pets = Array<FixPet>()
    var friends = Array<FixPerson>()
    var tags = Set<String>()
    var wishes = Set<String>()
    var codes = Array<String>()
    var numbers = Array<Int>()
    var weights = Array<Double>()
    var scores = Dictionary<String, Int>()
    var items = Array<FixItem>()
    var itemsByRoom = Dictionary<String, FixItem>()
}

enum Fix {

    static let day: TimeInterval = 86_400

    static let rex = FixPet(id: 1, name: "Rex", age: 5, toys: [FixItem(name: "ball", price: 2.5, quantity: 2)])
    static let tom = FixPet(id: 2, name: "Tom", age: 12, nickname: "Tommy")
    static let max = FixPet(id: 3, name: "Max", age: 40, nickname: "",
                            toys: [FixItem(name: "rope", price: 4, quantity: 1), FixItem(name: "stick", price: 0, quantity: 10)])

    static let ann = FixPerson(id: 1, name: "Ann", nickname: "Annie", username: "ann", email: "ann@example.com", age: 34, shoe: 8,
                               score: 90, height: 1.65, width: 0.25, level: .high, grade: "A", born: Date(timeIntervalSince1970: 100 * day),
                               died: Date(timeIntervalSince1970: 130 * day), isActive: true, photo: Data([1, 2, 3]),
                               favoritePet: "Rex", favoriteTag: "swift",
                               address: FixAddress(street: "Portland Ave", city: "Portland"), pet: rex, pets: [rex, tom],
                               tags: ["swift", "sql"], wishes: ["swift"], codes: ["a", "bb", "ccc"], numbers: [3, 1, 2], weights: [0.5, 1.5],
                               scores: ["math": 90, "art": 60],
                               items: [FixItem(name: "desk", price: 100, quantity: 2), FixItem(name: "pen", price: 1.5, quantity: 10)],
                               itemsByRoom: ["den": FixItem(name: "lamp", price: 20, quantity: 3)])
    static let ben = FixPerson(id: 2, name: "ben", username: "bob", email: "ben@example.com", age: 17, shoe: 17,
                               height: 1.8, level: .middle, grade: "b", born: Date(timeIntervalSince1970: 200.5 * day), isActive: false)
    static let josé = FixPerson(id: 3, name: "José", nickname: "", username: "jose", email: "JOSE@EXAMPLE.COM", age: 65, shoe: 10,
                                score: 0, height: 1.7, level: .low, grade: "C", born: Date(timeIntervalSince1970: -400 * day),
                                died: Date(timeIntervalSince1970: -10 * day), photo: Data([0]), favoritePet: "Max", favoriteTag: "go",
                                address: FixAddress(street: "Oak St", city: "Boston"), pet: max, pets: [max], friends: [ann, ben],
                                tags: ["sql"], wishes: ["go", "rust"], codes: ["bb"], numbers: [-5], weights: [2],
                                scores: ["math": 40, "mathematics": 95], items: [FixItem(name: "pen", price: 2, quantity: 1)],
                                itemsByRoom: ["den": FixItem(name: "sofa", price: 500), "yard": FixItem(name: "lamp", price: 5)])
    static let family = FixPerson(id: 4, name: "👨‍👩‍👧", nickname: "Strasse", username: "", email: "", age: 18, shoe: 4, score: -7,
                                  height: 2, width: 0.75, level: .high, grade: "é", born: Date(timeIntervalSince1970: 200 * day), isActive: false,
                                  address: FixAddress(street: "", city: "BOSTON"), friends: [ann],
                                  tags: ["swift", "go", "rust"], wishes: ["swift", "go", "rust"], codes: ["", "ccc"], numbers: [10, 10],
                                  scores: ["art": 100])

    static let everyone = [ann, ben, josé, family]

    static func store() async throws -> Store {
        let store = try Store(schema: try Schema(FixPerson.self), location: .memory)
        try await store.save(family, josé, ben, ann)
        return store
    }

    /// Checks that `filter` and its negation fetch what `swift` picks out of the same values, so the database is held
    /// to Swift's semantics rather than to hand-picked answers. Returns the matches' names, to show the filter isn't vacuous.
    @discardableResult
    static func check(_ filter: (Projection<FixPerson, FixPerson>) -> SwiftStorage.Filter<FixPerson>, swift: (FixPerson) -> Bool,
                      sourceLocation: SourceLocation = #_sourceLocation) async throws -> Array<String> {
        let store = try await store()
        let built = SwiftStorage.Filter(filter)
        let found = try await store.fetch(FixPerson.self, matching: built)
        #expect(found.map(\.name) == everyone.filter(swift).map(\.name), sourceLocation: sourceLocation)
        // a closure again, so the negation's value is named too
        let others = try await store.fetch(FixPerson.self) { !filter($0) }
        #expect(others.map(\.name) == everyone.filter { swift($0) == false }.map(\.name), "negated", sourceLocation: sourceLocation)
        return found.map(\.name)
    }

    static func sql(_ filter: (Projection<FixPerson, FixPerson>) -> SwiftStorage.Filter<FixPerson>) throws -> (from: String, where: String, bindings: Array<SQLiteValue>) {
        let compiled = try FilterCompiler.compile(SwiftStorage.Filter(filter), schema: try Schema(FixPerson.self))
        return (try compiled.from.sql(), try compiled.condition.sql(), compiled.bindings)
    }

    static func error(_ filter: (Projection<FixPerson, FixPerson>) -> SwiftStorage.Filter<FixPerson>) throws -> StoreError? {
        let schema = try Schema(FixPerson.self)
        do {
            _ = try FilterCompiler.compile(SwiftStorage.Filter(filter), schema: schema)
            return nil
        } catch {
            return error
        }
    }
}
