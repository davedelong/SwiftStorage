//
//  IntegerTypeTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/9/26.
//

import Foundation
import Testing
@testable import SwiftStorage

// Each of these is a version of the same type, with the integers in it changed.

private enum AllTypes {
    struct Thing: Identifiable, Hashable {
        var id: Int
        var int8: Int8; var int16: Int16; var int32: Int32; var int64: Int64; var int: Int
        var uint8: UInt8; var uint16: UInt16; var uint32: UInt32; var uint64: UInt64; var uint: UInt
    }
}

private enum Ints { struct Thing: Identifiable, Hashable { var id: Int; var a: Int; var b: Int? } }
private enum Int8s { struct Thing: Identifiable, Hashable { var id: Int; var a: Int8; var b: Int8? } }
private enum RequiredInt8s { struct Thing: Identifiable, Hashable { var id: Int; var a: Int8; var b: Int8 } }
private enum Int16s { struct Thing: Identifiable, Hashable { var id: Int; var a: Int16; var b: Int16? } }
private enum Int64s { struct Thing: Identifiable, Hashable { var id: Int; var a: Int64; var b: Int64? } }
private enum UInt32s { struct Thing: Identifiable, Hashable { var id: Int; var a: UInt32; var b: UInt32? } }
private enum UInt64s { struct Thing: Identifiable, Hashable { var id: Int; var a: UInt64; var b: UInt64? } }

private enum Lists { struct Thing: Identifiable, Hashable { var id: Int; var list: Array<Int>; var keyed: Dictionary<Int, Int> } }
private enum SmallLists { struct Thing: Identifiable, Hashable { var id: Int; var list: Array<Int8>; var keyed: Dictionary<Int8, Int8> } }

private enum Levels {
    enum Level: Int { case low = 1, high = 300 }
    struct Thing: Identifiable, Hashable { var id: Int; var a: Level; var b: Level? }
}
private enum SmallLevels {
    enum Level: Int8 { case low = 1 }
    struct Thing: Identifiable, Hashable { var id: Int; var a: Level; var b: Level? }
}

private enum Pets {
    struct Pet: Identifiable, Hashable { var id: Int; var name: String }
    struct Person: Identifiable, Hashable { var id: Int; var pet: Pet; var pets: Array<Pet> }
}
private enum SmallPets {
    struct Pet: Identifiable, Hashable { var id: Int16; var name: String }
    struct Person: Identifiable, Hashable { var id: Int; var pet: Pet; var pets: Array<Pet> }
}

private enum Seats {
    struct SeatID: Hashable { var row: String; var number: Int }
    struct Seat: Identifiable, Hashable { var id: SeatID; var price: Int }
    struct Ticket: Identifiable, Hashable { var id: Int; var seat: Seat }
}
private enum SmallSeats {
    struct SeatID: Hashable { var row: String; var number: UInt8 }
    struct Seat: Identifiable, Hashable { var id: SeatID; var price: Int }
    struct Ticket: Identifiable, Hashable { var id: Int; var seat: Seat }
}

private enum Floats { struct Thing: Identifiable, Hashable { var id: Int; var a: Float; var b: Float? } }
private enum Doubles { struct Thing: Identifiable, Hashable { var id: Int; var a: Double; var b: Double? } }
private enum OptionalDoubles { struct Thing: Identifiable, Hashable { var id: Int; var a: Double? } }
private enum OptionalFloats { struct Thing: Identifiable, Hashable { var id: Int; var a: Float? } }
private enum OptionalInts { struct Thing: Identifiable, Hashable { var id: Int; var a: Int?; var b: Int? } }
private enum Collections {
    struct Thing: Identifiable, Hashable { var id: Int; var list: Array<Int16>; var unique: Set<UInt8>; var keyed: Dictionary<Int8, UInt32> }
}
private enum WideCollections {
    struct Thing: Identifiable, Hashable { var id: Int; var list: Array<Int>; var unique: Set<Int16>; var keyed: Dictionary<Int, Int64> }
}
private enum DoubleCollections {
    struct Thing: Identifiable, Hashable { var id: Int; var list: Array<Double>; var unique: Set<Float>; var keyed: Dictionary<Int8, Double> }
}
private enum WidePets {
    struct Pet: Identifiable, Hashable { var id: Int64; var name: String }
    struct Person: Identifiable, Hashable { var id: Int; var pet: Pet; var pets: Array<Pet> }
}
private enum WideSeats {
    struct SeatID: Hashable { var row: String; var number: UInt64 }
    struct Seat: Identifiable, Hashable { var id: SeatID; var price: Int }
    struct Ticket: Identifiable, Hashable { var id: Int; var seat: Seat }
}

