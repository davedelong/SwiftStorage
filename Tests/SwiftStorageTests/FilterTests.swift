//
//  FilterTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/2/26.
//

import Foundation
import Testing
import SQLiteSyntax
@testable import SwiftStorage

// Declared at file scope so their table names are stable (see RelationshipTableTests).

enum FilterMood: String {
    case happy, grumpy, calm
}

struct FilterPerson: Identifiable, Equatable {
    let id: Int
    let name: String
    let nickname: String?
    let age: Int
    let luckyNumber: Int
    let height: Double
    let isAdmin: Bool
    let mood: FilterMood
    let born: Date
    let score: Int?

    var initials: String { String(name.prefix(1)) }
}

struct FilterPrimitives: Equatable {
    let int8: Int8
    let uint64: UInt64
    let float: Float
    let decimal: Decimal
    let character: Character
    let uuid: UUID
    let url: URL
    let data: Data
}

struct FilterEveryType {
    let bool: Bool
    let optionalBool: Bool?
    let int8: Int8
    let optionalInt8: Int8?
    let int16: Int16
    let optionalInt16: Int16?
    let int32: Int32
    let optionalInt32: Int32?
    let int64: Int64
    let optionalInt64: Int64?
    let int: Int
    let optionalInt: Int?
    let uint8: UInt8
    let optionalUInt8: UInt8?
    let uint16: UInt16
    let optionalUInt16: UInt16?
    let uint32: UInt32
    let optionalUInt32: UInt32?
    let uint64: UInt64
    let optionalUInt64: UInt64?
    let uint: UInt
    let optionalUInt: UInt?
    let float: Float
    let optionalFloat: Float?
    let double: Double
    let optionalDouble: Double?
    let date: Date
    let optionalDate: Date?
    let decimal: Decimal
    let optionalDecimal: Decimal?
    let character: Character
    let optionalCharacter: Character?
    let string: String
    let optionalString: String?
    let uuid: UUID
    let optionalUUID: UUID?
    let url: URL
    let optionalURL: URL?
    let data: Data
    let optionalData: Data?
    let mood: FilterMood
    let optionalMood: FilterMood?
}

enum FilterSuit: String, Identifiable {
    case hearts, spades

    var id: Self { self }
}

struct FilterCard {
    let suit: FilterSuit
    let trump: FilterSuit?
}

struct FilterTagged: Equatable {
    let title: String
    let tags: Array<String>
}

struct FilterPet: Equatable {
    let name: String
}

struct FilterOwner: Equatable {
    let name: String
    let pet: FilterPet
}

struct FilterMaybeOwner {
    let name: String
    let pet: FilterPet?
}

struct FilterBox<Content> {
    let content: Content
    let label: String
}

private let ada = FilterPerson(id: 1, name: "Ada", nickname: nil, age: 36, luckyNumber: 36, height: 1.65,
                               isAdmin: true, mood: .happy, born: Date(timeIntervalSince1970: -4_917_000_000), score: 90)
private let bob = FilterPerson(id: 2, name: "Bob", nickname: "Bobby", age: 17, luckyNumber: 7, height: 1.80,
                               isAdmin: false, mood: .grumpy, born: Date(timeIntervalSince1970: 1_200_000_000), score: nil)
private let cy = FilterPerson(id: 3, name: "cy", nickname: "Cyclone", age: 52, luckyNumber: 52, height: 1.72,
                              isAdmin: false, mood: .calm, born: Date(timeIntervalSince1970: 100_000_000), score: 40)
private let dee = FilterPerson(id: 4, name: "Dee Dee", nickname: nil, age: 17, luckyNumber: 4, height: 1.60,
                               isAdmin: true, mood: .happy, born: Date(timeIntervalSince1970: 1_200_000_000), score: nil)

struct FilterTests {

    private func people() async throws -> Store {
        let store = try Store(schema: try Schema(FilterPerson.self), location: .memory)
        // saved out of order: an integer id is the rowid, so results still come back in id order
        try await store.save(cy, ada, dee, bob)
        return store
    }

    private func names(_ store: Store, _ filter: (Projection<FilterPerson, FilterPerson>) -> SwiftStorage.Filter<FilterPerson>) async throws -> Array<String> {
        try await store.fetch(FilterPerson.self, where: filter).map(\.name)
    }

    private func sql(_ filter: (Projection<FilterPerson, FilterPerson>) -> SwiftStorage.Filter<FilterPerson>) throws -> (String, Array<SQLiteValue>) {
        let schema = try Schema(FilterPerson.self)
        let compiled = try FilterCompiler.compile(filter(Projection()), schema: schema)
        return (try compiled.condition.sql(), compiled.bindings)
    }

    // The public operators reject types with no stored form at compile time; these build the node directly
    // so the compiler's runtime checks for them stay covered.
    private func uncheckedEqual<T, V>(_ lhs: Projection<T, V>, _ rhs: V) -> SwiftStorage.Filter<T> {
        SwiftStorage.Filter(.compare(FilterOperand(lhs), .equal, FilterOperand(rhs)))
    }

    private func uncheckedEqual<T, V>(_ lhs: V, _ rhs: Projection<T, V>) -> SwiftStorage.Filter<T> {
        SwiftStorage.Filter(.compare(FilterOperand(lhs), .equal, FilterOperand(rhs)))
    }

    private func compileError<T>(_ type: T.Type, _ schema: SwiftStorage.Schema, _ filter: (Projection<T, T>) -> SwiftStorage.Filter<T>) -> StoreError? {
        do {
            _ = try FilterCompiler.compile(filter(Projection()), schema: schema)
            return nil
        } catch {
            return error
        }
    }

    // MARK: - Key paths

    @Test
    func reflectedKeyPathsEqualWrittenOnes() throws {
        let fields = try #require(TypeDescriptor.for(FilterPerson.self).fields)
        let byName = Dictionary(uniqueKeysWithValues: fields.map { ($0.name, $0.keyPath) })
        #expect(byName["age"] == \FilterPerson.age as AnyKeyPath)
        #expect(byName["nickname"] == \FilterPerson.nickname as AnyKeyPath)
        #expect(byName["mood"] == \FilterPerson.mood as AnyKeyPath)
        #expect(byName["age"] != \FilterPerson.luckyNumber as AnyKeyPath)
    }

    @Test
    func reflectedKeyPathsEqualWrittenOnesInGenericTypes() throws {
        let fields = try #require(TypeDescriptor.for(FilterBox<Int>.self).fields)
        let byName = Dictionary(uniqueKeysWithValues: fields.map { ($0.name, $0.keyPath) })
        #expect(byName["content"] == \FilterBox<Int>.content as AnyKeyPath)
        #expect(byName["label"] == \FilterBox<Int>.label as AnyKeyPath)
    }

    @Test
    func genericTypesCanBeFiltered() async throws {
        let store = try Store(schema: try Schema(FilterBox<Int>.self), location: .memory)
        try await store.save(FilterBox(content: 1, label: "one"), FilterBox(content: 2, label: "two"))
        let found = try await store.fetch(FilterBox<Int>.self) { $0.content > 1 }
        #expect(found.map(\.label) == ["two"])
    }

    // MARK: - Capturing

