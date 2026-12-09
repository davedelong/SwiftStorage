//
//  MigrationTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import Testing
@testable import SwiftStorage

// Each of these is a version of the same types. What their names have in common isn't part of their tables' names.

private enum V1 {
    struct Pet: Identifiable, Hashable { var id: Int; var name: String }
    struct Toy: Hashable { var name: String }
    struct Person: Identifiable, Hashable {
        // not an integer, so its rows have numbers of their own
        var id: String
        var name: String
        var age: Int
        var pet: Pet
        var toy: Toy
        var tags: Array<String>
        var toys: Array<Toy>
    }
}

/// Everything that can be is optional.
private enum Optionals {
    struct Pet: Identifiable, Hashable { var id: Int; var name: String? }
    struct Toy: Hashable { var name: String? }
    struct Person: Identifiable, Hashable {
        var id: String
        var name: String?
        var age: Int?
        var pet: Pet?
        var toy: Toy?
        var tags: Array<String>
        var toys: Array<Toy>
    }
}

private enum Numbers {
    struct Thing: Identifiable, Hashable {
        var id: Int
        var a: Int16
        var b: Int?
        var c: Float
        var list: Array<Int>
        var unique: Set<Int>
        var keyed: Dictionary<Int, Int>
    }
}
private enum Doubles {
    struct Thing: Identifiable, Hashable {
        var id: Int
        var a: Double
        var b: Double?
        var c: Double
        var list: Array<Double>
        var unique: Set<Double>
        var keyed: Dictionary<Double, Double>
    }
}
private enum Wider {
    struct Thing: Identifiable, Hashable {
        var id: Int64
        var a: Int
        var b: Int64?
        var c: Double
        var list: Array<Int64>
        var unique: Set<Int64>
        var keyed: Dictionary<Int64, Int64>
    }
}

private enum Small { struct Thing: Identifiable, Hashable { var id: Int; var a: Int; var b: Int? } }
private enum Floats { struct Thing: Identifiable, Hashable { var id: Int; var a: Float; var b: Float? } }
private enum Reals { struct Thing: Identifiable, Hashable { var id: Int; var a: Double; var b: Double? } }
private enum Dates { struct Thing: Identifiable, Hashable { var id: Int; var a: Date; var b: Int? } }
private enum Texts { struct Thing: Identifiable, Hashable { var id: Int; var a: String; var b: Int? } }
private enum Required { struct Thing: Identifiable, Hashable { var id: Int; var a: Int; var b: Int } }
private enum RealIDs { struct Thing: Identifiable, Hashable { var id: Double; var a: Int; var b: Int? } }
private enum TextIDs { struct Thing: Identifiable, Hashable { var id: String; var a: Int; var b: Int? } }
private enum Enums {
    enum Level: Int { case one = 1, two }
    struct Thing: Identifiable, Hashable { var id: Int; var a: Level; var b: Level? }
}
private enum Renamed { struct Thing: Identifiable, Hashable { var id: Int; var renamed: Int; var b: Int? } }
private enum Extra {
    struct Thing: Identifiable, Hashable { var id: Int; var a: Int?; var c: String?; var e: Bool? }
}
private enum Collections {
    struct Part: Hashable { var name: String }
    struct Thing: Identifiable, Hashable {
        var id: Int
        var a: Int
        var b: Int?
        var list = Array<String>()
        var unique = Set<Int>()
        var keyed = Dictionary<String, Int>()
        var parts = Array<Part>()
    }
}
private enum Related {
    struct Part: Hashable { var name: String }
    struct Thing: Identifiable, Hashable { var id: Int; var a: Int; var b: Int?; var part: Part }
}
private enum MaybeRelated {
    struct Part: Hashable { var name: String }
    struct Thing: Identifiable, Hashable { var id: Int; var a: Int; var b: Int?; var part: Part? }
}
/// The struct is where a number used to be.
private enum Replaced {
    struct Part: Hashable { var name: String }
    struct Thing: Identifiable, Hashable { var id: Int; var a: Part; var b: Int? }
}