@Suite(.temporaryFolder)
struct IntegerTypeTests {

    private let file: URL

    init() throws {
        file = try #require(TemporaryFolder.current).appending(path: "store.db")
    }

    private func open(_ types: any Any.Type...) throws -> Store {
        try Store(schema: Schema(types: types), location: .file(file))
    }

    private func save<each T: Sendable>(_ type: any Any.Type, _ values: repeat each T) async throws {
        let store = try open(type)
        repeat try await store.save(each values)
    }

    private func problems(_ types: any Any.Type...) throws -> Array<TableIncompatibility> {
        do {
            _ = try Store(schema: Schema(types: types), location: .file(file))
            Issue.record("It should be incompatible")
            return []
        } catch StoreError.incompatibleTable(_, let problems) {
            return problems
        }
    }

    /// The tables' definitions.
    /// Renaming a table quotes its name, which is the only difference that makes.
    private func definitions(_ store: Store) async throws -> Array<Array<SQLiteValue>> {
        try await store.rows("""
            SELECT name, replace(sql, '"', '') FROM sqlite_schema WHERE name LIKE 'Q!_%' ESCAPE '!' OR name LIKE 'I!_%' ESCAPE '!' ORDER BY name
            """)
    }

    /// Checks that the tables are as if they'd been made for these types in the first place.
    private func checkDefinitions(_ store: Store, _ types: any Any.Type...) async throws {
        #expect(try await store.rows("PRAGMA foreign_key_check").isEmpty)
        #expect(try await store.rows("PRAGMA integrity_check") == [[.text("ok")]])
        let new = try Store(schema: Schema(types: types), location: .memory)
        let migrated = try await definitions(store)
        let expected = try await definitions(new)
        #expect(migrated == expected)
    }

    /// Everything in the file.
    private func dump() throws -> Array<Array<SQLiteValue>> {
        let connection = try Connection(location: .file(file), readOnly: true)
        var rows = try connection.query("SELECT name, sql FROM sqlite_schema ORDER BY name")
        for name in try connection.tableDefinitions.keys.map(\.value).sorted() { rows += try connection.query("SELECT * FROM \"\(name)\"") }
        return rows
    }

    // MARK: - Recording the type

    @Test
    func everyIntegerColumnRecordsItsType() async throws {
        let store = try open(AllTypes.Thing.self)
        let sql = try await store.rows("SELECT sql FROM sqlite_schema WHERE name = 'Q_Thing'")
        guard case .text(let create)? = sql.first?.first else { Issue.record("no table"); return }
        #expect(create.contains("id INTEGER NOT NULL PRIMARY KEY CONSTRAINT Int CHECK ( 1 )"))
        #expect(create.contains("int8 INTEGER NOT NULL CONSTRAINT Int8 CHECK ( int8 BETWEEN -128 AND 127 )"))
        #expect(create.contains("int16 INTEGER NOT NULL CONSTRAINT Int16 CHECK ( int16 BETWEEN -32768 AND 32767 )"))
        #expect(create.contains("int32 INTEGER NOT NULL CONSTRAINT Int32 CHECK ( int32 BETWEEN -2147483648 AND 2147483647 )"))
        #expect(create.contains("int64 INTEGER NOT NULL CONSTRAINT Int64 CHECK ( 1 )"))
        #expect(create.contains("uint8 INTEGER NOT NULL CONSTRAINT UInt8 CHECK ( uint8 BETWEEN 0 AND 255 )"))
        #expect(create.contains("uint16 INTEGER NOT NULL CONSTRAINT UInt16 CHECK ( uint16 BETWEEN 0 AND 65535 )"))
        #expect(create.contains("uint32 INTEGER NOT NULL CONSTRAINT UInt32 CHECK ( uint32 BETWEEN 0 AND 4294967295 )"))
        #expect(create.contains("uint64 INTEGER NOT NULL CONSTRAINT UInt64 CHECK ( 1 )"))
        #expect(create.contains("uint INTEGER NOT NULL CONSTRAINT UInt CHECK ( 1 )"))
    }

