//
//  CompositeIDTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import SQLiteSyntax
import Testing
@testable import SwiftStorage

enum SeatSection: String { case floor, balcony }

struct SeatID: Hashable {
    var section: SeatSection
    var number: Int
}
struct Seat: Identifiable, Hashable {
    var note: String?
    // not declared first
    var id: SeatID
    var prices = Array<Int>()

    init(_ section: SeatSection, _ number: Int, note: String? = nil, prices: Array<Int> = []) {
        self.id = SeatID(section: section, number: number)
        self.note = note
        self.prices = prices
    }
}
struct Ticket: Identifiable, Hashable {
    var id: Int
    var seat: Seat
    var upgrade: Seat?
    var others = Array<Seat>()
    var unique = Set<Seat>()
    var named = Dictionary<String, Seat>()
    /// Just a value, which has nothing to do with the seat.
    var oldSeat: SeatID?
}

/// Nothing but an id, which has another struct in it.
struct VenueID: Hashable {
    struct Place: Hashable { var city: String; var zip: Int }
    var place: Place
    var name: String
}
struct Venue: Identifiable, Hashable { var id: VenueID }

struct Show: Identifiable, Hashable {
    struct ID: Hashable { var value: UUID }
    struct Note: Hashable { var text: String }
    var id: ID
    var venue: Venue?
    var notes = Array<Note>()
    var sequels = Array<Show>()
}

struct CompositeIDTests {

    private func store(_ location: Store.Location = .memory) throws -> Store {
        try Store(storing: Ticket.self, Show.self, location: location)
    }

    private let a = Seat(.floor, 1, note: "a", prices: [1, 2])
    private let b = Seat(.floor, 2, note: "b")
    private let c = Seat(.balcony, 1)

    // MARK: - Schema

    @Test
    func columns() async throws {
        let store = try store()
        func columns(_ table: String) async throws -> Array<SQLiteValue> {
            try await store.rows("SELECT name FROM pragma_table_info('\(table)') ORDER BY cid").map { $0[0] }
        }
        #expect(try await columns("Q_Seat") == ["id_number", "id_section", "note"].map { .text($0) })
        #expect(try await columns("Q_Seat_prices") == ["owner_number", "owner_section", "order", "value"].map { .text($0) })
        #expect(try await columns("Q_Ticket_seat") == ["owner", "value_number", "value_section"].map { .text($0) })
        #expect(try await columns("Q_Venue") == ["id_name", "id_place_city", "id_place_zip"].map { .text($0) })
        // an id isn't stored separately, unless something else holds one
        let tables = try await store.sqlTableNames
        #expect(tables.contains("Q_SeatID"))
        #expect(tables.contains("Q_VenueID") == false)
    }

    @Test
    func idsThatCannotBeStored() {
        struct OptionalID: Hashable { var a: Int?; var b: Int }
        struct A: Identifiable { var id: OptionalID }
        #expect(throws: SchemaError.invalidIdentifierType(OptionalID.self)) { try Schema(A.self) }

        struct ArrayID: Hashable { var a: Array<Int>; var b: Int }
        struct B: Identifiable { var id: ArrayID }
        #expect(throws: SchemaError.invalidIdentifierType(ArrayID.self)) { try Schema(B.self) }

        struct C: Identifiable { var id: Array<Int> }
        #expect(throws: SchemaError.invalidIdentifierType(Array<Int>.self)) { try Schema(C.self) }

        struct NestedID: Hashable { var a: OptionalID }
        struct D: Identifiable { var id: NestedID }
        #expect(throws: SchemaError.invalidIdentifierType(NestedID.self)) { try Schema(D.self) }

        struct IdentifiedID: Hashable, Identifiable { var id: Int; var b: Int }
        struct E: Identifiable { var id: IdentifiedID }
        #expect(throws: SchemaError.invalidIdentifierType(IdentifiedID.self)) { try Schema(E.self) }

        struct F: Identifiable { var id: SeatID? }
        #expect(throws: SchemaError.identifierCannotBeOptional(F.self)) { try Schema(F.self) }

        struct SameID: Hashable {
            struct Inner: Hashable { var b: Int }
            var a: Inner
            var a_b: Int
        }
        struct G: Identifiable { var id: SameID }
        #expect(throws: SchemaError.invalidIdentifierType(SameID.self)) { try Schema(G.self) }

        struct H: Identifiable { var id: SeatID; var id_Number: Int }
        #expect(throws: SchemaError.invalidFieldName(H.self, "id_Number")) { try Schema(H.self) }
    }