private enum Seats {
    struct SeatID: Hashable { var row: String; var number: Int }
    struct Seat: Identifiable, Hashable { var id: SeatID; var price: Int }
    struct Ticket: Identifiable, Hashable { var id: Int; var seat: Seat }
}
private enum MaybeSeats {
    struct SeatID: Hashable { var row: String; var number: Int }
    struct Seat: Identifiable, Hashable { var id: SeatID; var price: Int? }
    struct Ticket: Identifiable, Hashable { var id: Int; var seat: Seat? }
}

/// Not Identifiable, and refers to itself.
private enum Loose {
    struct Note: Hashable { var text: String; var replies: Array<Note> }
}
private enum LooseOptional {
    struct Note: Hashable { var text: String?; var replies: Array<Note> }
}

@Suite(.temporaryFolder)
struct MigrationTests {

    private let file: URL

    init() throws {
        file = try #require(TemporaryFolder.current).appending(path: "store.db")
    }

    private func open(_ types: any Any.Type...) throws -> Store {
        try Store(schema: Schema(types: types), location: .file(file))
    }

    /// Saves values with the old types.
    private func save<each T: Sendable>(_ type: any Any.Type, _ values: repeat each T) async throws {
        let store = try open(type)
        repeat try await store.save(each values)
    }

    /// Why a store can't be opened.
    private func problems(_ type: any Any.Type) throws -> Array<TableIncompatibility> {
        do {
            _ = try open(type)
            Issue.record("It should be incompatible")
            return []
        } catch StoreError.incompatibleTable(_, let problems) {
            return problems
        }
    }

    /// Everything in the file.
    private func dump() throws -> Array<Array<SQLiteValue>> {
        let connection = try Connection(location: .file(file), readOnly: true)
        var rows = try connection.query("SELECT name, sql FROM sqlite_schema ORDER BY name")
        for name in try connection.tableDefinitions.keys.map(\.value).sorted() { rows += try connection.query("SELECT * FROM \"\(name)\"") }
        return rows
    }

    /// Checks that it's as if the database had been made this way in the first place.
    private func checkDatabase(_ store: Store, _ types: any Any.Type...) async throws {
        #expect(try await store.rows("PRAGMA foreign_key_check").isEmpty)
        #expect(try await store.rows("PRAGMA integrity_check") == [[.text("ok")]])
        #expect(try await store.rows("PRAGMA foreign_keys") == [[.integer(1)]])
        #expect(try await store.rows("PRAGMA legacy_alter_table") == [[.integer(0)]])
        #expect(try await store.rows("SELECT 1 FROM sqlite_schema WHERE name LIKE 'SwiftStorage_rebuilding%' OR sql LIKE '%SwiftStorage_rebuilding%'").isEmpty)

        let names = "SELECT type, name, tbl_name FROM sqlite_schema WHERE name LIKE 'Q!_%' ESCAPE '!' OR name LIKE 'I!_%' ESCAPE '!' ORDER BY 1, 2"
        let new = try Store(schema: Schema(types: types), location: .memory)
        #expect(try await store.rows(names) == new.rows(names))
    }

    private let people = [
        V1.Person(id: "b", name: "B", age: 1, pet: .init(id: 1, name: "Rex"), toy: .init(name: "ball"), tags: ["x", "y"], toys: [.init(name: "1"), .init(name: "2")]),
        V1.Person(id: "a", name: "A", age: 2, pet: .init(id: 2, name: "Spot"), toy: .init(name: "bone"), tags: [], toys: []),
        V1.Person(id: "c", name: "C", age: 3, pet: .init(id: 1, name: "Rex"), toy: .init(name: "ball"), tags: ["z"], toys: [.init(name: "1")]),
    ]

