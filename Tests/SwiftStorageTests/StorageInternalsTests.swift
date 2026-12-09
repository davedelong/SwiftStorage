//
//  StorageInternalsTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import Testing
@testable import SwiftStorage

// At file scope so its table name is stable (see RelationshipTableTests).
struct UnreadableCollections: Identifiable {
    let id: Int
    var ids: Set<UUID>
    var names: Dictionary<UUID, String>
    var list: Array<UUID>
}

/// Parts of the storage that a store only reaches when something goes wrong.
struct StorageInternalsTests {

    // MARK: - Functions

    private func call(_ function: FilterFunction, _ argument: SQLiteValue) throws -> SQLiteValue? {
        try Connection(location: .memory).query("SELECT swift_call(?, ?)", [.function(function), argument]).first?.first
    }

    @Test
    func functionsReturnEveryKindOfValue() throws {
        let values: Array<SQLiteValue> = [.null, .integer(-1), .real(1.5), .text("a\0b"), .blob(Data([1, 0])), .blob(Data())]
        for value in values {
            #expect(try call(FilterFunction({ (_: Array<SQLiteValue>) in value }), .integer(0)) == value)
        }
    }

    @Test
    func functionsReceiveEveryKindOfValue() throws {
        let values: Array<SQLiteValue> = [.null, .integer(-1), .real(1.5), .text("a\0b"), .blob(Data([1, 0])), .blob(Data())]
        for value in values {
            #expect(try call(FilterFunction({ (values: Array<SQLiteValue>) in values[0] }), value) == value)
        }
    }

    @Test
    func functionsOfTextIgnoreOtherValues() throws {
        #expect(try call(FilterFunction(text: { .text($0 + "!") }), .text("hi")) == .text("hi!"))
        #expect(try call(FilterFunction(text: { .text($0 + "!") }), .integer(1)) == .null)
        #expect(try call(FilterFunction(texts: { .text($0 + $1) }), .text("hi")) == .null)
    }

    @Test
    func functionsCannotReturnFunctions() {
        #expect { try call(FilterFunction({ (_: Array<SQLiteValue>) in .function(.characterCount) }), .integer(0)) } throws: { "\($0)".contains("can only be bound") }
    }

    @Test
    func functionsAndRegexesAreComparedByIdentity() {
        let function = FilterFunction({ (_: Array<SQLiteValue>) in .null })
        let regex = FilterRegex(/a/, match: .whole)
        let values: Set<SQLiteValue> = [.function(function), .function(function), .function(FilterFunction({ (_: Array<SQLiteValue>) in .null })),
                                        .regex(regex), .regex(regex), .regex(FilterRegex(/a/, match: .whole))]
        #expect(values.count == 4)
    }

    @Test
    func onlyTextIsAString() {
        #expect(SQLiteValue.text("a").string == "a")
        #expect(SQLiteValue.integer(1).string == nil)
        #expect(SQLiteValue.null.string == nil)
    }

    // MARK: - Values

    private struct Wrapper: RawRepresentable { var rawValue: FilterPet }

    @Test
    func valuesOfTheWrongType() {
        #expect(SQLiteValue(primitive: Wrapper(rawValue: FilterPet(name: "Rex"))) == nil)
        #expect(SQLiteValue.integer(1).decode(as: String.self) == nil)
        #expect(SQLiteValue.real(1).decode(as: Int.self) == nil)
        #expect(SQLiteValue.text("1").decode(as: Int.self) == nil)
        #expect(SQLiteValue.text("ab").decode(as: Character.self) == nil)
        #expect(SQLiteValue.blob(Data()).decode(as: String.self) == nil)
        #expect(SQLiteValue.null.decode(as: Int.self) == nil)
        #expect(SQLiteValue.integer(1).decode(as: FilterMood.self) == nil)
    }