    @Test
    func everyPrimitiveTypeHasOperators() throws {
        let p = Projection<FilterEveryType, FilterEveryType>()
        var filters = Array<SwiftStorage.Filter<FilterEveryType>>()
        filters += [p.bool == true, p.bool != true, true == p.bool, p.bool == p.bool, p.bool != p.bool]
        filters += [p.optionalBool == true, p.optionalBool == nil, p.optionalBool != nil, nil == p.optionalBool, p.optionalBool == p.optionalBool]
        filters += [p.int8 == 1, p.int8 != 1, 1 == p.int8, p.int8 == p.int8, p.int8 != p.int8]
        filters += [p.optionalInt8 == 1, p.optionalInt8 == nil, p.optionalInt8 != nil, nil == p.optionalInt8, p.optionalInt8 == p.optionalInt8]
        filters += [p.int8 < 1, p.int8 <= 1, p.int8 > 1, p.int8 >= 1, 1 < p.int8, p.int8 < p.int8]
        filters += [p.int16 == 1, p.int16 != 1, 1 == p.int16, p.int16 == p.int16, p.int16 != p.int16]
        filters += [p.optionalInt16 == 1, p.optionalInt16 == nil, p.optionalInt16 != nil, nil == p.optionalInt16, p.optionalInt16 == p.optionalInt16]
        filters += [p.int16 < 1, p.int16 <= 1, p.int16 > 1, p.int16 >= 1, 1 < p.int16, p.int16 < p.int16]
        filters += [p.int32 == 1, p.int32 != 1, 1 == p.int32, p.int32 == p.int32, p.int32 != p.int32]
        filters += [p.optionalInt32 == 1, p.optionalInt32 == nil, p.optionalInt32 != nil, nil == p.optionalInt32, p.optionalInt32 == p.optionalInt32]
        filters += [p.int32 < 1, p.int32 <= 1, p.int32 > 1, p.int32 >= 1, 1 < p.int32, p.int32 < p.int32]
        filters += [p.int64 == 1, p.int64 != 1, 1 == p.int64, p.int64 == p.int64, p.int64 != p.int64]
        filters += [p.optionalInt64 == 1, p.optionalInt64 == nil, p.optionalInt64 != nil, nil == p.optionalInt64, p.optionalInt64 == p.optionalInt64]
        filters += [p.int64 < 1, p.int64 <= 1, p.int64 > 1, p.int64 >= 1, 1 < p.int64, p.int64 < p.int64]
        filters += [p.int == 1, p.int != 1, 1 == p.int, p.int == p.int, p.int != p.int]
        filters += [p.optionalInt == 1, p.optionalInt == nil, p.optionalInt != nil, nil == p.optionalInt, p.optionalInt == p.optionalInt]
        filters += [p.int < 1, p.int <= 1, p.int > 1, p.int >= 1, 1 < p.int, p.int < p.int]
        filters += [p.uint8 == 1, p.uint8 != 1, 1 == p.uint8, p.uint8 == p.uint8, p.uint8 != p.uint8]
        filters += [p.optionalUInt8 == 1, p.optionalUInt8 == nil, p.optionalUInt8 != nil, nil == p.optionalUInt8, p.optionalUInt8 == p.optionalUInt8]
        filters += [p.uint8 < 1, p.uint8 <= 1, p.uint8 > 1, p.uint8 >= 1, 1 < p.uint8, p.uint8 < p.uint8]
        filters += [p.uint16 == 1, p.uint16 != 1, 1 == p.uint16, p.uint16 == p.uint16, p.uint16 != p.uint16]
        filters += [p.optionalUInt16 == 1, p.optionalUInt16 == nil, p.optionalUInt16 != nil, nil == p.optionalUInt16, p.optionalUInt16 == p.optionalUInt16]
        filters += [p.uint16 < 1, p.uint16 <= 1, p.uint16 > 1, p.uint16 >= 1, 1 < p.uint16, p.uint16 < p.uint16]
        filters += [p.uint32 == 1, p.uint32 != 1, 1 == p.uint32, p.uint32 == p.uint32, p.uint32 != p.uint32]
        filters += [p.optionalUInt32 == 1, p.optionalUInt32 == nil, p.optionalUInt32 != nil, nil == p.optionalUInt32, p.optionalUInt32 == p.optionalUInt32]
        filters += [p.uint32 < 1, p.uint32 <= 1, p.uint32 > 1, p.uint32 >= 1, 1 < p.uint32, p.uint32 < p.uint32]
        filters += [p.uint64 == 1, p.uint64 != 1, 1 == p.uint64, p.uint64 == p.uint64, p.uint64 != p.uint64]
        filters += [p.optionalUInt64 == 1, p.optionalUInt64 == nil, p.optionalUInt64 != nil, nil == p.optionalUInt64, p.optionalUInt64 == p.optionalUInt64]
        filters += [p.uint64 < 1, p.uint64 <= 1, p.uint64 > 1, p.uint64 >= 1, 1 < p.uint64, p.uint64 < p.uint64]
        filters += [p.uint == 1, p.uint != 1, 1 == p.uint, p.uint == p.uint, p.uint != p.uint]
        filters += [p.optionalUInt == 1, p.optionalUInt == nil, p.optionalUInt != nil, nil == p.optionalUInt, p.optionalUInt == p.optionalUInt]
        filters += [p.uint < 1, p.uint <= 1, p.uint > 1, p.uint >= 1, 1 < p.uint, p.uint < p.uint]
        filters += [p.float == 1, p.float != 1, 1 == p.float, p.float == p.float, p.float != p.float]
        filters += [p.optionalFloat == 1, p.optionalFloat == nil, p.optionalFloat != nil, nil == p.optionalFloat, p.optionalFloat == p.optionalFloat]
        filters += [p.float < 1, p.float <= 1, p.float > 1, p.float >= 1, 1 < p.float, p.float < p.float]
        filters += [p.double == 1, p.double != 1, 1 == p.double, p.double == p.double, p.double != p.double]
        filters += [p.optionalDouble == 1, p.optionalDouble == nil, p.optionalDouble != nil, nil == p.optionalDouble, p.optionalDouble == p.optionalDouble]
        filters += [p.double < 1, p.double <= 1, p.double > 1, p.double >= 1, 1 < p.double, p.double < p.double]
        filters += [p.date == Date(timeIntervalSince1970: 1), p.date != Date(timeIntervalSince1970: 1), Date(timeIntervalSince1970: 1) == p.date, p.date == p.date, p.date != p.date]
        filters += [p.optionalDate == Date(timeIntervalSince1970: 1), p.optionalDate == nil, p.optionalDate != nil, nil == p.optionalDate, p.optionalDate == p.optionalDate]
        filters += [p.date < Date(timeIntervalSince1970: 1), p.date <= Date(timeIntervalSince1970: 1), p.date > Date(timeIntervalSince1970: 1), p.date >= Date(timeIntervalSince1970: 1), Date(timeIntervalSince1970: 1) < p.date, p.date < p.date]
        filters += [p.decimal == 1, p.decimal != 1, 1 == p.decimal, p.decimal == p.decimal, p.decimal != p.decimal]
        filters += [p.optionalDecimal == 1, p.optionalDecimal == nil, p.optionalDecimal != nil, nil == p.optionalDecimal, p.optionalDecimal == p.optionalDecimal]
        filters += [p.decimal < 1, p.decimal <= 1, p.decimal > 1, p.decimal >= 1, 1 < p.decimal, p.decimal < p.decimal]
        filters += [p.character == "c", p.character != "c", "c" == p.character, p.character == p.character, p.character != p.character]
        filters += [p.optionalCharacter == "c", p.optionalCharacter == nil, p.optionalCharacter != nil, nil == p.optionalCharacter, p.optionalCharacter == p.optionalCharacter]
        filters += [p.character < "c", p.character <= "c", p.character > "c", p.character >= "c", "c" < p.character, p.character < p.character]
        filters += [p.string == "s", p.string != "s", "s" == p.string, p.string == p.string, p.string != p.string]
        filters += [p.optionalString == "s", p.optionalString == nil, p.optionalString != nil, nil == p.optionalString, p.optionalString == p.optionalString]
        filters += [p.string < "s", p.string <= "s", p.string > "s", p.string >= "s", "s" < p.string, p.string < p.string]
        filters += [p.uuid == UUID(), p.uuid != UUID(), UUID() == p.uuid, p.uuid == p.uuid, p.uuid != p.uuid]
        filters += [p.optionalUUID == UUID(), p.optionalUUID == nil, p.optionalUUID != nil, nil == p.optionalUUID, p.optionalUUID == p.optionalUUID]
        filters += [p.uuid < UUID(), p.uuid <= UUID(), p.uuid > UUID(), p.uuid >= UUID(), UUID() < p.uuid, p.uuid < p.uuid]
        filters += [p.url == URL(string: "https://a.com")!, p.url != URL(string: "https://a.com")!, URL(string: "https://a.com")! == p.url, p.url == p.url, p.url != p.url]
        filters += [p.optionalURL == URL(string: "https://a.com")!, p.optionalURL == nil, p.optionalURL != nil, nil == p.optionalURL, p.optionalURL == p.optionalURL]
        filters += [p.data == Data([1]), p.data != Data([1]), Data([1]) == p.data, p.data == p.data, p.data != p.data]
        filters += [p.optionalData == Data([1]), p.optionalData == nil, p.optionalData != nil, nil == p.optionalData, p.optionalData == p.optionalData]
        filters += [p.mood == .happy, p.mood != .calm, FilterMood.happy == p.mood, p.mood == p.mood]
        filters += [p.optionalMood == .happy, p.optionalMood == nil, p.optionalMood != nil, p.optionalMood == p.optionalMood]

        // every one compiles against the schema, so each operand resolves to a column or a storable value
        let schema = try Schema(FilterEveryType.self)
        for filter in filters {
            _ = try FilterCompiler.compile(filter, schema: schema)
        }
        #expect(filters.count == 310)
    }