    // MARK: - Saving and fetching

    @Test
    func roundTrip() async throws {
        let store = try store()
        let ticket = Ticket(id: 1, seat: a, upgrade: b, others: [c, a, c], unique: [a, b], named: ["x": c, "y": a], oldSeat: b.id)
        let plain = Ticket(id: 2, seat: c)
        try await store.save(ticket, plain)
        #expect(try await store.fetchAll(Ticket.self) == [ticket, plain])
        #expect(Set(try await store.fetchAll(Seat.self)) == [a, b, c])
        #expect(try await store.count(of: Seat.self) == 3)
    }

    @Test
    func nestedIDs() async throws {
        let store = try store()
        let venue = Venue(id: VenueID(place: .init(city: "Provo", zip: 84601), name: "Hall"))
        let sequel = Show(id: .init(value: UUID()))
        let show = Show(id: .init(value: UUID()), venue: venue, notes: [.init(text: "n")], sequels: [sequel])
        try await store.save(show)
        // again, though there's nothing about the venue to change
        try await store.save(show, venue)
        #expect(try await store.fetch(Show.self, id: show.id) == show)
        #expect(try await store.fetch(Show.self, id: sequel.id) == sequel)
        #expect(try await store.fetch(Venue.self, id: venue.id) == venue)
    }

    @Test
    func savingAgainUpdates() async throws {
        let store = try store()
        try await store.save(a, b)
        var changed = a
        changed.note = nil
        changed.prices = [3]
        try await store.save(changed)
        #expect(try await store.fetchAll(Seat.self) == [changed, b])
    }

    @Test
    func changingRelationships() async throws {
        let store = try store()
        var ticket = Ticket(id: 1, seat: a, upgrade: b, others: [a, b], unique: [a], named: ["x": a], oldSeat: a.id)
        try await store.save(ticket)
        ticket = Ticket(id: 1, seat: c, upgrade: nil, others: [c], unique: [b, c], named: ["x": c, "z": b], oldSeat: b.id)
        try await store.save(ticket)
        #expect(try await store.fetchAll(Ticket.self) == [ticket])

        var show = Show(id: .init(value: UUID()), notes: [.init(text: "1"), .init(text: "2")])
        try await store.save(show)
        show.notes = [.init(text: "3")]
        try await store.save(show)
        #expect(try await store.fetchAll(Show.self) == [show])
        #expect(try await store.count(of: Show.Note.self) == 1)
    }

    @Test
    func fetchingByID() async throws {
        let store = try store()
        try await store.save(a, b, c)
        #expect(try await store.fetch(Seat.self, id: c.id) == c)
        #expect(try await store.fetch(Seat.self, id: SeatID(section: .balcony, number: 2)) == nil)
        #expect(try await store.fetch(Seat.self, ids: [c.id, SeatID(section: .balcony, number: 9), a.id, c.id]) == [c, a])
        #expect(try await store.transaction { try $0.fetch(Seat.self, id: a.id) } == a)
    }

    @Test
    func moreThanFitInAStatement() async throws {
        let store = try store()
        // each has several parameters, and there can be 32766
        let seats = (0 ..< 17000).map { Seat(.floor, $0, note: "\($0)") }
        try await store.transaction { transaction in
            try transaction.save(Ticket(id: 1, seat: seats[0], others: seats))
        }
        #expect(try await store.fetch(Seat.self, ids: seats.map(\.id)) == seats)
        #expect(try await store.delete(Seat.self) { $0.id.number > 0 } == 16999)
        #expect(try await store.fetch(Ticket.self, id: 1)?.others == [seats[0]])
    }

    @Test
    func savingTheSameThingChangesNothing() async throws {
        let store = try store()
        let ticket = Ticket(id: 1, seat: a, upgrade: b, others: [c, a, c], unique: [a, b], named: ["x": c], oldSeat: b.id)
        let show = Show(id: .init(value: UUID()), venue: Venue(id: VenueID(place: .init(city: "e\u{301}", zip: 1), name: "")), notes: [.init(text: "n")])
        try await store.save(ticket, show)
        #expect(try await store.changes { try $0.save(ticket, show) } == ([], 0))

        var changed = ticket
        changed.upgrade = c
        let new = changed
        #expect(try await store.changes { try $0.save(new) }.tables == ["Q_Ticket_upgrade"])
    }

    // MARK: - Updating and deleting

