//
//  ComputedIDTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import Testing
@testable import SwiftStorage

// MARK: - Types

/// From one field.
struct ComputedTag: Identifiable, Equatable, Sendable {
    var name: String
    var color: String
    var id: String { name }
}

/// From several.
struct ComputedScore: Identifiable, Equatable, Sendable {
    var game: String
    var player: String
    var points: Int
    var id: String { "\(game)/\(player)" }
}

/// A struct.
struct ComputedSeat: Identifiable, Equatable, Sendable {
    struct ID: Hashable, Sendable {
        var row: String
        var number: Int
    }
    var row: String
    var number: Int
    var price: Int
    var id: ID { ID(row: row, number: number) }
}

/// Backed by a primitive.
struct ComputedSwatch: Identifiable, Equatable, Sendable {
    enum Color: String, Sendable { case red, green, blue }
    var color: Color
    var hex: String
    var id: Color { color }
}

/// Refers to values with computed ids.
struct ComputedPost: Identifiable, Equatable, Sendable {
    var id: Int
    var tag: ComputedTag
    var other: ComputedTag?
    var tags: Array<ComputedTag>
    var seats: Set<ComputedSeat.ID>
}
extension ComputedSeat.ID: Comparable {
    static func < (lhs: Self, rhs: Self) -> Bool { (lhs.row, lhs.number) < (rhs.row, rhs.number) }
}

struct ComputedSeatHolder: Identifiable, Equatable, Sendable {
    var id: Int
    var seat: ComputedSeat
}

/// Ids that can't be stored.
struct ComputedObjectID: Identifiable {
    var name: String
    var id: ObjectIdentifier { ObjectIdentifier(String.self) }
}
struct ComputedArrayID: Identifiable {
    var name: String
    var id: Array<String> { [name] }
}
struct ComputedOptionalID: Identifiable {
    var name: String
    var id: String? { name }
}
struct ComputedOptionalPartID: Identifiable {
    struct ID: Hashable { var name: String? }
    var name: String
    var id: ID { ID(name: name) }
}

// MARK: - Tests

struct ComputedIDTests {

    private let red = ComputedTag(name: "a", color: "red")
    private let blue = ComputedTag(name: "b", color: "blue")
    private let green = ComputedTag(name: "c", color: "green")

    private func store(_ types: any Any.Type...) throws -> Store {
        try Store(schema: Schema(types: types), location: .memory)
    }

    // MARK: Saving

    @Test
    func theIDIsStored() async throws {
        let store = try store(ComputedTag.self, ComputedScore.self, ComputedSeat.self, ComputedSwatch.self)
        try await store.save(red, ComputedScore(game: "go", player: "ada", points: 3), ComputedSeat(row: "A", number: 2, price: 9),
                             ComputedSwatch(color: .green, hex: "0f0"))
        #expect(try await store.rows("SELECT id, name, color FROM Q_ComputedTag") == [[.text("a"), .text("a"), .text("red")]])
        #expect(try await store.rows("SELECT id FROM Q_ComputedScore") == [[.text("go/ada")]])
        #expect(try await store.rows("SELECT id_number, id_row, price FROM Q_ComputedSeat") == [[.integer(2), .text("A"), .integer(9)]])
        #expect(try await store.rows("SELECT id, hex FROM Q_ComputedSwatch") == [[.text("green"), .text("0f0")]])
        // and it's the key
        let info = "SELECT name, type, pk FROM pragma_table_info('Q_ComputedTag') WHERE pk > 0"
        #expect(try await store.rows(info) == [[.text("id"), .text("TEXT"), .integer(1)]])
    }

    @Test
    func savingAgainReplacesIt() async throws {
        let store = try store(ComputedTag.self)
        try await store.save(red, blue)
        var changed = red
        changed.color = "pink"
        try await store.save(changed)
        #expect(try await store.fetchAll(ComputedTag.self) == [changed, blue])
        // nothing's different
        let same = changed
        #expect(try await store.changes { try $0.save(same) } == ([], 0))
    }

    @Test
    func sameIDInOneSave() async throws {
        let store = try store(ComputedTag.self)
        try await store.save(red, ComputedTag(name: "a", color: "other"))
        #expect(try await store.count(of: ComputedTag.self) == 1)
    }

    @Test
    func changingTheFieldsItsComputedFrom() async throws {
        let store = try store(ComputedTag.self)
        try await store.save(red)
        var renamed = red
        renamed.name = "z"
        // it's a different value now, as it would be anywhere else
        try await store.save(renamed)
        #expect(try await store.fetchAll(ComputedTag.self) == [red, renamed])
    }

    // MARK: Fetching

