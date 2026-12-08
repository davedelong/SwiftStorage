//
//  TypeConstructionTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import Testing
@testable import SwiftStorage

struct TypeConstructionTests {

    private struct Address: Equatable { var city: String; var zip: Int }

    @propertyWrapper
    private struct Clamped { var wrappedValue: Int }

    private struct User {
        let id: Int64
        var name: String = "anon"
        var email: String?
        var address: Address
        private var secret: Double
        @Clamped var score: Int

        func reveal() -> Double { secret }
    }

    private struct Box<Content> { var a: UInt8; var value: Content; var b: UInt8 }

    private final class Token { }
    private struct Holder { var token: Token; var number: Int }

    private func error(_ type: Any.Type, _ values: Dictionary<String, Any>) -> String? {
        do {
            _ = try construct(type, values: values)
            return nil
        } catch {
            #expect(error is ConstructionError)
            return "\(error)"
        }
    }

    @Test
    func constructsStructs() throws {
        let user = try #require(try construct(User.self, values: [
            "id": Int64(7), "name": "Dave", "email": "d@example.com", "address": Address(city: "SLC", zip: 84101),
            "secret": 3.14, "_score": Clamped(wrappedValue: 99),
        ]) as? User)
        #expect(user.id == 7)
        #expect(user.name == "Dave")
        #expect(user.email == "d@example.com")
        #expect(user.address == Address(city: "SLC", zip: 84101))
        #expect(user.reveal() == 3.14)
        #expect(user.score == 99)
    }

    @Test
    func constructsGenericStructs() throws {
        let box = try #require(try construct(Box<String>.self, values: ["a": UInt8(1), "value": "generic", "b": UInt8(2)]) as? Box<String>)
        #expect(box.a == 1)
        #expect(box.value == "generic")
        #expect(box.b == 2)
    }

    @Test
    func valuesMustFitTheirFields() {
        #expect(error(Address.self, ["city": "SLC", "zip": "84101"]) == "zip: expected Int, got String")
        #expect(error(Address.self, ["city": "SLC"]) == "missing value for zip")
        #expect(error(Address.self, ["city": "SLC", "zip": 1, "b": 2, "a": 1]) == #"no stored fields named ["a", "b"]"#)
    }

    @Test
    func onlyStructsCanBeConstructed() {
        #expect(error(Token.self, [:]) == "Token is not a struct")
        #expect(error(FilterMood.self, [:]) == "FilterMood is not a struct")
    }

    @Test
    func onlyTypesWithFieldsHaveStoredFields() throws {
        #expect(try storedFields(of: Address.self).map(\.name) == ["city", "zip"])
        #expect { try storedFields(of: Token.self) } throws: { "\($0)" == "Token has no reflection metadata" }
    }

    @Test
    func failingLeaksNothing() {
        weak var leaked: Token?
        do {
            let token = Token()
            leaked = token
            #expect(error(Holder.self, ["token": token]) == "missing value for number")
            #expect(leaked != nil)
        }
        #expect(leaked == nil)
    }
}