    private func optional(_ person: V1.Person) -> Optionals.Person {
        .init(id: person.id, name: person.name, age: person.age, pet: .init(id: person.pet.id, name: person.pet.name), toy: .init(name: person.toy.name),
              tags: person.tags, toys: person.toys.map { .init(name: $0.name) })
    }

    // MARK: - Becoming optional

    @Test
    func requiredToOptional() async throws {
        try await save(V1.Person.self, people[0], people[1], people[2])
        let store = try open(Optionals.Person.self)
        // in the same order, too
        #expect(try await store.fetchAll(Optionals.Person.self) == people.map { optional($0) })
        try await checkDatabase(store, Optionals.Person.self)

        // saving
        let empty = Optionals.Person(id: "d", tags: [], toys: [.init()])
        try await store.save(empty)
        #expect(try await store.fetch(Optionals.Person.self, id: "d") == empty)
        var changed = optional(people[0])
        changed.name = nil
        changed.toy = nil
        changed.pet = nil
        changed.toys = [.init(name: "2")]
        try await store.save(changed)
        #expect(try await store.fetch(Optionals.Person.self, id: "b") == changed)

        // filtering
        #expect(try await store.fetch(Optionals.Person.self) { $0.pet == nil }.map(\.id) == ["b", "d"])
        #expect(try await store.fetch(Optionals.Person.self) { $0.pet.name == "Rex" }.map(\.id) == ["c"])

        // deleting a relationship's value now leaves it without one, and owned values are still cleaned up
        try await store.delete(Optionals.Pet(id: 1))
        #expect(try await store.fetch(Optionals.Person.self, id: "c")?.pet == nil)
        try await store.deleteAll(Optionals.Person.self)
        #expect(try await store.count(of: Optionals.Toy.self) == 0)
        #expect(try await store.count(of: Optionals.Pet.self) == 1)
    }

    @Test @MainActor
    func observingAfterwards() async throws {
        try await save(V1.Person.self, people[0], people[1])
        let store = try open(Optionals.Person.self)
        let query = store.observe(Optionals.Person.self) { $0.name != nil }
        try await until { query.values.count == 2 }
        try await store.update(Optionals.Person.self, where: { $0.id == "a" }) { $0.name = nil }
        try await until { query.values.map(\.id) == ["b"] }
    }

    @Test
    func idsWithSeveralColumns() async throws {
        let seat = Seats.Seat(id: .init(row: "A", number: 1), price: 5)
        try await save(Seats.Ticket.self, Seats.Ticket(id: 1, seat: seat))
        do {
            let store = try open(MaybeSeats.Ticket.self)
            try await checkDatabase(store, MaybeSeats.Ticket.self)
            let same = MaybeSeats.Seat(id: .init(row: "A", number: 1), price: 5)
            #expect(try await store.fetchAll(MaybeSeats.Ticket.self) == [.init(id: 1, seat: same)])
        }
        do {
            // and back
            let store = try open(Seats.Ticket.self)
            try await checkDatabase(store, Seats.Ticket.self)
            #expect(try await store.fetchAll(Seats.Ticket.self) == [.init(id: 1, seat: seat)])
            await #expect(throws: StoreError.self) { try await store.delete(seat) }
        }
        do {
            let store = try open(MaybeSeats.Ticket.self)
            try await store.deleteAll(MaybeSeats.Seat.self)
            #expect(try await store.fetchAll(MaybeSeats.Ticket.self) == [.init(id: 1, seat: nil)])
        }
        #expect(try problems(Seats.Ticket.self).isEmpty == false)
    }

