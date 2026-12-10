//
//  SaveContentsOfTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/9/26.
//

import Foundation
import Testing
@testable import SwiftStorage

struct BulkItem: Identifiable, Equatable, Hashable { var id: Int; var name = "item"; var tags = Array<String>() }
struct BulkLabel: Equatable { var text: String }
struct BulkStranger: Identifiable { var id: Int }

struct SaveContentsOfTests {

    private func store() throws -> Store {
        try Store(storing: BulkItem.self, BulkLabel.self, location: .memory)
    }

    private func items(_ store: Store) async throws -> Array<BulkItem> {
        try await store.fetchAll(BulkItem.self).sorted { $0.id < $1.id }
    }

    @Test
    func anArray() async throws {
        let store = try store()
        try await store.save(contentsOf: [BulkItem(id: 1), BulkItem(id: 2, tags: ["a", "b"])])
        #expect(try await items(store) == [BulkItem(id: 1), BulkItem(id: 2, tags: ["a", "b"])])
    }

    @Test
    func aSet() async throws {
        let store = try store()
        try await store.save(contentsOf: Set([BulkItem(id: 1), BulkItem(id: 2)]))
        #expect(try await items(store).map(\.id) == [1, 2])
    }

    @Test
    func aLazySequence() async throws {
        let store = try store()
        try await store.save(contentsOf: (1 ... 100).lazy.map { BulkItem(id: $0) })
        #expect(try await store.count(of: BulkItem.self) == 100)
        try await store.save(contentsOf: stride(from: 1, to: 10, by: 2).map { BulkLabel(text: "\($0)") })
        #expect(try await store.count(of: BulkLabel.self) == 5)
    }

    @Test
    func nothing() async throws {
        let store = try store()
        let before = await store.changeCount
        try await store.save(contentsOf: Array<BulkItem>())
        try await store.save(contentsOf: Array<BulkStranger>())
        #expect(await store.changeCount == before)
    }

    @Test
    func theSameValueMoreThanOnce() async throws {
        let store = try store()
        try await store.save(contentsOf: [BulkItem(id: 1, name: "first"), BulkItem(id: 2), BulkItem(id: 1, name: "last")])
        // the first one, as with save(_:_:)
        let names = try await items(store).map(\.name)
        #expect(names == ["first", "item"])
    }

    @Test
    func differentTypes() async throws {
        let store = try store()
        let values: Array<any Sendable> = [BulkItem(id: 1), BulkLabel(text: "one"), BulkItem(id: 2)]
        try await store.save(contentsOf: values)
        #expect(try await store.count(of: BulkItem.self) == 2)
        #expect(try await store.fetchAll(BulkLabel.self) == [BulkLabel(text: "one")])
    }

    @Test
    func optionals() async throws {
        let store = try store()
        try await store.save(contentsOf: [BulkItem(id: 1), Optional(BulkItem(id: 2))])
        #expect(try await items(store).map(\.id) == [1, 2])
        await #expect {
            try await store.save(contentsOf: [BulkItem(id: 3), nil])
        } throws: { error in
            guard case .cannotSaveNilValue = error as? StoreError else { return false }
            return true
        }
        #expect(try await items(store).map(\.id) == [1, 2])
    }

    @Test
    func aFailureKeepsNothing() async throws {
        let store = try store()
        try await store.save(BulkItem(id: 1))
        let values: Array<any Sendable> = [BulkItem(id: 1, name: "changed"), BulkItem(id: 2), BulkStranger(id: 3)]
        await #expect {
            try await store.save(contentsOf: values)
        } throws: { error in
            guard case .typeNotPartOfSchema = error as? StoreError else { return false }
            return true
        }
        #expect(try await items(store) == [BulkItem(id: 1)])
    }

    @Test
    func anArrayPassedToTheOtherSave() async throws {
        let store = try store()
        // that saves the array itself, which isn't part of the schema
        await #expect {
            try await store.save([BulkItem(id: 1)])
        } throws: { error in
            guard case .typeNotPartOfSchema(let type) = error as? StoreError else { return false }
            return type == Array<BulkItem>.self
        }
    }

    @Test @MainActor
    func observersAreToldOnce() async throws {
        let store = try store()
        let all = store.observeAll(BulkItem.self)
        try await until { all.values.isEmpty && all.error == nil }
        let before = await store.changeCount
        try await store.save(contentsOf: (1 ... 50).map { BulkItem(id: $0, tags: ["\($0)"]) })
        #expect(await store.changeCount == before + 1)
        try await until { all.values.count == 50 }
    }

    @Test
    func inATransaction() async throws {
        let store = try store()
        try await store.transaction { tx in
            try tx.save(contentsOf: [BulkItem(id: 1), BulkItem(id: 2)])
            try tx.save(contentsOf: Array<BulkLabel>())
            try tx.save(contentsOf: [BulkLabel(text: "x")])
        }
        #expect(try await items(store).map(\.id) == [1, 2])
        // and undone with it
        await #expect(throws: StoreError.self) {
            try await store.transaction { tx in
                try tx.save(contentsOf: [BulkItem(id: 3)])
                try tx.save(contentsOf: [BulkStranger(id: 4)])
            }
        }
        #expect(try await items(store).map(\.id) == [1, 2])
    }
}

extension Store {
    fileprivate var changeCount: Int { notifier.version }
}