    @Test
    func updating() async throws {
        let store = try store()
        try await store.save(a, b, c)
        #expect(try await store.update(Seat.self, where: { $0.id.section == .floor }) { $0.note = "new" } == 2)
        #expect(try await store.fetchAll(Seat.self).map(\.note) == ["new", "new", nil])

        await #expect(throws: StoreError.self) {
            try await store.update(Seat.self, where: { $0.id.number == 2 }) { $0.id.number = 3 }
        }
        #expect(try await store.fetchAll(Seat.self).map(\.id) == [a.id, b.id, c.id])
    }

    @Test
    func deleting() async throws {
        let store = try store()
        try await store.save(a, b, c)
        try await store.delete(a)
        #expect(try await store.fetchAll(Seat.self) == [b, c])
        #expect(try await store.rows("SELECT * FROM Q_Seat_prices").isEmpty)
        #expect(try await store.delete(Seat.self) { $0.id == c.id } == 1)
        #expect(try await store.fetchAll(Seat.self) == [b])
        try await store.deleteAll(Seat.self)
        #expect(try await store.count(of: Seat.self) == 0)
    }

    @Test
    func deletingWhatIsReferredTo() async throws {
        let store = try store()
        let ticket = Ticket(id: 1, seat: a, upgrade: b, others: [b, c], unique: [b, c], named: ["x": b, "y": c], oldSeat: b.id)
        try await store.save(ticket)
        try await store.delete(b)
        #expect(try await store.fetchAll(Ticket.self) == [Ticket(id: 1, seat: a, upgrade: nil, others: [c], unique: [c], named: ["y": c], oldSeat: b.id)])
        await #expect(throws: StoreError.self) { try await store.delete(a) }
        #expect(try await store.count(of: Seat.self) == 2)
        try await store.delete(ticket, a)
        #expect(try await store.fetchAll(Seat.self) == [c])
    }

    @Test
    func ownedValuesAreDeleted() async throws {
        let store = try store()
        let show = Show(id: .init(value: UUID()), notes: [.init(text: "1"), .init(text: "2")])
        try await store.save(show)
        try await store.delete(show)
        #expect(try await store.count(of: Show.Note.self) == 0)
    }

    // MARK: - Filters

    private func tickets() async throws -> Store {
        let store = try store()
        try await store.save(Ticket(id: 1, seat: a, upgrade: b, others: [a, b], unique: [c], named: ["x": a], oldSeat: a.id),
                             Ticket(id: 2, seat: b, upgrade: b, named: ["x": c], oldSeat: c.id),
                             Ticket(id: 3, seat: c, others: [c]))
        return store
    }

    private func ids(_ store: Store, _ filter: (Projection<Ticket, Ticket>) -> SwiftStorage.Filter<Ticket>) async throws -> Array<Int> {
        try await store.fetch(Ticket.self, matching: Filter(filter)).map(\.id)
    }

    private func seats(_ store: Store, _ filter: (Projection<Seat, Seat>) -> SwiftStorage.Filter<Seat>) async throws -> Set<Seat> {
        Set(try await store.fetch(Seat.self, matching: Filter(filter)))
    }

    @Test
    func filteringByID() async throws {
        let store = try await tickets()
        #expect(try await seats(store) { $0.id == a.id } == [a])
        #expect(try await seats(store) { $0.id != a.id } == [b, c])
        #expect(try await seats(store) { a.id == $0.id || $0.id == c.id } == [a, c])
        #expect(try await seats(store) { $0.id == SeatID(section: .balcony, number: 2) } == [])
        #expect(try await seats(store) { [a.id, c.id].contains($0.id) } == [a, c])
        #expect(try await seats(store) { [].contains($0.id) } == [])
        #expect(try await seats(store) { $0.id.section == .floor && $0.id.number > 1 } == [b])
        #expect(try await seats(store) { [1].contains($0.id.number) } == [a, c])
        #expect(try await seats(store) { !($0.id == a.id) } == [b, c])
    }

    @Test
    func filteringByNestedIDs() async throws {
        let store = try store()
        let venues = [("Provo", 1), ("Orem", 2), ("Orem", 1)].map { Venue(id: VenueID(place: .init(city: $0.0, zip: $0.1), name: "n")) }
        for venue in venues { try await store.save(Show(id: .init(value: UUID()), venue: venue)) }
        try await store.save(Show(id: .init(value: UUID())))
        #expect(try await store.fetch(Venue.self) { $0.id == venues[1].id } == [venues[1]])
        #expect(try await store.fetch(Venue.self) { $0.id.place == venues[2].id.place } == [venues[2]])
        #expect(try await store.count(of: Venue.self) { $0.id.place.city == "Orem" } == 2)
        #expect(try await store.fetch(Show.self) { $0.venue.id.place.zip == 2 }.map(\.venue) == [venues[1]])
        #expect(try await store.fetch(Show.self) { $0.venue.id.place == venues[0].id.place }.map(\.venue) == [venues[0]])
        #expect(try await store.count(of: Show.self) { $0.venue.id == nil } == 1)
        #expect(try await store.count(of: Show.self) { $0.venue.id != venues[0].id } == 3)
    }

    @Test
    func filteringByRelationships() async throws {
        let store = try await tickets()
        #expect(try await ids(store) { $0.seat == a } == [1])
        #expect(try await ids(store) { $0.seat != a } == [2, 3])
        #expect(try await ids(store) { $0.seat.id == c.id } == [3])
        #expect(try await ids(store) { $0.seat.id.section == .floor } == [1, 2])
        #expect(try await ids(store) { $0.seat.note == "b" } == [2])
        #expect(try await ids(store) { $0.upgrade == b } == [1, 2])
        #expect(try await ids(store) { $0.upgrade == nil } == [3])
        #expect(try await ids(store) { $0.upgrade != nil } == [1, 2])
        #expect(try await ids(store) { $0.upgrade.id == nil } == [3])
        #expect(try await ids(store) { $0.upgrade.id == b.id } == [1, 2])
        #expect(try await ids(store) { $0.upgrade.id != b.id } == [3])
        #expect(try await ids(store) { [b.id, nil].contains($0.upgrade.id) } == [1, 2, 3])
        #expect(try await ids(store) { $0.seat == $0.upgrade } == [2])
        #expect(try await ids(store) { $0.seat.id == $0.upgrade.id } == [2])
        #expect(try await ids(store) { [a, c].contains($0.seat) } == [1, 3])
        // an id that's stored on its own
        #expect(try await ids(store) { $0.oldSeat == c.id } == [2])
        #expect(try await ids(store) { $0.oldSeat == $0.seat.id } == [1])
    }

    @Test
    func filteringByCollections() async throws {
        let store = try await tickets()
        #expect(try await ids(store) { $0.others.contains(b) } == [1])
        #expect(try await ids(store) { $0.others.contains($0.seat) } == [1, 3])
        #expect(try await ids(store) { $0.others.contains { $0.id == c.id } } == [3])
        #expect(try await ids(store) { $0.others.contains { $0.id.number == 2 } } == [1])
        #expect(try await ids(store) { $0.others[1] == b } == [1])
        #expect(try await ids(store) { $0.others.last == c } == [3])
        #expect(try await ids(store) { $0.others.isEmpty } == [2])
        #expect(try await ids(store) { $0.others.count == 2 } == [1])
        #expect(try await ids(store) { $0.unique.contains(c) } == [1])
        #expect(try await ids(store) { $0.named["x"] == c } == [2])
        #expect(try await ids(store) { $0.named["x"] == nil } == [3])
        #expect(try await ids(store) { $0.named.values.contains(a) } == [1])
        #expect(try await ids(store) { $0.named.contains { $0.key == "x" && $0.value == a } } == [1])

        // of something with such an id
        #expect(try await seats(store) { $0.prices.contains(2) } == [a])
        #expect(try await seats(store) { $0.prices.count == 0 } == [b, c])
        #expect(try await seats(store) { $0.prices[0] == 1 } == [a])
        #expect(try await ids(store) { $0.seat.prices.isEmpty } == [2, 3])
        #expect(try await ids(store) { $0.upgrade.prices.count == 0 } == [1, 2])
    }

    @Test
    func filteringByReferrers() async throws {
        let store = try await tickets()
        #expect(try await seats(store) { $0.referrers(\Ticket.upgrade).count == 2 } == [b])
        #expect(try await seats(store) { $0.referrers(\Ticket.upgrade).isEmpty } == [a, c])
        #expect(try await seats(store) { $0.referrers(\Ticket.others).contains { $0.id == 1 } } == [a, b])

        // referrers with such an id
        let sequel = Show(id: .init(value: UUID()))
        let show = Show(id: .init(value: UUID()), sequels: [sequel, sequel])
        try await store.save(show)
        #expect(try await store.fetch(Show.self) { $0.referrers(\Show.sequels).count == 1 } == [sequel])
        #expect(try await store.fetch(Show.self) { $0.referrers(\Show.sequels).contains { $0.id == show.id } } == [sequel])
    }

    @Test
    func wholeIDsCannotBeUsedEverywhere() async throws {
        let store = try await tickets()
        await #expect(throws: StoreError.self) { try await store.fetch(Seat.self) { .sql($0.id) { $0 == 1 } } }
        await #expect(throws: StoreError.self) { try await store.fetch(Ticket.self) { ($0.upgrade.id ?? a.id) == a.id } }
    }

    // MARK: - Sorting and paging

    @Test
    func sorting() async throws {
        let store = try await tickets()
        #expect(try await store.fetchAll(Seat.self) { $0.id.section.ascending(); $0.id.number.descending() } == [c, b, a])
        #expect(try await store.fetchAll(Ticket.self) { $0.seat.id.number.ascending(); $0.id.descending() }.map(\.id) == [3, 1, 2])
        await #expect(throws: StoreError.self) { try await store.fetch(Seat.self, matching: Filter(and: []), sort: Sort.sorts { [$0.id.ascending()] }) }
        var values = store.values(Seat.self, sort: { $0.id.number.ascending(); $0.note.descending() })
        values.pageSize = 1
        var all = Array<Seat>()
        for try await seat in values { all.append(seat) }
        #expect(all == [a, c, b])
    }

    // MARK: - Observing

    @Test @MainActor
    func observing() async throws {
        try await withTemporaryFolder { folder in
            let store = try store(.file(folder.appending(path: "store.db")))
            // enough that they're loaded in batches
            try await store.transaction { transaction in
                for number in 0 ..< 120 { try transaction.save(Seat(.floor, number, note: "n", prices: [number])) }
            }
            let all = store.observeAll(Seat.self) { $0.id.number.descending() }
            let one = store.observe(Seat.self) { $0.id == SeatID(section: .floor, number: 5) }
            try await until { all.values.count == 120 && one.values.count == 1 }
            #expect(all.values[110] == Seat(.floor, 9, note: "n", prices: [9]))

            try await store.save(Seat(.floor, 5, note: "new"))
            try await until { one.values.first?.note == "new" }
            try await until { all.values[114].note == "new" }
            try await store.delete(Seat(.floor, 5))
            try await until { one.values.isEmpty && all.values.count == 119 }
        }
    }

    // MARK: - Files

    private enum First {
        struct ID: Hashable { var a: Int; var b: String }
        struct Thing: Identifiable { var id: ID; var name: String }
        struct Holder: Identifiable { var id: Int; var thing: Thing?; var things: Array<Thing> }
    }
    private enum Reordered {
        struct ID: Hashable { var b: String; var a: Int }
        struct Thing: Identifiable { var name: String; var id: ID; var extra: Int? }
        struct Holder: Identifiable { var id: Int; var thing: Thing?; var things: Array<Thing> }
    }
    private enum Changed {
        struct ID: Hashable { var a: Int; var c: String }
        struct Thing: Identifiable { var id: ID; var name: String }
        struct Holder: Identifiable { var id: Int; var thing: Thing?; var things: Array<Thing> }
    }
    private enum Simple {
        struct Thing: Identifiable { var id: Int; var name: String }
        struct Holder: Identifiable { var id: Int; var thing: Thing?; var things: Array<Thing> }
    }

    /// The types' names differ only in what they have in common, which isn't part of their tables' names.
    private func schema(_ types: any Any.Type...) throws -> SwiftStorage.Schema {
        try Schema(types: types)
    }

    @Test
    func reopening() async throws {
        try await withTemporaryFolder { folder in
            let location = Store.Location.file(folder.appending(path: "store.db"))
            do {
                let store = try Store(schema: schema(First.Holder.self), location: location)
                let thing = First.Thing(id: .init(a: 1, b: "b"), name: "n")
                try await store.save(First.Holder(id: 1, thing: thing, things: [thing]))
            }
            do {
                let store = try Store(schema: schema(First.Holder.self), location: location)
                #expect(try await store.fetchAll(First.Holder.self).first?.things.first?.id == .init(a: 1, b: "b"))
            }
            do {
                let store = try Store(schema: schema(Reordered.Holder.self), location: location)
                let holder = try #require(try await store.fetchAll(Reordered.Holder.self).first)
                #expect(holder.thing?.id == .init(b: "b", a: 1))
                #expect(holder.thing?.name == "n")
            }
            #expect(throws: StoreError.self) { try Store(schema: schema(Changed.Holder.self), location: location) }
            #expect(throws: StoreError.self) { try Store(schema: schema(Simple.Holder.self), location: location) }
        }
    }
}