    @Test
    func everyStorableTypeHasMembership() throws {
        let p = Projection<FilterEveryType, FilterEveryType>()
        var filters = Array<SwiftStorage.Filter<FilterEveryType>>()
        filters += [[true].contains(p.bool), [true].contains(p.optionalBool), ([true, nil] as Array<Bool?>).contains(p.optionalBool)]
        filters += [[1].contains(p.int8), [1].contains(p.optionalInt8), ([1, nil] as Array<Int8?>).contains(p.optionalInt8)]
        filters += [[1].contains(p.int16), [1].contains(p.optionalInt16), ([1, nil] as Array<Int16?>).contains(p.optionalInt16)]
        filters += [[1].contains(p.int32), [1].contains(p.optionalInt32), ([1, nil] as Array<Int32?>).contains(p.optionalInt32)]
        filters += [[1].contains(p.int64), [1].contains(p.optionalInt64), ([1, nil] as Array<Int64?>).contains(p.optionalInt64)]
        filters += [[1].contains(p.int), [1].contains(p.optionalInt), ([1, nil] as Array<Int?>).contains(p.optionalInt)]
        filters += [[1].contains(p.uint8), [1].contains(p.optionalUInt8), ([1, nil] as Array<UInt8?>).contains(p.optionalUInt8)]
        filters += [[1].contains(p.uint16), [1].contains(p.optionalUInt16), ([1, nil] as Array<UInt16?>).contains(p.optionalUInt16)]
        filters += [[1].contains(p.uint32), [1].contains(p.optionalUInt32), ([1, nil] as Array<UInt32?>).contains(p.optionalUInt32)]
        filters += [[1].contains(p.uint64), [1].contains(p.optionalUInt64), ([1, nil] as Array<UInt64?>).contains(p.optionalUInt64)]
        filters += [[1].contains(p.uint), [1].contains(p.optionalUInt), ([1, nil] as Array<UInt?>).contains(p.optionalUInt)]
        filters += [[1].contains(p.float), [1].contains(p.optionalFloat), ([1, nil] as Array<Float?>).contains(p.optionalFloat)]
        filters += [[1].contains(p.double), [1].contains(p.optionalDouble), ([1, nil] as Array<Double?>).contains(p.optionalDouble)]
        filters += [[Date(timeIntervalSince1970: 1)].contains(p.date), [Date(timeIntervalSince1970: 1)].contains(p.optionalDate), ([Date(timeIntervalSince1970: 1), nil] as Array<Date?>).contains(p.optionalDate)]
        filters += [[1].contains(p.decimal), [1].contains(p.optionalDecimal), ([1, nil] as Array<Decimal?>).contains(p.optionalDecimal)]
        filters += [["c"].contains(p.character), ["c"].contains(p.optionalCharacter), (["c", nil] as Array<Character?>).contains(p.optionalCharacter)]
        filters += [["s"].contains(p.string), ["s"].contains(p.optionalString), (["s", nil] as Array<String?>).contains(p.optionalString)]
        filters += [[UUID()].contains(p.uuid), [UUID()].contains(p.optionalUUID), ([UUID(), nil] as Array<UUID?>).contains(p.optionalUUID)]
        filters += [[URL(string: "https://example.com")!].contains(p.url), [URL(string: "https://example.com")!].contains(p.optionalURL), ([URL(string: "https://example.com")!, nil] as Array<URL?>).contains(p.optionalURL)]
        filters += [[Data([1])].contains(p.data), [Data([1])].contains(p.optionalData), ([Data([1]), nil] as Array<Data?>).contains(p.optionalData)]
        filters += [[FilterMood.calm].contains(p.mood), [FilterMood.calm].contains(p.optionalMood), ([FilterMood.calm, nil] as Array<FilterMood?>).contains(p.optionalMood)]

        let schema = try Schema(FilterEveryType.self)
        for filter in filters {
            _ = try FilterCompiler.compile(filter, schema: schema)
            guard case .member(_, let values) = filter.node else { Issue.record("expected IN"); continue }
            for case .unsupported(let type) in values { Issue.record("can't store \(type)") }
        }
        #expect(filters.count == 63)
    }

    // enums that are their own ids fit both the enum overloads and the relationship fallback
    @Test
    func identifiableEnumsHaveMembership() throws {
        let p = Projection<FilterCard, FilterCard>()
        let filters = [[FilterSuit.hearts].contains(p.suit), [.hearts].contains(p.suit), [.hearts].contains(p.trump),
                       ([nil, .hearts] as Array<FilterSuit?>).contains(p.trump)]
        for filter in filters {
            let compiled = try FilterCompiler.compile(filter, schema: try Schema(FilterCard.self))
            #expect(compiled.bindings == [.text("hearts")])
        }
    }