    @Test
    func valuesThatAreNotIdentifiable() async throws {
        let note = Loose.Note(text: "1", replies: [.init(text: "2", replies: [.init(text: "3", replies: [])]), .init(text: "4", replies: [])])
        try await save(Loose.Note.self, note)
        let store = try open(LooseOptional.Note.self)
        try await checkDatabase(store, LooseOptional.Note.self)
        let texts = try await store.fetchAll(LooseOptional.Note.self).map(\.text)
        #expect(Set(texts) == ["1", "2", "3", "4"])
        try await store.save(LooseOptional.Note(text: nil, replies: [.init(text: "5", replies: [])]))
        #expect(try await store.count(of: LooseOptional.Note.self) == 6)
        let first = try #require(try await store.first(LooseOptional.Note.self) { $0.text == "1" })
        #expect(first.replies.map(\.text) == ["2", "4"])
        #expect(first.replies.first?.replies.map(\.text) == ["3"])
    }

    @Test
    func alongWithAddedAndRemovedFields() async throws {
        try await save(Small.Thing.self, Small.Thing(id: 1, a: 5, b: 6))
        let store = try open(Extra.Thing.self)
        #expect(try await store.fetchAll(Extra.Thing.self) == [.init(id: 1, a: 5)])
        try await checkDatabase(store, Extra.Thing.self)
    }

    @Test
    func otherThingsInTheFile() async throws {
        try await save(V1.Person.self, people[0])
        do {
            let connection = try Connection(location: .file(file))
            try connection.execute("""
                CREATE VIEW names AS SELECT name FROM Q_Person;
                CREATE TABLE log (name TEXT);
                CREATE TRIGGER logged AFTER INSERT ON log BEGIN DELETE FROM Q_Person WHERE name = NEW.name; END;
                """)
        }
        let store = try open(Optionals.Person.self)
        #expect(try await store.rows("SELECT * FROM names") == [[.text("B")]])
        try await store.execute("INSERT INTO log VALUES ('B')")
        #expect(try await store.count(of: Optionals.Person.self) == 0)
    }

    // MARK: - Becoming required

    @Test
    func optionalToRequired() async throws {
        try await save(V1.Person.self, people[0], people[1], people[2])
        do { _ = try open(Optionals.Person.self) }
        let store = try open(V1.Person.self)
        #expect(try await store.fetchAll(V1.Person.self) == people)
        try await checkDatabase(store, V1.Person.self)
        await #expect(throws: StoreError.self) { try await store.delete(people[0].pet) }
        try await store.save(people[0])
    }

    @Test
    func optionalToRequiredWithANil() async throws {
        try await save(Small.Thing.self, Small.Thing(id: 1, a: 1, b: 1), Small.Thing(id: 2, a: 2, b: nil))
        let before = try dump()
        let problems = try problems(Required.Thing.self)
        guard problems.count == 1, case .cannotAlterColumnNullability(let column)? = problems.first else {
            Issue.record("\(problems)")
            return
        }
        #expect(column.name == "b")
        #expect(try dump() == before)

        do { try await open(Small.Thing.self).update(Small.Thing.self, where: { $0.b == nil }) { $0.b = 5 } }
        let store = try open(Required.Thing.self)
        #expect(try await store.fetchAll(Required.Thing.self) == [.init(id: 1, a: 1, b: 1), .init(id: 2, a: 2, b: 5)])
    }

    @Test
    func optionalToRequiredRelationships() async throws {
        // saved as nil
        try await save(MaybeRelated.Thing.self, MaybeRelated.Thing(id: 1, a: 1, part: nil))
        #expect(try problems(Related.Thing.self).isEmpty == false)
        // not saved at all
        try await save(MaybeRelated.Thing.self, MaybeRelated.Thing(id: 1, a: 1, part: .init(name: "p")))
        try await save(Small.Thing.self, Small.Thing(id: 2, a: 2))
        #expect(try problems(Related.Thing.self).isEmpty == false)
        // every one has a value
        do { try await open(MaybeRelated.Thing.self).delete(MaybeRelated.Thing(id: 2, a: 2)) }
        #expect(try await open(Related.Thing.self).fetchAll(Related.Thing.self) == [.init(id: 1, a: 1, part: .init(name: "p"))])
    }

