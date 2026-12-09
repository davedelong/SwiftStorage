//
//  SeveralStoresTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/9/26.
//

import Foundation
import struct SQLiteSyntax.Name
import enum SQLiteSyntax.Table
import Testing
@testable import SwiftStorage

struct SeveralPet: Identifiable, Equatable { var id: Int; var name = "pet"; var toys = Array<String>() }
struct SeveralVet: Identifiable, Equatable { var id: Int }

@Suite(.temporaryFolder)
struct SeveralStoresTests {

    private let file: URL

    init() throws {
        file = try #require(TemporaryFolder.current).appending(path: "store.db")
    }

    private func open() throws -> Store {
        try Store(storing: SeveralPet.self, SeveralVet.self, location: .file(file))
    }

    /// Long enough for a change to have been noticed.
    private func wait() async throws { try await Task.sleep(for: .milliseconds(200)) }

    @Test
    func eachSeesWhatTheOtherSaves() async throws {
        let (first, second) = (try open(), try open())
        try await first.save(SeveralPet(id: 1))
        #expect(try await second.fetchAll(SeveralPet.self) == [SeveralPet(id: 1)])
        try await second.save(SeveralPet(id: 1, name: "renamed"))
        #expect(try await first.fetchAll(SeveralPet.self) == [SeveralPet(id: 1, name: "renamed")])
    }

    @Test
    @MainActor func observedQueriesInTheOtherAreUpdated() async throws {
        let (first, second) = (try open(), try open())
        let pets = second.observeAll(SeveralPet.self)
        try await first.save(SeveralPet(id: 1))
        try await until { pets.values.map(\.id) == [1] }
        try await first.delete(SeveralPet(id: 1))
        try await until { pets.values.isEmpty }
    }

    @Test
    func theOtherIsToldWhichTablesChanged() async throws {
        let (first, second) = (try open(), try open())
        let before = second.changes.version
        try await first.save(SeveralVet(id: 1))
        try await until { second.changes.version > before }
        try await wait()
        // once, with just what changed
        #expect(second.changes.version == before + 1)
        #expect(second.changes.tables(changedSince: before) == ["Q_SeveralVet"])

        let next = second.changes.version
        try await first.save(SeveralPet(id: 1, toys: ["ball"]))
        try await until { second.changes.version > next }
        try await wait()
        #expect(second.changes.version == next + 1)
        #expect(second.changes.tables(changedSince: next) == ["Q_SeveralPet", "Q_SeveralPet_toys"])
    }

    @Test
    func aStoreIsntToldOfItsOwnChanges() async throws {
        let (first, other) = (try open(), try open())
        let before = first.changes.version
        try await first.save(SeveralVet(id: 1))
        try await wait()
        #expect(first.changes.version == before + 1)
        withExtendedLifetime(other) { }
    }

    @Test
    func savingAtOnce() async throws {
        let stores = [try open(), try open(), try open()]
        try await withThrowingTaskGroup(of: Void.self) { group in
            for (index, store) in stores.enumerated() {
                group.addTask {
                    for n in 0 ..< 30 {
                        try await store.save(SeveralPet(id: index * 100 + n, toys: ["\(n)"]))
                        try await store.transaction { tx in
                            try tx.save(SeveralVet(id: index * 100 + n))
                        }
                    }
                }
            }
            try await group.waitForAll()
        }
        for store in stores {
            #expect(try await store.count(of: SeveralPet.self) == 90)
            #expect(try await store.count(of: SeveralVet.self) == 90)
        }
    }

    @Test
    func openingWhileAnotherIsSaving() async throws {
        let first = try open()
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                for n in 0 ..< 50 { try await first.save(SeveralPet(id: n)) }
            }
            group.addTask {
                for _ in 0 ..< 10 {
                    let store = try Store(storing: SeveralPet.self, SeveralVet.self, location: .file(file))
                    _ = try await store.count(of: SeveralPet.self)
                }
            }
            try await group.waitForAll()
        }
        #expect(try await first.count(of: SeveralPet.self) == 50)
    }

    @Test
    func memoryStoresAreSeparate() async throws {
        let first = try Store(storing: SeveralPet.self, location: .memory)
        let second = try Store(storing: SeveralPet.self, location: .memory)
        try await first.save(SeveralPet(id: 1))
        #expect(try await second.fetchAll(SeveralPet.self).isEmpty)
    }

    @Test
    func destroyingAndOpeningAgain() async throws {
        let (first, second) = (try open(), try open())
        try await first.save(SeveralPet(id: 1))
        try await Store.destroy(at: .file(file))
        await #expect(throws: StoreError.self) { try await first.fetchAll(SeveralPet.self) }
        await #expect(throws: StoreError.self) { try await second.fetchAll(SeveralPet.self) }
        let again = try open()
        #expect(try await again.fetchAll(SeveralPet.self).isEmpty)
        try await again.save(SeveralPet(id: 2))
        #expect(try await open().fetchAll(SeveralPet.self) == [SeveralPet(id: 2)])
    }
}