    @Test
    func membershipCombinesWithOtherFilters() async throws {
        let store = try await people()
        #expect(try await names(store) { [17, 52].contains($0.age) && !["cy"].contains($0.name) && [.happy, .grumpy].contains($0.mood) || ["Cyclone"].contains($0.nickname) }
                == names(store) { ($0.age == 17 || $0.age == 52) && $0.name != "cy" && ($0.mood == .happy || $0.mood == .grumpy) || $0.nickname == "Cyclone" })
        #expect(try await names(store) { (17 ... 20).contains($0.age) } == names(store) { $0.age >= 17 && $0.age <= 20 })
    }

    @Test
    func memberLookupRecordsTheKeyPath() {
        let projection = Projection<FilterPerson, FilterPerson>().age
        #expect(projection.path == [\FilterPerson.age])
    }

    @Test
    func andFlattens() {
        let p = Projection<FilterPerson, FilterPerson>()
        let filter = p.age > 1 && p.age < 9 && p.isAdmin == true
        guard case .and(let nodes) = filter.node else { Issue.record("expected AND"); return }
        #expect(nodes.count == 3)
    }

    @Test
    func orFlattens() {
        let p = Projection<FilterPerson, FilterPerson>()
        let filter = p.age > 1 || p.age < 9 || p.isAdmin == true
        guard case .or(let nodes) = filter.node else { Issue.record("expected OR"); return }
        #expect(nodes.count == 3)
    }

    @Test
    func mixedAndOrNests() {
        let p = Projection<FilterPerson, FilterPerson>()
        let filter = (p.age > 1 || p.age < 9) && p.isAdmin == true
        guard case .and(let nodes) = filter.node else { Issue.record("expected AND"); return }
        #expect(nodes.count == 2)
        guard case .or(let inner) = nodes[0] else { Issue.record("expected OR"); return }
        #expect(inner.count == 2)
    }

    @Test
    func valuesAreEncodedWhenCaptured() {
        func value(_ filter: SwiftStorage.Filter<FilterPerson>) -> SQLiteValue? {
            guard case .compare(_, _, .value(let v)) = filter.node else { return nil }
            return v
        }
        let base = Projection<FilterPerson, FilterPerson>()
        #expect(value(base.mood == .grumpy) == .text("grumpy"))
        #expect(value(base.isAdmin == true) == .integer(1))
        #expect(value(base.nickname == nil) == .null)
        #expect(value(base.born == Date(timeIntervalSince1970: 5)) == .real(5))
        #expect(value(base.height > 1.5) == .real(1.5))
    }

    @Test
    func valuesWithNoStoredFormAreMarkedUnsupported() {
        // a collection has no stored form to compare against, so neither does a value holding one
        let operand = FilterOperand(FilterTagged(title: "a", tags: ["x"]))
        guard case .unsupported(let type) = operand else { Issue.record("expected unsupported"); return }
        #expect(type == TypeDescriptor.for(FilterTagged.self))
    }

    @Test
    func storedValuesAreCapturedAsRecords() {
        let filter = Projection<FilterOwner, FilterOwner>().pet == FilterPet(name: "Rex")
        guard case .compare(.path, .equal, .record(let type, .fields(let fields))) = filter.node else { Issue.record("got \(filter.node)"); return }
        #expect(type == TypeDescriptor.for(FilterPet.self))
        #expect(fields.map(\.0) == ["name"])
    }

    // MARK: - Generated SQL

    @Test
    func equalityUsesIs() throws {
        let (sql, bindings) = try sql { $0.age == 17 }
        #expect(sql == "Q_FilterPerson.age IS ?1")
        #expect(bindings == [.integer(17)])
    }

    @Test
    func inequalityUsesIsNot() throws {
        let (sql, bindings) = try sql { $0.nickname != nil }
        #expect(sql == "Q_FilterPerson.nickname IS NOT ?1")
        #expect(bindings == [.null])
    }

    @Test
    func orderingUsesPlainOperators() throws {
        #expect(try sql { $0.age < 1 }.0 == "Q_FilterPerson.age < ?1")
        #expect(try sql { $0.age <= 1 }.0 == "Q_FilterPerson.age <= ?1")
        #expect(try sql { $0.age > 1 }.0 == "Q_FilterPerson.age > ?1")
        #expect(try sql { $0.age >= 1 }.0 == "Q_FilterPerson.age >= ?1")
        #expect(try sql { 1 < $0.age }.0 == "?1 < Q_FilterPerson.age")
    }

    @Test
    func columnsCompareToColumns() throws {
        let (sql, bindings) = try sql { $0.age == $0.luckyNumber }
        #expect(sql == "Q_FilterPerson.age IS Q_FilterPerson.luckyNumber")
        #expect(bindings.isEmpty)
    }

    @Test
    func parametersAreNumberedInOrder() throws {
        let (sql, bindings) = try sql { $0.age > 1 && ($0.name == "x" || $0.height < 2.5) }
        #expect(sql == "Q_FilterPerson.age > ?1 AND ( Q_FilterPerson.name IS ?2 OR Q_FilterPerson.height < ?3 )")
        #expect(bindings == [.integer(1), .text("x"), .real(2.5)])
    }

    @Test
    func stringMatchingUsesExactFunctions() throws {
        let (contains, b1) = try sql { $0.name.contains("%") }
        #expect(contains == "instr ( Q_FilterPerson.name , ?1 ) > 0")
        #expect(b1 == [.text("%")])

        // the prefix is bound once and referred to twice
        let (prefix, b2) = try sql { $0.name.hasPrefix("A") }
        #expect(prefix == "substr ( Q_FilterPerson.name , 1 , length ( ?1 ) ) == ?1")
        #expect(b2 == [.text("A")])

        let (suffix, b3) = try sql { $0.name.hasSuffix("a") }
        #expect(suffix == "substr ( Q_FilterPerson.name , length ( Q_FilterPerson.name ) - length ( ?1 ) + 1 ) == ?1")
        #expect(b3 == [.text("a")])
    }

    @Test
    func notWrapsItsOperand() throws {
        #expect(try sql { !($0.age == 1 || $0.age == 2) }.0 == "NOT ( Q_FilterPerson.age IS ?1 OR Q_FilterPerson.age IS ?2 )")
    }

    @Test
    func membershipUsesIn() throws {
        let (sql, bindings) = try sql { [1, 2].contains($0.age) }
        #expect(sql == "Q_FilterPerson.age IN ( ?1 , ?2 )")
        #expect(bindings == [.integer(1), .integer(2)])
    }

    @Test
    func emptyMembershipIsFalse() throws {
        let (sql, bindings) = try sql { Array<Int>().contains($0.age) }
        #expect(sql == "FALSE")
        #expect(bindings.isEmpty)
    }

    @Test
    func optionalMembershipExcludesNil() throws {
        #expect(try sql { ["a"].contains($0.nickname) }.0 == "Q_FilterPerson.nickname NOT NULL AND Q_FilterPerson.nickname IN ( ?1 )")
    }

    @Test
    func membershipWithNilChecksForNull() throws {
        let (sql, bindings) = try sql { ([nil, "a"] as Array<String?>).contains($0.nickname) }
        #expect(sql == "Q_FilterPerson.nickname ISNULL OR Q_FilterPerson.nickname IN ( ?1 )")
        #expect(bindings == [.text("a")])
    }

    @Test
    func constantsAreInlined() throws {
        func constant(_ value: SQLiteValue) throws -> (String, Array<SQLiteValue>) {
            let compiled = try FilterCompiler.compile(SwiftStorage.Filter<FilterPerson>(.constant(value)), schema: try Schema(FilterPerson.self))
            return (try compiled.condition.sql(), compiled.bindings)
        }
        #expect(try constant(.integer(1)) == ("1", []))
        #expect(try constant(.null) == ("NULL", []))
        #expect(try constant(.text("x")).0 == "'x'")
        #expect(try constant(.text("x")).1.isEmpty)
        #expect(try constant(.real(0.5)).1.isEmpty)
        #expect(try constant(.blob(Data([1]))).1.isEmpty)
    }

    @Test
    func constantsCombineWithOtherConditions() throws {
        let p = Projection<FilterPerson, FilterPerson>()
        let filter = SwiftStorage.Filter<FilterPerson>(.constant(.integer(1))) && p.age == 17
        let compiled = try FilterCompiler.compile(filter, schema: try Schema(FilterPerson.self))
        #expect(try compiled.condition.sql() == "1 AND Q_FilterPerson.age IS ?1")
        #expect(compiled.bindings == [.integer(17)])
    }

    @Test
    func constantsFilterLikeSQLiteTruthiness() async throws {
        let store = try await people()
        func fetch(_ value: SQLiteValue) async throws -> Array<String> {
            try await store.fetch(FilterPerson.self, matching: SwiftStorage.Filter(.constant(value))).map(\.name)
        }
        #expect(try await fetch(.integer(1)) == ["Ada", "Bob", "cy", "Dee Dee"])
        #expect(try await fetch(.integer(0)) == [])
        #expect(try await fetch(.real(0.5)) == ["Ada", "Bob", "cy", "Dee Dee"])
        #expect(try await fetch(.null) == [])
    }

    // MARK: - Equality

    @Test
    func equalTo() async throws {
        let store = try await people()
        #expect(try await names(store) { $0.age == 17 } == ["Bob", "Dee Dee"])
        #expect(try await names(store) { 17 == $0.age } == ["Bob", "Dee Dee"])
        #expect(try await names(store) { $0.name == "cy" } == ["cy"])
        #expect(try await names(store) { $0.name == "CY" } == [])
    }

    @Test
    func notEqualTo() async throws {
        let store = try await people()
        #expect(try await names(store) { $0.age != 17 } == ["Ada", "cy"])
        #expect(try await names(store) { 17 != $0.age } == ["Ada", "cy"])
    }

    @Test
    func booleans() async throws {
        let store = try await people()
        #expect(try await names(store) { $0.isAdmin == true } == ["Ada", "Dee Dee"])
        #expect(try await names(store) { $0.isAdmin == false } == ["Bob", "cy"])
        #expect(try await names(store) { $0.isAdmin != true } == ["Bob", "cy"])
    }

    @Test
    func rawRepresentableEnums() async throws {
        let store = try await people()
        #expect(try await names(store) { $0.mood == .happy } == ["Ada", "Dee Dee"])
        #expect(try await names(store) { $0.mood != .happy } == ["Bob", "cy"])
    }

    @Test
    func columnToColumn() async throws {
        let store = try await people()
        #expect(try await names(store) { $0.age == $0.luckyNumber } == ["Ada", "cy"])
        #expect(try await names(store) { $0.luckyNumber < $0.age } == ["Bob", "Dee Dee"])
    }

    // MARK: - Optionals (Swift semantics)

    @Test
    func optionalEqualsNil() async throws {
        let store = try await people()
        #expect(try await names(store) { $0.nickname == nil } == ["Ada", "Dee Dee"])
        #expect(try await names(store) { $0.nickname != nil } == ["Bob", "cy"])
    }

    @Test
    func optionalEqualsValue() async throws {
        let store = try await people()
        #expect(try await names(store) { $0.nickname == "Bobby" } == ["Bob"])
        #expect(try await names(store) { $0.score == 40 } == ["cy"])
    }

    @Test
    func optionalNotEqualToValueKeepsNils() async throws {
        // Swift: nil != "Bobby" is true; plain SQL would drop those rows
        let store = try await people()
        #expect(try await names(store) { $0.nickname != "Bobby" } == ["Ada", "cy", "Dee Dee"])
        #expect(try await names(store) { $0.score != 40 } == ["Ada", "Bob", "Dee Dee"])
    }

    @Test
    func nilColumnsEqualEachOther() async throws {
        let store = try await people()
        #expect(try await names(store) { $0.score == $0.score } == ["Ada", "Bob", "cy", "Dee Dee"])
    }

    @Test
    func negatedOptionalComparisonsKeepNils() async throws {
        let store = try await people()
        #expect(try await names(store) { !($0.nickname == "Bobby") } == ["Ada", "cy", "Dee Dee"])
        #expect(try await names(store) { !($0.nickname != nil) } == ["Ada", "Dee Dee"])
    }

    // MARK: - Ordering

    @Test
    func integerOrdering() async throws {
        let store = try await people()
        #expect(try await names(store) { $0.age < 36 } == ["Bob", "Dee Dee"])
        #expect(try await names(store) { $0.age <= 36 } == ["Ada", "Bob", "Dee Dee"])
        #expect(try await names(store) { $0.age > 36 } == ["cy"])
        #expect(try await names(store) { $0.age >= 36 } == ["Ada", "cy"])
        #expect(try await names(store) { 18 > $0.age } == ["Bob", "Dee Dee"])
    }

    @Test
    func doubleOrdering() async throws {
        let store = try await people()
        #expect(try await names(store) { $0.height > 1.7 } == ["Bob", "cy"])
    }

    @Test
    func dateRanges() async throws {
        let store = try await people()
        let y2k = Date(timeIntervalSince1970: 946_684_800)
        #expect(try await names(store) { $0.born >= y2k } == ["Bob", "Dee Dee"])
        #expect(try await names(store) { $0.born < y2k && $0.born > Date(timeIntervalSince1970: 0) } == ["cy"])
    }

    @Test
    func stringOrderingIsBinaryLikeSwift() async throws {
        let store = try await people()
        // "cy" sorts after "C" in Swift too: lowercase letters come after uppercase ones
        #expect(try await names(store) { $0.name < "C" } == ["Ada", "Bob"])
        #expect(("cy" < "C") == false)
    }

    // MARK: - String matching (case-sensitive, like Swift)

    @Test
    func contains() async throws {
        let store = try await people()
        #expect(try await names(store) { $0.name.contains("e") } == ["Dee Dee"])
        #expect(try await names(store) { $0.name.contains("a") } == ["Ada"])
        #expect(try await names(store) { $0.name.contains("A") } == ["Ada"])
        #expect(try await names(store) { $0.name.contains("") } == ["Ada", "Bob", "cy", "Dee Dee"])
    }

    @Test
    func containsTreatsWildcardsLiterally() async throws {
        let store = try await people()
        #expect(try await names(store) { $0.name.contains("%") } == [])
        #expect(try await names(store) { $0.name.contains("_") } == [])
        #expect(try await names(store) { $0.name.contains("e D") } == ["Dee Dee"])
    }

    @Test
    func hasPrefix() async throws {
        let store = try await people()
        #expect(try await names(store) { $0.name.hasPrefix("D") } == ["Dee Dee"])
        #expect(try await names(store) { $0.name.hasPrefix("d") } == [])
        #expect(try await names(store) { $0.name.hasPrefix("Dee Dee!") } == [])
        #expect(try await names(store) { $0.name.hasPrefix("") } == ["Ada", "Bob", "cy", "Dee Dee"])
    }

    @Test
    func hasSuffix() async throws {
        let store = try await people()
        #expect(try await names(store) { $0.name.hasSuffix("ee") } == ["Dee Dee"])
        #expect(try await names(store) { $0.name.hasSuffix("EE") } == [])
        #expect(try await names(store) { $0.name.hasSuffix("xDee Dee") } == [])
        #expect(try await names(store) { $0.name.hasSuffix("") } == ["Ada", "Bob", "cy", "Dee Dee"])
    }

    @Test
    func nonASCIIMatching() async throws {
        let store = try Store(schema: try Schema(FilterPet.self), location: .memory)
        try await store.save(FilterPet(name: "Zoë"), FilterPet(name: "Rex"))
        #expect(try await store.fetch(FilterPet.self) { $0.name.hasSuffix("ë") }.map(\.name) == ["Zoë"])
        #expect(try await store.fetch(FilterPet.self) { $0.name.hasPrefix("Zo") }.map(\.name) == ["Zoë"])
        #expect(try await store.fetch(FilterPet.self) { $0.name.contains("oë") }.map(\.name) == ["Zoë"])
    }

    // MARK: - Combining

    @Test
    func andOrNot() async throws {
        let store = try await people()
        #expect(try await names(store) { $0.age == 17 && $0.isAdmin == true } == ["Dee Dee"])
        #expect(try await names(store) { $0.age == 52 || $0.isAdmin == true } == ["Ada", "cy", "Dee Dee"])
        #expect(try await names(store) { !($0.age == 17) } == ["Ada", "cy"])
        #expect(try await names(store) { ($0.age < 18 || $0.isAdmin == true) && $0.mood == .happy } == ["Ada", "Dee Dee"])
        #expect(try await names(store) { !($0.age < 18 && $0.isAdmin == false) } == ["Ada", "cy", "Dee Dee"])
    }

    // MARK: - Bool properties

    @Test
    func aBoolPropertyIsTrue() throws {
        let filter = SwiftStorage.Filter(Projection<FilterPerson, FilterPerson>().isAdmin)
        guard case .compare(.path, .equal, .value(.integer(1))) = filter.node else { Issue.record("got \(filter.node)"); return }
        let (sql, bindings) = try sql { SwiftStorage.Filter($0.isAdmin) }
        #expect(sql == "Q_FilterPerson.isAdmin IS ?1")
        #expect(bindings == [.integer(1)])
    }

    @Test
    func aNegatedBoolPropertyIsFalse() throws {
        let (sql, bindings) = try sql { !$0.isAdmin }
        #expect(sql == "Q_FilterPerson.isAdmin IS ?1")
        #expect(bindings == [.integer(0)])
    }

    @Test
    func boolPropertiesCombineWithFilters() {
        let p = Projection<FilterPerson, FilterPerson>()
        #expect(shape((p.isAdmin && p.age > 1).node) == "and(cmp, cmp)")
        #expect(shape((p.age > 1 && p.isAdmin).node) == "and(cmp, cmp)")
        #expect(shape((p.isAdmin && p.isAdmin).node) == "and(cmp, cmp)")
        #expect(shape((p.isAdmin || p.age > 1).node) == "or(cmp, cmp)")
        #expect(shape((p.age > 1 || p.isAdmin).node) == "or(cmp, cmp)")
        #expect(shape((p.isAdmin || p.isAdmin).node) == "or(cmp, cmp)")
        #expect(shape((p.isAdmin && p.age > 1 || !p.isAdmin).node) == "or(and(cmp, cmp), cmp)")
    }

    @Test
    func fetchingByABoolProperty() async throws {
        let store = try await people()
        #expect(try await store.fetch(FilterPerson.self) { $0.isAdmin }.map(\.name) == ["Ada", "Dee Dee"])
        #expect(try await names(store) { !$0.isAdmin } == ["Bob", "cy"])
        #expect(try await names(store) { $0.isAdmin && $0.age > 20 } == ["Ada"])
        #expect(try await names(store) { $0.age > 50 || $0.isAdmin } == ["Ada", "cy", "Dee Dee"])
        #expect(try await names(store) { !($0.isAdmin && $0.age > 20) } == ["Bob", "cy", "Dee Dee"])
        #expect(try await names(store) { $0.isAdmin || !$0.isAdmin } == ["Ada", "Bob", "cy", "Dee Dee"])
    }

    @Test
    func boolPropertiesFillFilterArrays() {
        let p = Projection<FilterPerson, FilterPerson>()
        #expect(shape(PersonFilter(and: [p.isAdmin, p.age > 1]).node) == "and(cmp, cmp)")
        #expect(shape(PersonFilter(and: [p.age > 1, p.isAdmin]).node) == "and(cmp, cmp)")
        #expect(shape(PersonFilter(and: [p.isAdmin, p.isAdmin]).node) == "and(cmp, cmp)")
        #expect(shape(PersonFilter(and: [p.isAdmin]).node) == "and(cmp)")
        #expect(shape(PersonFilter(or: [p.isAdmin, p.age > 1]).node) == "or(cmp, cmp)")
        #expect(shape(PersonFilter(or: [p.age > 1, p.isAdmin]).node) == "or(cmp, cmp)")
        #expect(shape(PersonFilter(or: [p.isAdmin, p.isAdmin]).node) == "or(cmp, cmp)")
        #expect(shape(PersonFilter(or: [p.isAdmin]).node) == "or(cmp)")
        #expect(shape(PersonFilter(and: [PersonFilter(or: [p.isAdmin, p.age < 18]), !p.isAdmin]).node) == "and(or(cmp, cmp), cmp)")
        #expect(shape(PersonFilter(or: [p.isAdmin && p.age > 1, PersonFilter(and: [p.isAdmin, p.mood == .happy])]).node) == "or(and(cmp, cmp), and(cmp, cmp))")
    }

    @Test
    func boolPropertiesInArraysAreTrueComparisons() throws {
        let (sql, bindings) = try sql { PersonFilter(and: [$0.isAdmin, $0.age > 20]) }
        #expect(sql == "Q_FilterPerson.isAdmin IS ?1 AND Q_FilterPerson.age > ?2")
        #expect(bindings == [.integer(1), .integer(20)])
    }

    @Test
    func boolPropertiesStayProjectionsOutsideAFilterArray() {
        // A Bool property only turns into a filter where one is needed; elsewhere it's still a projection.
        func isProjection<X>(_ value: X) -> Bool { X.self == Projection<FilterPerson, Bool>.self }
        let p = Projection<FilterPerson, FilterPerson>()
        let inferred = p.isAdmin
        #expect(isProjection(inferred))
        guard case .compare(.path, .equal, .value(.integer(0))) = (!p.isAdmin).node else { Issue.record("got \((!p.isAdmin).node)"); return }
    }

    @Test
    func fetchingByBoolPropertiesInFilterArrays() async throws {
        let store = try await people()
        #expect(try await names(store) { PersonFilter(and: [$0.isAdmin, $0.age > 20]) } == ["Ada"])
        #expect(try await names(store) { PersonFilter(or: [$0.isAdmin, $0.age > 50]) } == ["Ada", "cy", "Dee Dee"])
        #expect(try await names(store) { PersonFilter(and: [$0.isAdmin, $0.isAdmin]) } == ["Ada", "Dee Dee"])
        #expect(try await names(store) { PersonFilter(or: [!$0.isAdmin, $0.isAdmin]) } == ["Ada", "Bob", "cy", "Dee Dee"])
        #expect(try await names(store) { PersonFilter(and: [PersonFilter(or: [$0.isAdmin, $0.age < 18]), $0.mood == .happy]) } == ["Ada", "Dee Dee"])
        #expect(try await names(store) { PersonFilter(and: [$0.isAdmin, $0.age > 20]).negated() } == ["Bob", "cy", "Dee Dee"])
    }

    // MARK: - Membership

    @Test
    func sequenceContains() async throws {
        let store = try await people()
        #expect(try await names(store) { [17, 52].contains($0.age) } == ["Bob", "cy", "Dee Dee"])
        #expect(try await names(store) { Set([FilterMood.calm, .grumpy]).contains($0.mood) } == ["Bob", "cy"])
        #expect(try await names(store) { !["Ada", "cy"].contains($0.name) } == ["Bob", "Dee Dee"])
    }

    @Test
    func emptySequenceContainsNothing() async throws {
        let store = try await people()
        #expect(try await names(store) { Array<Int>().contains($0.age) } == [])
        #expect(try await names(store) { !Array<Int>().contains($0.age) } == ["Ada", "Bob", "cy", "Dee Dee"])
    }

    @Test
    func optionalMembership() async throws {
        let store = try await people()
        #expect(try await names(store) { ["Bobby", "Cyclone"].contains($0.nickname) } == ["Bob", "cy"])
        // Swift: !["Bobby"].contains(nil) is true, so nil rows match
        #expect(try await names(store) { !["Bobby"].contains($0.nickname) } == ["Ada", "cy", "Dee Dee"])
        #expect(try await names(store) { ([nil, "Bobby"] as Array<String?>).contains($0.nickname) } == ["Ada", "Bob", "Dee Dee"])
        #expect(try await names(store) { !([nil] as Array<String?>).contains($0.nickname) } == ["Bob", "cy"])
    }

    // MARK: - Every primitive

    @Test
    func everyPrimitiveTypeMatchesItsSavedValue() async throws {
        let uuid = UUID()
        let one = FilterPrimitives(int8: -8, uint64: .max, float: 1.5, decimal: Decimal(string: "3.14159265358979323846")!,
                                   character: "é", uuid: uuid, url: URL(string: "https://example.com/a?b=c")!, data: Data([0, 1, 2]))
        let two = FilterPrimitives(int8: 8, uint64: 1, float: 2.5, decimal: 1, character: "x", uuid: UUID(),
                                   url: URL(string: "https://example.com")!, data: Data())
        let store = try Store(schema: try Schema(FilterPrimitives.self), location: .memory)
        try await store.save(one, two)

        #expect(try await store.fetch(FilterPrimitives.self) { $0.int8 == -8 } == [one])
        #expect(try await store.fetch(FilterPrimitives.self) { $0.uint64 == .max } == [one])
        #expect(try await store.fetch(FilterPrimitives.self) { $0.float == 1.5 } == [one])
        #expect(try await store.fetch(FilterPrimitives.self) { $0.decimal == Decimal(string: "3.14159265358979323846")! } == [one])
        #expect(try await store.fetch(FilterPrimitives.self) { $0.character == "é" } == [one])
        #expect(try await store.fetch(FilterPrimitives.self) { $0.uuid == uuid } == [one])
        #expect(try await store.fetch(FilterPrimitives.self) { $0.url == URL(string: "https://example.com/a?b=c")! } == [one])
        #expect(try await store.fetch(FilterPrimitives.self) { $0.data == Data([0, 1, 2]) } == [one])
        #expect(try await store.fetch(FilterPrimitives.self) { $0.data == Data() } == [two])
    }

    @Test
    func orderingFollowsStoredFormNotSwift() async throws {
        // allowed for now: Decimal is stored as text and UInt64 by bit pattern, so they sort by that
        let store = try Store(schema: try Schema(FilterPrimitives.self), location: .memory)
        let ten = FilterPrimitives(int8: 0, uint64: .max, float: 0, decimal: 10, character: "a", uuid: UUID(),
                                   url: URL(string: "https://a.com")!, data: Data())
        try await store.save(ten)
        #expect(try await store.fetch(FilterPrimitives.self) { $0.decimal < 9 } == [ten])
        #expect(try await store.fetch(FilterPrimitives.self) { $0.uint64 < 1 } == [ten])
    }

    // MARK: - Fetching

    @Test
    func resultsComeBackInSaveOrder() async throws {
        let store = try Store(schema: try Schema(FilterPet.self), location: .memory)
        try await store.save(FilterPet(name: "c"), FilterPet(name: "a"), FilterPet(name: "b"))
        #expect(try await store.fetch(FilterPet.self) { $0.name != "x" }.map(\.name) == ["c", "a", "b"])
    }

    @Test
    func filteredValuesIncludeTheirRelationships() async throws {
        let store = try Store(schema: try Schema(FilterOwner.self), location: .memory)
        let owners = [FilterOwner(name: "Ann", pet: FilterPet(name: "Rex")), FilterOwner(name: "Ben", pet: FilterPet(name: "Tom"))]
        try await store.save(owners[0], owners[1])
        #expect(try await store.fetch(FilterOwner.self) { $0.name == "Ben" } == [owners[1]])
    }

    @Test
    func filteredValuesIncludeTheirCollections() async throws {
        let store = try Store(schema: try Schema(FilterTagged.self), location: .memory)
        let tagged = [FilterTagged(title: "a", tags: ["x", "y"]), FilterTagged(title: "b", tags: [])]
        try await store.save(tagged[0], tagged[1])
        #expect(try await store.fetch(FilterTagged.self) { $0.title == "a" } == [tagged[0]])
    }

    @Test
    func referencedTypesCanBeFilteredDirectly() async throws {
        let store = try Store(schema: try Schema(FilterOwner.self), location: .memory)
        try await store.save(FilterOwner(name: "Ann", pet: FilterPet(name: "Rex")))
        #expect(try await store.fetch(FilterPet.self) { $0.name == "Rex" } == [FilterPet(name: "Rex")])
    }

    @Test
    func noMatchesIsEmpty() async throws {
        let store = try await people()
        #expect(try await names(store) { $0.age > 100 } == [])
    }

    @Test
    func emptyTableIsEmpty() async throws {
        let store = try Store(schema: try Schema(FilterPerson.self), location: .memory)
        #expect(try await names(store) { $0.age > 0 } == [])
    }

    @Test
    func filterValuesCanBeBuiltAheadOfTime() async throws {
        let store = try await people()
        let teens: SwiftStorage.Filter<FilterPerson> = Projection<FilterPerson, FilterPerson>().age < 20
        #expect(try await store.fetch(FilterPerson.self, matching: teens).map(\.name) == ["Bob", "Dee Dee"])
    }

    @Test
    func largeMembershipLists() async throws {
        let store = try await people()
        let ages = Array(0 ..< 5_000)
        #expect(try await names(store) { ages.contains($0.age) } == ["Ada", "Bob", "cy", "Dee Dee"])
    }

    // MARK: - Filter conveniences

    private typealias PersonFilter = SwiftStorage.Filter<FilterPerson>

    /// The node's structure, ignoring operands: `and(cmp, or(cmp, cmp))`.
    private func shape(_ node: FilterNode) -> String {
        switch node {
            case .constant: return "const"
            case .compare: return "cmp"
            case .member: return "in"
            case .matches: return "regex"
            case .sql: return "sql"
            case .and(let nodes): return "and(" + nodes.map(shape).joined(separator: ", ") + ")"
            case .or(let nodes): return "or(" + nodes.map(shape).joined(separator: ", ") + ")"
            case .not(let inner): return "not(" + shape(inner) + ")"
            case .quantified(_, .any, let inner, _): return "any(" + shape(inner) + ")"
            case .quantified(_, .all, let inner, _): return "all(" + shape(inner) + ")"
        }
    }

    private func names(_ store: Store, _ filter: PersonFilter) async throws -> Array<String> {
        try await store.fetch(FilterPerson.self, matching: filter).map(\.name)
    }

    @Test
    func andInitializerRequiresEveryFilter() async throws {
        let p = Projection<FilterPerson, FilterPerson>()
        let filter = PersonFilter(and: [p.age == 17, p.isAdmin == true])
        #expect(shape(filter.node) == "and(cmp, cmp)")
        #expect(try await names(try await people(), filter) == ["Dee Dee"])
    }

    @Test
    func orInitializerRequiresAnyFilter() async throws {
        let p = Projection<FilterPerson, FilterPerson>()
        let filter = PersonFilter(or: [p.age == 52, p.isAdmin == true])
        #expect(shape(filter.node) == "or(cmp, cmp)")
        #expect(try await names(try await people(), filter) == ["Ada", "cy", "Dee Dee"])
    }

    @Test
    func emptyAndMatchesEverything() async throws {
        // like `allSatisfy` on an empty collection
        let filter = PersonFilter(and: [])
        #expect(try sql { _ in filter }.0 == "TRUE")
        #expect(try await names(try await people(), filter) == ["Ada", "Bob", "cy", "Dee Dee"])
    }

    @Test
    func emptyOrMatchesNothing() async throws {
        // like `contains(where:)` on an empty collection
        let filter = PersonFilter(or: [])
        #expect(try sql { _ in filter }.0 == "FALSE")
        #expect(try await names(try await people(), filter) == [])
    }

    @Test
    func singleFilterInitializersMatchThatFilter() async throws {
        let store = try await people()
        let p = Projection<FilterPerson, FilterPerson>()
        #expect(try await names(store, PersonFilter(and: [p.age == 17])) == ["Bob", "Dee Dee"])
        #expect(try await names(store, PersonFilter(or: [p.age == 17])) == ["Bob", "Dee Dee"])
    }

    @Test
    func initializersNest() async throws {
        let p = Projection<FilterPerson, FilterPerson>()
        let filter = PersonFilter(and: [PersonFilter(or: [p.age < 18, p.isAdmin == true]), p.mood == .happy])
        #expect(shape(filter.node) == "and(or(cmp, cmp), cmp)")
        #expect(try await names(try await people(), filter) == ["Ada", "Dee Dee"])
    }

    @Test
    func andAppendsToAnExistingAnd() async throws {
        let p = Projection<FilterPerson, FilterPerson>()
        var filter: PersonFilter = p.age < 40
        filter.and(p.isAdmin == true)
        #expect(shape(filter.node) == "and(cmp, cmp)")
        filter.and(p.mood == .happy)
        #expect(shape(filter.node) == "and(cmp, cmp, cmp)")
        #expect(try await names(try await people(), filter) == ["Ada", "Dee Dee"])
    }

    @Test
    func andWrapsAnOr() async throws {
        let p = Projection<FilterPerson, FilterPerson>()
        var filter = p.age == 52 || p.isAdmin == true
        filter.and(p.mood == .happy)
        #expect(shape(filter.node) == "and(or(cmp, cmp), cmp)")
        #expect(try await names(try await people(), filter) == ["Ada", "Dee Dee"])
    }

    @Test
    func andKeepsAnAndArgumentGrouped() async throws {
        let p = Projection<FilterPerson, FilterPerson>()
        var filter: PersonFilter = p.age == 17
        filter.and(p.isAdmin == true && p.mood == .happy)
        #expect(shape(filter.node) == "and(cmp, and(cmp, cmp))")
        #expect(try await names(try await people(), filter) == ["Dee Dee"])
    }

    @Test
    func orAppendsToAnExistingOr() async throws {
        let p = Projection<FilterPerson, FilterPerson>()
        var filter: PersonFilter = p.age == 52
        filter.or(p.name == "Bob")
        #expect(shape(filter.node) == "or(cmp, cmp)")
        filter.or(p.nickname == nil)
        #expect(shape(filter.node) == "or(cmp, cmp, cmp)")
        #expect(try await names(try await people(), filter) == ["Ada", "Bob", "cy", "Dee Dee"])
    }

    @Test
    func orWrapsAnAnd() async throws {
        let p = Projection<FilterPerson, FilterPerson>()
        var filter = p.age == 17 && p.isAdmin == true
        filter.or(p.name == "cy")
        #expect(shape(filter.node) == "or(and(cmp, cmp), cmp)")
        #expect(try await names(try await people(), filter) == ["cy", "Dee Dee"])
    }

    @Test
    func andAndOrBuildUpFromEmpty() async throws {
        let store = try await people()
        let p = Projection<FilterPerson, FilterPerson>()

        var all = PersonFilter(and: [])
        for name in ["Ada", "Bob"] { all.and(p.name != name) }
        #expect(shape(all.node) == "and(cmp, cmp)")
        #expect(try await names(store, all) == ["cy", "Dee Dee"])

        var any = PersonFilter(or: [])
        for name in ["Ada", "Bob"] { any.or(p.name == name) }
        #expect(shape(any.node) == "or(cmp, cmp)")
        #expect(try await names(store, any) == ["Ada", "Bob"])
    }

    @Test
    func negateToggles() async throws {
        let store = try await people()
        let p = Projection<FilterPerson, FilterPerson>()
        var filter: PersonFilter = p.age == 17

        filter.negate()
        #expect(shape(filter.node) == "not(cmp)")
        #expect(try await names(store, filter) == ["Ada", "cy"])

        filter.negate()
        #expect(shape(filter.node) == "cmp")
        #expect(try await names(store, filter) == ["Bob", "Dee Dee"])
    }

    @Test
    func negatedLeavesTheOriginalAlone() async throws {
        let store = try await people()
        let p = Projection<FilterPerson, FilterPerson>()
        let filter: PersonFilter = p.age == 17
        let negated = filter.negated()
        #expect(shape(filter.node) == "cmp")
        #expect(shape(negated.node) == "not(cmp)")
        #expect(shape(negated.negated().node) == "cmp")
        #expect(try await names(store, negated) == ["Ada", "cy"])
    }

    @Test
    func doubleNegationCancels() throws {
        let p = Projection<FilterPerson, FilterPerson>()
        let filter: PersonFilter = !(!(p.age == 17))
        #expect(shape(filter.node) == "cmp")
        #expect(try sql { _ in filter }.0 == "Q_FilterPerson.age IS ?1")
    }

    @Test
    func negatingAGroupWrapsTheWholeGroup() async throws {
        let p = Projection<FilterPerson, FilterPerson>()
        var filter = PersonFilter(or: [p.age == 17, p.name == "cy"])
        filter.negate()
        #expect(shape(filter.node) == "not(or(cmp, cmp))")
        #expect(try await names(try await people(), filter) == ["Ada"])
    }

    @Test
    func negatingAnOptionalComparisonKeepsNils() async throws {
        let p = Projection<FilterPerson, FilterPerson>()
        let filter = (p.nickname == "Bobby").negated()
        #expect(try await names(try await people(), filter) == ["Ada", "cy", "Dee Dee"])
    }

    @Test
    func negatingAnEmptyGroupFlipsIt() async throws {
        let store = try await people()
        #expect(try await names(store, PersonFilter(and: []).negated()) == [])
        #expect(try await names(store, PersonFilter(or: []).negated()) == ["Ada", "Bob", "cy", "Dee Dee"])
    }

    // MARK: - Errors

    @Test
    func computedPropertiesAreUnknown() throws {
        let error = compileError(FilterPerson.self, try Schema(FilterPerson.self)) { $0.initials == "A" }
        guard case .unknownKeyPath(let type, let keyPath)? = error else { Issue.record("got \(String(describing: error))"); return }
        #expect(ObjectIdentifier(type) == ObjectIdentifier(FilterPerson.self))
        #expect(keyPath == \FilterPerson.initials)
    }

    @Test
    func collectionsAreUnsupported() throws {
        let error = compileError(FilterTagged.self, try Schema(FilterTagged.self)) { uncheckedEqual($0.tags, ["x"]) }
        guard case .unsupportedKeyPath(let type, let field, _)? = error else { Issue.record("got \(String(describing: error))"); return }
        #expect(ObjectIdentifier(type) == ObjectIdentifier(FilterTagged.self))
        #expect(field == "tags")
    }

    @Test
    func relationshipsDontCompareToPrimitives() throws {
        let error = compileError(FilterOwner.self, try Schema(FilterOwner.self)) {
            SwiftStorage.Filter(.compare(FilterOperand($0.pet), .equal, .value(.text("Rex"))))
        }
        guard case .unsupportedKeyPath(_, let field, _)? = error else { Issue.record("got \(String(describing: error))"); return }
        #expect(field == "pet")
    }

    @Test
    func optionalRelationshipsCompareToNil() throws {
        // filtering through relationships is covered in RelationshipFilterTests
        #expect(compileError(FilterMaybeOwner.self, try Schema(FilterMaybeOwner.self)) { $0.pet == nil } == nil)
    }

    @Test
    func valuesWithNoStoredFormThrow() throws {
        let error = compileError(FilterOwner.self, try Schema(FilterOwner.self)) {
            SwiftStorage.Filter(.compare(FilterOperand(FilterTagged(title: "a", tags: [])), .equal, FilterOperand($0.name)))
        }
        guard case .unsupportedValue(let type)? = error else { Issue.record("got \(String(describing: error))"); return }
        #expect(ObjectIdentifier(type) == ObjectIdentifier(FilterTagged.self))
    }

    @Test
    func errorsSurfaceFromFetch() async throws {
        let store = try await people()
        await #expect {
            try await store.fetch(FilterPerson.self) { $0.age > 1 && $0.initials == "A" }
        } throws: { error in
            guard case .unknownKeyPath = error as? StoreError else { return false }
            return true
        }
    }

    @Test
    func typesOutsideTheSchemaThrow() async throws {
        let store = try await people()
        await #expect {
            try await store.fetch(FilterPet.self) { $0.name == "Rex" }
        } throws: { error in
            guard case .typeNotPartOfSchema(let type) = error as? StoreError else { return false }
            return type == FilterPet.self
        }
    }
}