    // MARK: - Numbers

    private let number = Numbers.Thing(id: 1, a: -5, b: nil, c: 0.1, list: [1, 2, 1], unique: [3, 4], keyed: [5: 6, 7: 8])

    @Test
    func widerIntegers() async throws {
        try await save(Numbers.Thing.self, number)
        let store = try open(Wider.Thing.self)
        let wide = Wider.Thing(id: 1, a: -5, b: nil, c: Double(Float(0.1)), list: [1, 2, 1], unique: [3, 4], keyed: [5: 6, 7: 8])
        #expect(try await store.fetchAll(Wider.Thing.self) == [wide])
    }

    @Test
    func integersToDoubles() async throws {
        try await save(Numbers.Thing.self, number)
        let store = try open(Doubles.Thing.self)
        let expected = Doubles.Thing(id: 1, a: -5, b: nil, c: Double(Float(0.1)), list: [1, 2, 1], unique: [3, 4], keyed: [5: 6, 7: 8])
        #expect(try await store.fetchAll(Doubles.Thing.self) == [expected])
        try await checkDatabase(store, Doubles.Thing.self)

        let new = Doubles.Thing(id: 2, a: 0.5, b: 1.5, c: 2.5, list: [0.5], unique: [0.5], keyed: [0.5: 0.5])
        try await store.save(new)
        #expect(try await store.fetch(Doubles.Thing.self) { $0.a > 0.25 && $0.keyed[0.5] == 0.5 } == [new])
        #expect(try await store.fetch(Doubles.Thing.self) { $0.list.contains(2) } == [expected])
        // it really is stored as a double
        #expect(try await store.changes { try $0.save(expected) } == ([], 0))
    }

    @Test(arguments: [1 << 53, -(1 << 53)])
    func integersThatAreExact(_ value: Int) async throws {
        try await save(Small.Thing.self, Small.Thing(id: 1, a: value, b: value))
        #expect(try await open(Reals.Thing.self).fetchAll(Reals.Thing.self) == [.init(id: 1, a: Double(value), b: Double(value))])
    }

    @Test(arguments: [(1 << 53) + 1, -(1 << 53) - 1, Int.max, Int.min])
    func integersThatAreNotExact(_ value: Int) async throws {
        try await save(Small.Thing.self, Small.Thing(id: 1, a: 1), Small.Thing(id: 2, a: value, b: 1))
        let before = try dump()
        #expect(try problems(Reals.Thing.self) == [.invalidColumnType("a", oldType: .integer, newType: .real)])
        #expect(try dump() == before)
    }