    @Test
    func fetchingByID() async throws {
        let store = try store(ComputedTag.self, ComputedScore.self, ComputedSeat.self, ComputedSwatch.self)
        try await store.save(red, blue, green)
        #expect(try await store.fetch(ComputedTag.self, id: "b") == blue)
        #expect(try await store.fetch(ComputedTag.self, id: "x") == nil)
        #expect(try await store.fetch(ComputedTag.self, ids: ["c", "x", "a"]) == [green, red])

        let score = ComputedScore(game: "go", player: "ada", points: 3)
        try await store.save(score)
        #expect(try await store.fetch(ComputedScore.self, id: "go/ada") == score)

        let seat = ComputedSeat(row: "A", number: 2, price: 9)
        try await store.save(seat, ComputedSeat(row: "A", number: 3, price: 5))
        #expect(try await store.fetch(ComputedSeat.self, id: .init(row: "A", number: 2)) == seat)

        let swatch = ComputedSwatch(color: .blue, hex: "00f")
        try await store.save(swatch)
        #expect(try await store.fetch(ComputedSwatch.self, id: .blue) == swatch)
        #expect(try await store.fetch(ComputedSwatch.self, id: .red) == nil)
    }

    @Test
    func filtering() async throws {
        let store = try store(ComputedTag.self, ComputedScore.self, ComputedSwatch.self)
        try await store.save(red, blue, green)
        #expect(try await store.fetch(ComputedTag.self) { $0.id == "b" } == [blue])
        #expect(try await store.fetch(ComputedTag.self) { $0.id != "b" && $0.id >= "a" } == [red, green])
        #expect(try await store.fetch(ComputedTag.self) { ["a", "c"].contains($0.id) } == [red, green])
        #expect(try await store.fetch(ComputedTag.self) { $0.id.hasPrefix("c") } == [green])
        #expect(try await store.count(of: ComputedTag.self) { $0.id == $0.name } == 3)

        try await store.save(ComputedScore(game: "go", player: "ada", points: 3), ComputedScore(game: "chess", player: "ada", points: 1))
        #expect(try await store.fetch(ComputedScore.self) { $0.id.hasSuffix("/ada") && $0.points > 2 }.map(\.game) == ["go"])

        try await store.save(ComputedSwatch(color: .blue, hex: "00f"), ComputedSwatch(color: .red, hex: "f00"))
        #expect(try await store.fetch(ComputedSwatch.self) { $0.id == .red }.map(\.hex) == ["f00"])
    }

    @Test
    func filteringByAStruct() async throws {
        let store = try store(ComputedSeat.self)
        let seats = [ComputedSeat(row: "B", number: 1, price: 1), ComputedSeat(row: "A", number: 2, price: 2), ComputedSeat(row: "A", number: 1, price: 3)]
        try await store.save(seats[0], seats[1], seats[2])
        #expect(try await store.fetch(ComputedSeat.self) { $0.id.row == "A" && $0.id.number < 2 } == [seats[2]])
        #expect(try await store.fetch(ComputedSeat.self) { $0.id == ComputedSeat.ID(row: "B", number: 1) } == [seats[0]])
        #expect(try await store.fetchAll(ComputedSeat.self, sort: { $0.id.row.ascending(); $0.id.number.descending() }) == [seats[1], seats[2], seats[0]])
    }

    @Test
    func sorting() async throws {
        let store = try store(ComputedTag.self)
        try await store.save(blue, green, red)
        #expect(try await store.fetchAll(ComputedTag.self, sort: { $0.id.descending() }) == [green, blue, red])
        #expect(try await store.first(ComputedTag.self, sort: { $0.id.ascending() }) == red)
    }

    @Test
    func goingThroughThem() async throws {
        let store = try store(ComputedTag.self)
        try await store.save(blue, green, red)
        var names = Array<String>()
        for try await tag in store.values(ComputedTag.self, sort: { $0.id.ascending() }) { names.append(tag.name) }
        #expect(names == ["a", "b", "c"])
    }

    // MARK: Relationships

    @Test
    func referringToThem() async throws {
        let store = try store(ComputedPost.self)
        let one = ComputedPost(id: 1, tag: red, other: blue, tags: [blue, green], seats: [.init(row: "A", number: 1)])
        let two = ComputedPost(id: 2, tag: blue, other: nil, tags: [], seats: [])
        try await store.save(one, two)
        #expect(try await store.fetchAll(ComputedPost.self) == [one, two])
        #expect(try await store.count(of: ComputedTag.self) == 3)

        // they're shared, so changing one changes it everywhere
        var pale = blue
        pale.color = "pale"
        try await store.save(pale)
        #expect(try await store.fetch(ComputedPost.self, id: 1)?.tags.first == pale)
        #expect(try await store.fetch(ComputedPost.self, id: 2)?.tag == pale)

        #expect(try await store.fetch(ComputedPost.self) { $0.tag.id == "a" }.map(\.id) == [1])
        #expect(try await store.fetch(ComputedPost.self) { $0.tag == pale }.map(\.id) == [2])
        #expect(try await store.fetch(ComputedPost.self) { $0.other == blue }.map(\.id) == [1])
        #expect(try await store.fetch(ComputedPost.self) { $0.tags.contains { $0.id == "c" } }.map(\.id) == [1])
        #expect(try await store.fetch(ComputedPost.self) { $0.tags.contains(green) }.map(\.id) == [1])
        #expect(try await store.fetch(ComputedTag.self) { $0.referrers(\ComputedPost.tags).isEmpty == false }.map(\.id) == ["b", "c"])

        // one that's needed can't be deleted
        await #expect(throws: StoreError.self) { try await store.delete(red) }
        try await store.delete(green)
        #expect(try await store.fetch(ComputedPost.self, id: 1)?.tags == [pale])
    }