    @Test
    func extremesAreStored() async throws {
        let store = try open(AllTypes.Thing.self)
        let low = AllTypes.Thing(id: 1, int8: .min, int16: .min, int32: .min, int64: .min, int: .min,
                                 uint8: .min, uint16: .min, uint32: .min, uint64: .min, uint: .min)
        let high = AllTypes.Thing(id: 2, int8: .max, int16: .max, int32: .max, int64: .max, int: .max,
                                  uint8: .max, uint16: .max, uint32: .max, uint64: .max, uint: .max)
        try await store.save(low)
        try await store.save(high)
        #expect(try await store.fetchAll(AllTypes.Thing.self) == [low, high])
    }

    @Test(arguments: [("int8", -129), ("int8", 128), ("int16", -32769), ("int16", 32768),
                      ("int32", -2147483649), ("int32", 2147483648), ("uint8", -1), ("uint8", 256),
                      ("uint16", -1), ("uint16", 65536), ("uint32", -1), ("uint32", 4294967296)])
    func valuesThatDontFitAreNotStored(_ column: String, _ value: Int64) async throws {
        let store = try open(AllTypes.Thing.self)
        await #expect {
            try await store.execute("""
                INSERT INTO Q_Thing (id, int8, int16, int32, int64, "int", uint8, uint16, uint32, uint64, uint)
                VALUES (1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
                """)
            try await store.execute("UPDATE Q_Thing SET \(column) = \(value)")
        } throws: { error in
            "\(error)".contains("CHECK constraint failed")
        }
    }

    @Test
    func columnsInEveryTableRecordTheirType() async throws {
        let store = try open(SmallSeats.Ticket.self, SmallLists.Thing.self)
        let sql = try await store.rows("SELECT group_concat(sql) FROM sqlite_schema")
        guard case .text(let all)? = sql.first?.first else { Issue.record("no tables"); return }
        // a composite id's part, and the column that refers to it
        #expect(all.contains("id_number INTEGER NOT NULL CONSTRAINT UInt8"))
        #expect(all.contains("value_number INTEGER CONSTRAINT UInt8") || all.contains("value_number INTEGER NOT NULL CONSTRAINT UInt8"))
        // elements and keys
        #expect(all.contains("value INTEGER NOT NULL CONSTRAINT Int8"))
        #expect(all.contains("\"key\" INTEGER NOT NULL CONSTRAINT Int8"))
        // an array's order isn't a Swift value
        #expect(all.contains("\"order\" INTEGER NOT NULL ,"))
    }

    // MARK: - Changing the type

    @Test
    func narrowingWhenTheValuesFit() async throws {
        try await save(Ints.Thing.self, Ints.Thing(id: 1, a: -128, b: 127), Ints.Thing(id: 2, a: 127, b: nil))
        let store = try open(Int8s.Thing.self)
        #expect(try await store.fetchAll(Int8s.Thing.self) == [.init(id: 1, a: -128, b: 127), .init(id: 2, a: 127, b: nil)])
        try await checkDefinitions(store, Int8s.Thing.self)
        await #expect(throws: (any Error).self) { try await store.execute("UPDATE Q_Thing SET a = 128") }
    }

    @Test(arguments: [128, -129, Int.max, Int.min])
    func narrowingWhenAValueDoesntFit(_ value: Int) async throws {
        try await save(Ints.Thing.self, Ints.Thing(id: 1, a: 1, b: value))
        let before = try dump()
        #expect(try problems(Int8s.Thing.self) == [.invalidIntegerType("b", oldType: "Int", newType: "Int8")])
        #expect(try dump() == before)
    }

    @Test
    func narrowingAnEmptyTable() async throws {
        do { _ = try open(Ints.Thing.self) }
        try await checkDefinitions(try open(Int8s.Thing.self), Int8s.Thing.self)
    }

    @Test
    func widening() async throws {
        try await save(Int8s.Thing.self, Int8s.Thing(id: 1, a: .min, b: .max))
        let store = try open(Int64s.Thing.self)
        #expect(try await store.fetchAll(Int64s.Thing.self) == [.init(id: 1, a: -128, b: 127)])
        try await checkDefinitions(store, Int64s.Thing.self)
        // the new type's values can be stored
        try await store.save(Int64s.Thing(id: 2, a: .max, b: .min))
    }

    @Test
    func signedToUnsigned() async throws {
        try await save(Int64s.Thing.self, Int64s.Thing(id: 1, a: .max, b: 0))
        let store = try open(UInt64s.Thing.self)
        #expect(try await store.fetchAll(UInt64s.Thing.self) == [.init(id: 1, a: UInt64(Int64.max), b: 0)])
        try await checkDefinitions(store, UInt64s.Thing.self)
    }

    @Test
    func negativeToUnsigned() async throws {
        try await save(Int64s.Thing.self, Int64s.Thing(id: 1, a: 0, b: -1))
        #expect(try problems(UInt64s.Thing.self) == [.invalidIntegerType("b", oldType: "Int64", newType: "UInt64")])
        #expect(try problems(UInt32s.Thing.self) == [.invalidIntegerType("b", oldType: "Int64", newType: "UInt32")])
    }

    @Test
    func unsignedToSigned() async throws {
        try await save(UInt64s.Thing.self, UInt64s.Thing(id: 1, a: UInt64(Int64.max), b: 0))
        let store = try open(Int64s.Thing.self)
        #expect(try await store.fetchAll(Int64s.Thing.self) == [.init(id: 1, a: .max, b: 0)])
        try await checkDefinitions(store, Int64s.Thing.self)
    }

    @Test(arguments: [UInt64(Int64.max) + 1, UInt64.max])
    func unsignedThatsTooLarge(_ value: UInt64) async throws {
        // it's stored as a negative number
        try await save(UInt64s.Thing.self, UInt64s.Thing(id: 1, a: 0, b: value))
        #expect(try problems(Int64s.Thing.self) == [.invalidIntegerType("b", oldType: "UInt64", newType: "Int64")])
        #expect(try problems(Int8s.Thing.self) == [.invalidIntegerType("b", oldType: "UInt64", newType: "Int8")])
        #expect(try problems(UInt32s.Thing.self) == [.invalidIntegerType("b", oldType: "UInt64", newType: "UInt32")])
    }

    @Test
    func unsignedThatFitsInFewerBits() async throws {
        try await save(UInt64s.Thing.self, UInt64s.Thing(id: 1, a: UInt64(UInt32.max), b: nil))
        do { #expect(try await open(UInt32s.Thing.self).fetchAll(UInt32s.Thing.self) == [.init(id: 1, a: .max, b: nil)]) }
        #expect(try problems(Int16s.Thing.self) == [.invalidIntegerType("a", oldType: "UInt32", newType: "Int16")])
    }

    @Test
    func narrowingCollections() async throws {
        try await save(Lists.Thing.self, Lists.Thing(id: 1, list: [1, -128], keyed: [127: -1]))
        let store = try open(SmallLists.Thing.self)
        #expect(try await store.fetchAll(SmallLists.Thing.self) == [.init(id: 1, list: [1, -128], keyed: [127: -1])])
        try await checkDefinitions(store, SmallLists.Thing.self)
    }

    @Test
    func collectionsThatDontFit() async throws {
        try await save(Lists.Thing.self, Lists.Thing(id: 1, list: [1, 200], keyed: [300: 1]))
        #expect(try problems(SmallLists.Thing.self) == [.invalidIntegerType("value", oldType: "Int", newType: "Int8")])
        try await open(Lists.Thing.self).save(Lists.Thing(id: 1, list: [1], keyed: [300: 1]))
        #expect(try problems(SmallLists.Thing.self) == [.invalidIntegerType("key", oldType: "Int", newType: "Int8")])
    }

    @Test
    func rawValues() async throws {
        try await save(Levels.Thing.self, Levels.Thing(id: 1, a: .low, b: nil))
        do { #expect(try await open(SmallLevels.Thing.self).fetchAll(SmallLevels.Thing.self) == [.init(id: 1, a: .low, b: nil)]) }
        // and back
        #expect(try await open(Levels.Thing.self).fetchAll(Levels.Thing.self) == [.init(id: 1, a: .low, b: nil)])
    }

    @Test
    func rawValuesThatDontFit() async throws {
        try await save(Levels.Thing.self, Levels.Thing(id: 1, a: .low, b: .high))
        #expect(try problems(SmallLevels.Thing.self) == [.invalidIntegerType("b", oldType: "Int", newType: "Int8")])
    }

    @Test
    func idsAndWhatRefersToThem() async throws {
        let pet = Pets.Pet(id: 7, name: "Rex")
        try await save(Pets.Person.self, Pets.Person(id: 1, pet: pet, pets: [pet, .init(id: 300, name: "Spot")]))
        let store = try open(SmallPets.Person.self)
        #expect(try await store.fetchAll(SmallPets.Person.self) == [
            .init(id: 1, pet: .init(id: 7, name: "Rex"), pets: [.init(id: 7, name: "Rex"), .init(id: 300, name: "Spot")])
        ])
        try await checkDefinitions(store, SmallPets.Person.self)
        // what refers to a pet still has to
        await #expect(throws: (any Error).self) { try await store.execute("INSERT INTO Q_Person_pets (owner, \"order\", value) VALUES (1, 5, 8)") }
    }

    @Test
    func idsThatDontFit() async throws {
        let pet = Pets.Pet(id: 70_000, name: "Rex")
        try await save(Pets.Person.self, Pets.Person(id: 1, pet: pet, pets: []))
        let problems = try problems(SmallPets.Person.self)
        #expect(problems == [.invalidIntegerType("id", oldType: "Int", newType: "Int16")]
                || problems == [.invalidIntegerType("value", oldType: "Int", newType: "Int16")])
    }

    @Test
    func compositeIDs() async throws {
        let seat = Seats.Seat(id: .init(row: "A", number: 12), price: 30)
        try await save(Seats.Ticket.self, Seats.Ticket(id: 1, seat: seat))
        let store = try open(SmallSeats.Ticket.self)
        #expect(try await store.fetchAll(SmallSeats.Ticket.self) == [.init(id: 1, seat: .init(id: .init(row: "A", number: 12), price: 30))])
        try await checkDefinitions(store, SmallSeats.Ticket.self)
    }

    @Test
    func compositeIDsThatDontFit() async throws {
        let seat = Seats.Seat(id: .init(row: "A", number: 256), price: 30)
        try await save(Seats.Seat.self, seat)
        #expect(try problems(SmallSeats.Seat.self) == [.invalidIntegerType("id_number", oldType: "Int", newType: "UInt8")])
    }

    // MARK: - Tables made before types were recorded

    /// Makes the file's tables the way they were before, without the constraints that record integer types.
    private func makeUnrecorded(_ types: any Any.Type...) async throws {
        let new = try Store(schema: Schema(types: types), location: .memory)
        let statements = try await new.rows("SELECT sql FROM sqlite_schema WHERE sql IS NOT NULL ORDER BY type DESC")
        let connection = try Connection(location: .file(file))
        for row in statements {
            guard case .text(let sql)? = row.first else { continue }
            let unrecorded = sql.replacing(/\ CONSTRAINT \w+ CHECK \( [^()]* \)/, with: "")
            try connection.execute(unrecorded)
        }
    }

    @Test
    func unrecordedColumnsCouldBeAnything() async throws {
        try await makeUnrecorded(Ints.Thing.self)
        do { _ = try open(Ints.Thing.self) }
        do {
            let connection = try Connection(location: .file(file))
            try connection.execute("INSERT INTO Q_Thing (id, a, b) VALUES (1, 1, 1000)")
        }
        let before = try dump()
        // as before, whether the values fit isn't known until they're read
        do {
            let store = try open(Int8s.Thing.self)
            await #expect(throws: StoreError.self) { try await store.fetchAll(Int8s.Thing.self) }
        }
        let after = try dump()
        #expect(after == before)
    }

    @Test
    func unrecordedColumnsAreRecordedWhenTheirTableIsRebuilt() async throws {
        try await makeUnrecorded(Ints.Thing.self)
        do { try await open(Ints.Thing.self).save(Ints.Thing(id: 1, a: 1, b: 2)) }
        // b can't be nil anymore, which needs a new table
        let store = try open(RequiredInt8s.Thing.self)
        #expect(try await store.fetchAll(RequiredInt8s.Thing.self) == [.init(id: 1, a: 1, b: 2)])
        try await checkDefinitions(store, RequiredInt8s.Thing.self)
    }
    // MARK: - Widening
    
    @Test
    func smallIntegersToDoublesAndFloats() async throws {
        try await save(Int16s.Thing.self, Int16s.Thing(id: 1, a: .min, b: .max))
        do {
            let store = try open(Floats.Thing.self)
            #expect(try await store.fetchAll(Floats.Thing.self) == [.init(id: 1, a: -32768, b: 32767)])
            try await checkDefinitions(store, Floats.Thing.self)
        }
        let store = try open(Doubles.Thing.self)
        #expect(try await store.fetchAll(Doubles.Thing.self) == [.init(id: 1, a: -32768, b: 32767)])
        try await checkDefinitions(store, Doubles.Thing.self)
    }
    
    @Test
    func largeIntegersToDoubles() async throws {
        try await save(UInt64s.Thing.self, UInt64s.Thing(id: 1, a: 1 << 53, b: nil))
        do { #expect(try await open(Doubles.Thing.self).fetchAll(Doubles.Thing.self) == [.init(id: 1, a: 9007199254740992, b: nil)]) }
    }
    
    @Test(arguments: [UInt64(1 << 53) + 1, UInt64.max])
    func largeIntegersThatArentExact(_ value: UInt64) async throws {
        // the largest is stored as -1, which a double could hold
        try await save(UInt64s.Thing.self, UInt64s.Thing(id: 1, a: 1, b: value))
        #expect(try problems(Doubles.Thing.self) == [.invalidColumnType("b", oldType: .integer, newType: .real)])
    }
    
    @Test
    func floatsToDoubles() async throws {
        try await save(Floats.Thing.self, Floats.Thing(id: 1, a: 0.1, b: .greatestFiniteMagnitude))
        let store = try open(Doubles.Thing.self)
        #expect(try await store.fetchAll(Doubles.Thing.self) == [.init(id: 1, a: Double(Float(0.1)), b: Double(Float.greatestFiniteMagnitude))])
        try await checkDefinitions(store, Doubles.Thing.self)
    }
    
    @Test
    func doublesToFloats() async throws {
        try await save(Doubles.Thing.self, Doubles.Thing(id: 1, a: 0.5, b: nil))
        let before = try dump()
        #expect(try problems(Floats.Thing.self) == [.invalidFloatingPointType("a", oldType: "Double", newType: "Float")])
        #expect(try dump() == before)
    }
    
    @Test
    func doublesToFloatsWithoutValues() async throws {
        try await save(OptionalDoubles.Thing.self, OptionalDoubles.Thing(id: 1, a: nil))
        let store = try open(OptionalFloats.Thing.self)
        #expect(try await store.fetchAll(OptionalFloats.Thing.self) == [.init(id: 1, a: nil)])
        try await checkDefinitions(store, OptionalFloats.Thing.self)
    }
    
    @Test
    func wideningAndBecomingOptional() async throws {
        try await save(Int8s.Thing.self, Int8s.Thing(id: 1, a: -1, b: nil))
        let store = try open(OptionalInts.Thing.self)
        #expect(try await store.fetchAll(OptionalInts.Thing.self) == [.init(id: 1, a: -1, b: nil)])
        try await checkDefinitions(store, OptionalInts.Thing.self)
        try await store.save(OptionalInts.Thing(id: 2, a: nil, b: .max))
    }
    
    @Test
    func wideningCollections() async throws {
        try await save(Collections.Thing.self, Collections.Thing(id: 1, list: [.min, .max], unique: [0, 255], keyed: [-128: .max]))
        do {
            let store = try open(WideCollections.Thing.self)
            #expect(try await store.fetchAll(WideCollections.Thing.self) == [.init(id: 1, list: [-32768, 32767], unique: [0, 255], keyed: [-128: 4294967295])])
            try await checkDefinitions(store, WideCollections.Thing.self)
        }
        try await save(Collections.Thing.self, Collections.Thing(id: 1, list: [.min, .max], unique: [0, 255], keyed: [-128: .max]))
    }
    
    @Test
    func collectionsToDoubles() async throws {
        try await save(Collections.Thing.self, Collections.Thing(id: 1, list: [.min], unique: [255], keyed: [1: .max]))
        let store = try open(DoubleCollections.Thing.self)
        #expect(try await store.fetchAll(DoubleCollections.Thing.self) == [.init(id: 1, list: [-32768], unique: [255], keyed: [1: 4294967295])])
        try await checkDefinitions(store, DoubleCollections.Thing.self)
    }
    
    @Test
    func wideningRawValues() async throws {
        try await save(SmallLevels.Thing.self, SmallLevels.Thing(id: 1, a: .low, b: .low))
        let store = try open(Levels.Thing.self)
        #expect(try await store.fetchAll(Levels.Thing.self) == [.init(id: 1, a: .low, b: .low)])
        try await checkDefinitions(store, Levels.Thing.self)
    }
    
    @Test
    func wideningIDsAndWhatRefersToThem() async throws {
        let pet = SmallPets.Pet(id: .max, name: "Rex")
        try await save(SmallPets.Person.self, SmallPets.Person(id: 1, pet: pet, pets: [pet]))
        let store = try open(WidePets.Person.self)
        let wide = WidePets.Pet(id: Int64(Int16.max), name: "Rex")
        #expect(try await store.fetchAll(WidePets.Person.self) == [.init(id: 1, pet: wide, pets: [wide])])
        try await checkDefinitions(store, WidePets.Person.self)
        let big = WidePets.Pet(id: .max, name: "Spot")
        try await store.save(WidePets.Person(id: 2, pet: big, pets: [big, wide]))
        #expect(try await store.fetch(WidePets.Person.self) { $0.pet.id == .max }.map(\.id) == [2])
    }
    
    @Test
    func wideningCompositeIDs() async throws {
        let seat = SmallSeats.Seat(id: .init(row: "A", number: 255), price: 30)
        try await save(SmallSeats.Ticket.self, SmallSeats.Ticket(id: 1, seat: seat))
        let store = try open(WideSeats.Ticket.self)
        #expect(try await store.fetchAll(WideSeats.Ticket.self) == [.init(id: 1, seat: .init(id: .init(row: "A", number: 255), price: 30))])
        try await checkDefinitions(store, WideSeats.Ticket.self)
        let big = WideSeats.Seat(id: .init(row: "B", number: .max), price: 1)
        try await store.save(WideSeats.Ticket(id: 2, seat: big))
        #expect(try await store.fetch(WideSeats.Ticket.self, id: 2)?.seat == big)
    }
    
    @Test
    func unrecordedRealsCouldBeEither() async throws {
        try await makeUnrecorded(Doubles.Thing.self)
        do { try await open(Doubles.Thing.self).save(Doubles.Thing(id: 1, a: 0.5, b: nil)) }
        // as before
        #expect(try await open(Floats.Thing.self).fetchAll(Floats.Thing.self) == [.init(id: 1, a: 0.5, b: nil)])
    }
}