    @Test
    func floatsAreLessExact() async throws {
        try await save(Small.Thing.self, Small.Thing(id: 1, a: 1 << 24))
        do { #expect(try await open(Floats.Thing.self).fetchAll(Floats.Thing.self) == [.init(id: 1, a: Float(1 << 24))]) }
        // the other way isn't
        #expect(try problems(Small.Thing.self).count == 2)
    }

    @Test
    func floatsThatAreNotExact() async throws {
        try await save(Small.Thing.self, Small.Thing(id: 1, a: (1 << 24) + 1))
        #expect(try problems(Floats.Thing.self) == [.invalidColumnType("a", oldType: .integer, newType: .real)])
    }

    @Test
    func otherTypes() async throws {
        try await save(Small.Thing.self, Small.Thing(id: 1, a: 1))
        #expect(try problems(Dates.Thing.self) == [.invalidColumnType("a", oldType: .integer, newType: .real)])
        #expect(try problems(Texts.Thing.self) == [.invalidColumnType("a", oldType: .integer, newType: .text)])
        #expect(try problems(RealIDs.Thing.self) == [.invalidColumnType("id", oldType: .integer, newType: .real)])
        #expect(try await open(Enums.Thing.self).fetchAll(Enums.Thing.self) == [.init(id: 1, a: .one)])
    }

    // MARK: - New fields

    @Test
    func collections() async throws {
        try await save(Small.Thing.self, Small.Thing(id: 1, a: 1))
        let store = try open(Collections.Thing.self)
        #expect(try await store.fetchAll(Collections.Thing.self) == [.init(id: 1, a: 1)])
        #expect(try await store.count(of: Collections.Thing.self) { $0.list.isEmpty && $0.keyed["x"] == nil } == 1)
        let new = Collections.Thing(id: 1, a: 1, list: ["x"], unique: [1], keyed: ["x": 1], parts: [.init(name: "p")])
        try await store.save(new)
        #expect(try await store.fetchAll(Collections.Thing.self) == [new])
        #expect(try await store.count(of: Collections.Thing.self) { $0.parts.contains { $0.name == "p" } } == 1)
    }

    @Test
    func optionalRelationships() async throws {
        try await save(Small.Thing.self, Small.Thing(id: 1, a: 1))
        let store = try open(MaybeRelated.Thing.self)
        #expect(try await store.fetch(MaybeRelated.Thing.self) { $0.part == nil } == [.init(id: 1, a: 1)])
    }

    @Test
    func requiredFields() async throws {
        try await save(Small.Thing.self, Small.Thing(id: 1, a: 1))
        let before = try dump()
        let renamed = try problems(Renamed.Thing.self)
        guard renamed.count == 1, case .cannotAddRequiredColumn(let column)? = renamed.first else {
            Issue.record("\(renamed)")
            return
        }
        #expect(column.name == "renamed")
        #expect(try problems(Related.Thing.self) == [.cannotAddRequiredRelationship("part")])
        #expect(try problems(Replaced.Thing.self) == [.cannotAddRequiredRelationship("a")])
        #expect(try dump() == before)
        #expect(TableIncompatibility.cannotAddRequiredRelationship("part").description == "Adding 'part' requires it be optional")
    }

    @Test
    func requiredFieldsWhenNothingIsStored() async throws {
        do { _ = try open(Small.Thing.self) }
        do {
            let store = try open(Renamed.Thing.self)
            try await checkDatabase(store, Renamed.Thing.self)
            try await store.save(Renamed.Thing(id: 1, renamed: 2))
            try await store.deleteAll(Renamed.Thing.self)
        }
        do { try await open(Related.Thing.self).save(Related.Thing(id: 1, a: 1, part: .init(name: "p"))) }
        #expect(try await open(Related.Thing.self).fetchAll(Related.Thing.self) == [.init(id: 1, a: 1, part: .init(name: "p"))])
    }

    @Test
    func typesWhenNothingIsStored() async throws {
        do { _ = try open(Small.Thing.self) }
        do { try await open(Texts.Thing.self).save(Texts.Thing(id: 1, a: "text")) }
        #expect(try await open(Texts.Thing.self).fetchAll(Texts.Thing.self) == [.init(id: 1, a: "text")])
        // but not ids, which other tables refer to
        do { try await open(Texts.Thing.self).deleteAll(Texts.Thing.self) }
        #expect(try problems(TextIDs.Thing.self).contains(.invalidColumnType("id", oldType: .integer, newType: .text)))
    }

    // MARK: - Opening again

    @Test
    func nothingHappensTheSecondTime() async throws {
        try await save(V1.Person.self, people[0])
        do { _ = try open(Optionals.Person.self) }
        let before = try dump()
        do { _ = try open(Optionals.Person.self) }
        #expect(try dump() == before)
    }

    @Test
    func recordedChangesAreKept() async throws {
        try await save(V1.Person.self, people[0])
        let query = "SELECT * FROM SwiftStorage_changes"
        let before = try Connection(location: .file(file), readOnly: true).query(query)
        let store = try open(Optionals.Person.self)
        #expect(before.isEmpty == false)
        #expect(try await store.rows(query) == before)
    }
}