    @Test
    func referringToOnesWithStructIDs() async throws {
        let store = try store(ComputedSeatHolder.self)
        let seat = ComputedSeat(row: "A", number: 1, price: 5)
        try await store.save(ComputedSeatHolder(id: 1, seat: seat), ComputedSeatHolder(id: 2, seat: ComputedSeat(row: "B", number: 1, price: 6)))
        #expect(try await store.fetch(ComputedSeatHolder.self) { $0.seat.id.row == "A" }.map(\.id) == [1])
        #expect(try await store.fetch(ComputedSeatHolder.self) { $0.seat == seat }.map(\.id) == [1])
        #expect(try await store.fetch(ComputedSeatHolder.self, id: 1)?.seat == seat)
    }

    // MARK: Changing and deleting

    @Test
    func updating() async throws {
        let store = try store(ComputedTag.self)
        try await store.save(red, blue)
        #expect(try await store.update(ComputedTag.self, where: { $0.id == "a" }) { $0.color = "crimson" } == 1)
        #expect(try await store.fetch(ComputedTag.self, id: "a")?.color == "crimson")

        await #expect {
            try await store.update(ComputedTag.self, where: { $0.id == "b" }) { $0.name = "z" }
        } throws: { error in
            guard case .cannotUpdate(let type, _)? = error as? StoreError else { return false }
            return type == ComputedTag.self
        }
        #expect(try await store.fetchAll(ComputedTag.self).map(\.id) == ["a", "b"])
    }

    @Test
    func updatingInATransaction() async throws {
        let store = try store(ComputedScore.self)
        try await store.save(ComputedScore(game: "go", player: "ada", points: 1))
        try await store.transaction { transaction in
            try transaction.update(ComputedScore.self, where: { $0.id == "go/ada" }) { $0.points += 1 }
            guard var score = try transaction.fetch(ComputedScore.self, id: "go/ada") else { return }
            score.points *= 10
            try transaction.save(score)
        }
        #expect(try await store.fetch(ComputedScore.self, id: "go/ada")?.points == 20)
    }

    @Test
    func deleting() async throws {
        let store = try store(ComputedTag.self, ComputedSeat.self)
        try await store.save(red, blue, green)
        try await store.delete(red)
        #expect(try await store.delete(ComputedTag.self) { $0.id == "b" } == 1)
        #expect(try await store.fetchAll(ComputedTag.self) == [green])
        // the value's id is all that matters
        try await store.delete(ComputedTag(name: "c", color: "anything"))
        #expect(try await store.count(of: ComputedTag.self) == 0)

        try await store.save(ComputedSeat(row: "A", number: 1, price: 1), ComputedSeat(row: "A", number: 2, price: 1))
        try await store.delete(ComputedSeat.self) { $0.id.number == 2 }
        #expect(try await store.fetchAll(ComputedSeat.self).map(\.number) == [1])
    }

    // MARK: Observing

    @Test @MainActor
    func observing() async throws {
        let store = try store(ComputedTag.self)
        try await store.save(blue)
        let query = store.observe(ComputedTag.self, sort: { $0.id.ascending() }) { $0.id != "z" }
        try await until { query.values.map(\.id) == ["b"] }
        try await store.save(red, ComputedTag(name: "z", color: ""))
        try await until { query.values.map(\.id) == ["a", "b"] }
        try await store.update(ComputedTag.self, where: { $0.id == "a" }) { $0.color = "pink" }
        try await until { query.values.first?.color == "pink" }
        try await store.delete(blue)
        try await until { query.values.map(\.id) == ["a"] }
    }

    // MARK: Ids that can't be stored

    private func schemaError(_ type: any Any.Type) -> SchemaError? {
        do {
            _ = try Store(storing: type, location: .memory)
            return nil
        } catch .schema(let error) {
            return error
        } catch {
            return nil
        }
    }

    @Test
    func idsThatCannotBeStored() {
        #expect(schemaError(ComputedObjectID.self) == .invalidIdentifierType(ObjectIdentifier.self))
        #expect(schemaError(ComputedArrayID.self) == .invalidIdentifierType(Array<String>.self))
        #expect(schemaError(ComputedOptionalID.self) == .identifierCannotBeOptional(ComputedOptionalID.self))
        #expect(schemaError(ComputedOptionalPartID.self) == .invalidIdentifierType(ComputedOptionalPartID.ID.self))
    }

    /// A key path to a different computed property isn't mistaken for the id.
    @Test
    func otherComputedProperties() async throws {
        let store = try store(ComputedTag.self)
        await #expect {
            try await store.fetch(ComputedTag.self) { $0.label == "a" }
        } throws: { error in
            guard case .unknownKeyPath? = error as? StoreError else { return false }
            return true
        }
    }
}

extension ComputedTag {
    var label: String { name }
}