    @Test(arguments: ["UPDATE Q_UnreadableCollections_ids SET value = 'x'", "UPDATE Q_UnreadableCollections_names SET key = 'x'",
                      "UPDATE Q_UnreadableCollections_list SET value = 'x'"])
    func unreadableElements(_ sql: String) async throws {
        let store = try Store(schema: try Schema(UnreadableCollections.self), location: .memory)
        try await store.save(UnreadableCollections(id: 1, ids: [UUID()], names: [UUID(): "a"], list: [UUID()]))
        _ = try await store.rows(sql)
        await #expect { try await store.fetchAll(UnreadableCollections.self) } throws: { error in
            if case .unreadableValue(let type, let field)? = error as? StoreError { return isEqual(type, UnreadableCollections.self) && sql.contains("_\(field) ") }
            return false
        }
    }

    // MARK: - Live rows

    @Test
    func cancelledUpdatesDoNothing() async throws {
        let schema = try Schema(FilterPet.self)
        let isUpdated = { @Sendable in
            LiveRows(.for(FilterPet.self), schema: schema, ids: [.integer(1)]).update(to: LiveRows(.for(FilterPet.self), schema: schema, ids: [.integer(1)]))
        }
        #expect(isUpdated())
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return isUpdated()
        }
        #expect(await cancelled.value == false)
    }

    // MARK: - Snapshots

    /// Runs `body` with a reader of one file, and snapshots of it and of another file, which the reader can't open.
    private func withSnapshots(_ body: (SnapshotReader, _ good: Snapshot, _ bad: Snapshot) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        func connect(_ name: String) throws -> Connection {
            let connection = try Connection(location: .file(folder.appending(path: name)))
            try connection.execute("CREATE TABLE t (x); INSERT INTO t VALUES (1)")
            return connection
        }
        let connection = try connect("a.db")
        let other = try connect("b.db")
        try other.transaction(deferred: true) { executor in
            try executor.query("SELECT * FROM t")
            let a = try Snapshot(of: executor)
            try connection.transaction(deferred: true) { executor in
                try executor.query("SELECT * FROM t")
                let b = try Snapshot(of: executor)
                // which file's is "older" is random, and the older one is opened right away
                let isSwapped = a.isOlder(than: b)
                let reader = try SnapshotReader(folder.appending(path: isSwapped ? "b.db" : "a.db"))
                try body(reader, isSwapped ? a : b, isSwapped ? b : a)
            }
        }
    }

    @Test
    func snapshotsThatCannotBeOpened() throws {
        try withSnapshots { reader, good, bad in
            #expect(throws: SQLiteError.self) { try reader.pin(bad) }
            #expect(reader.pinCount == 0)
            // and it still works
            let pin = try reader.pin(good)
            #expect(reader.pinCount == 1)
            withExtendedLifetime(pin) { }
        }
    }

    @Test
    func movingToASnapshotThatCannotBeOpened() throws {
        try withSnapshots { reader, good, bad in
            var first: PinnedSnapshot? = try reader.pin(good)
            // it isn't opened yet, because the first one is enough
            var second: PinnedSnapshot? = try reader.pin(bad)
            #expect(reader.pinCount == 2)
            first = nil
            #expect(reader.pinCount == 1)
            second = nil
            #expect(reader.pinCount == 0)

            let third = try reader.pin(good)
            #expect(reader.pinCount == 1)
            withExtendedLifetime((first, second, third)) { }
        }
    }

    @Test
    func pinningAnOlderSnapshotLater() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let location = Store.Location.file(folder.appending(path: "a.db"))
        let writer = try Connection(location: location)
        try writer.execute("CREATE TABLE t (x); INSERT INTO t VALUES (1)")
        let connection = try Connection(location: location, readOnly: true)
        let reader = try SnapshotReader(folder.appending(path: "a.db"))

        var newer: PinnedSnapshot?
        var older: PinnedSnapshot?
        try connection.transaction(deferred: true) { executor in
            try executor.query("SELECT * FROM t")
            let snapshot = try Snapshot(of: executor)
            try writer.execute("INSERT INTO t VALUES (2)")
            newer = try writer.transaction(deferred: true) { executor in
                try executor.query("SELECT * FROM t")
                return try reader.pin(Snapshot(of: executor))
            }
            older = try reader.pin(snapshot)
        }

        func isCheckpointed() throws -> Bool {
            let row = try writer.query("PRAGMA wal_checkpoint(PASSIVE)")[0]
            return row[1] == row[2]
        }
        #expect(try isCheckpointed() == false)
        older = nil
        #expect(try isCheckpointed())
        withExtendedLifetime((newer, older)) { }
    }
}
