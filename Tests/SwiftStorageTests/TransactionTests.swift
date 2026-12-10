//
//  TransactionTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import Synchronization
import Testing
@testable import SwiftStorage

struct TransactionAccount: Identifiable, Equatable {
    var id: String
    var balance: Int
    var isOpen = true
}
struct TransactionOwner: Identifiable, Equatable {
    var id: Int
    var account: TransactionAccount
}
struct TransactionEntry: Equatable { var text: String }

private struct TransactionFailure: Error, Equatable { var number = 0 }

struct TransactionTests {

    private let a = TransactionAccount(id: "a", balance: 100)
    private let b = TransactionAccount(id: "b", balance: 50)

    private func store(_ location: Store.Location = .memory) async throws -> Store {
        let store = try Store(storing: TransactionOwner.self, TransactionEntry.self, location: location)
        try await store.save(a, b)
        return store
    }

    // MARK: - Committing

    @Test
    func everythingIsSaved() async throws {
        let store = try await store()
        try await store.transaction { transaction in
            guard var from = try transaction.fetch(TransactionAccount.self, id: "a"),
                  var to = try transaction.fetch(TransactionAccount.self, id: "b") else { throw TransactionFailure() }
            from.balance -= 30
            to.balance += 30
            try transaction.save(from, to)
            try transaction.save(TransactionEntry(text: "moved 30"))
        }
        #expect(try await store.fetchAll(TransactionAccount.self).map(\.balance) == [70, 80])
        #expect(try await store.fetchAll(TransactionEntry.self) == [TransactionEntry(text: "moved 30")])
    }

    @Test
    func emptyTransactions() async throws {
        let store = try await store()
        let before = await store.changeVersion
        try await store.transaction { _ in }
        #expect(await store.changeVersion == before)
    }

    @Test
    func resultsAreReturned() async throws {
        let store = try await store()
        let total = try await store.transaction { try $0.fetchAll(TransactionAccount.self).reduce(0) { $0 + $1.balance } }
        #expect(total == 150)
        let accounts = try await store.transaction { try $0.fetchAll(TransactionAccount.self) }
        #expect(accounts == [a, b])
    }

    @Test
    func resultsDoNotHaveToBeSendable() async throws {
        let store = try Store(storing: LiveUnsendable.self, location: .memory)
        try await store.save(LiveUnsendable(id: 4))
        let values = try await store.transaction { transaction in try transaction.fetchAll(LiveUnsendable.self) }
        #expect(values.map(\.id) == [4])
        let value = try await store.transaction { transaction in try transaction.fetch(LiveUnsendable.self, id: 4) }
        #expect(value?.id == 4)
    }

    @Test
    func transactionsFollowEachOther() async throws {
        let store = try await store()
        try await withThrowingTaskGroup { group in
            for _ in 0 ..< 50 {
                group.addTask {
                    try await store.transaction { transaction in
                        var account = try transaction.fetch(TransactionAccount.self, id: "a")!
                        account.balance += 1
                        try transaction.save(account)
                    }
                }
            }
            try await group.waitForAll()
        }
        #expect(try await store.fetch(TransactionAccount.self, id: "a")?.balance == 150)
    }

    @MainActor @Test
    func fromAnActor() async throws {
        let store = try await store()
        var bonus = 5
        bonus += 1
        let amount = bonus
        try await store.transaction { transaction in
            #expect(Thread.isMainThread == false)
            try transaction.update(TransactionAccount.self, where: { $0.isOpen }) { $0.balance += amount }
        }
        #expect(try await store.fetchAll(TransactionAccount.self).map(\.balance) == [106, 56])
    }

    // MARK: - Rolling back

    @Test
    func errorsUndoEverything() async throws {
        let store = try await store()
        await #expect {
            try await store.transaction { transaction in
                try transaction.save(TransactionAccount(id: "c", balance: 1), TransactionEntry(text: "x"))
                try transaction.delete(a)
                try transaction.update(TransactionAccount.self, where: { $0.id == "b" }) { $0.balance = 0 }
                throw TransactionFailure(number: 3)
            }
        } throws: { error in
            if case .unknown(let error)? = error as? StoreError { return error as? TransactionFailure == TransactionFailure(number: 3) }
            return false
        }
        #expect(try await store.fetchAll(TransactionAccount.self) == [a, b])
        #expect(try await store.count(of: TransactionEntry.self) == 0)
        // and the store still works
        try await store.transaction { try $0.save(TransactionEntry(text: "y")) }
        #expect(try await store.count(of: TransactionEntry.self) == 1)
    }

    @Test
    func storeErrorsAreNotWrapped() async throws {
        let store = try await store()
        await #expect { try await store.transaction { try $0.save(a, SaveShelf(id: 1, labels: [])) } } throws: { error in
            if case .typeNotPartOfSchema(let type)? = error as? StoreError { return isEqual(type, SaveShelf.self) }
            return false
        }
    }

    @Test
    func caughtErrorsOnlyUndoTheirOwnChanges() async throws {
        let store = try await store()
        try await store.save(TransactionOwner(id: 1, account: a))

        try await store.transaction { transaction in
            try transaction.save(TransactionEntry(text: "before"))
            // the owner requires it, which is discovered after it's deleted
            #expect(throws: StoreError.self) { try transaction.delete(a) }
            #expect(throws: StoreError.self) { try transaction.delete(TransactionAccount.self) { $0.balance > 0 } }
            #expect(try transaction.count(of: TransactionAccount.self) == 2)
            #expect(throws: StoreError.self) {
                try transaction.update(TransactionOwner.self, where: { $0.id == 1 }) { $0.id = 2 }
            }
            try transaction.save(TransactionEntry(text: "after"))
        }
        #expect(try await store.fetchAll(TransactionEntry.self).map(\.text) == ["before", "after"])
        #expect(try await store.fetchAll(TransactionAccount.self) == [a, b])
        #expect(try await store.fetchAll(TransactionOwner.self) == [TransactionOwner(id: 1, account: a)])
    }

    @Test
    func sqliteEndingTheTransaction() async throws {
        let store = try await store()
        _ = try await store.rows("""
            CREATE TEMP TRIGGER boom BEFORE INSERT ON Q_TransactionEntry WHEN NEW.text = 'boom' BEGIN SELECT RAISE(ROLLBACK, 'boom'); END
            """)
        await #expect(throws: StoreError.self) {
            try await store.transaction { transaction in
                try transaction.save(TransactionAccount(id: "c", balance: 1))
                #expect(throws: StoreError.self) { try transaction.save(TransactionEntry(text: "boom")) }
                // there's no transaction any more, so this can't be saved as part of it
                #expect(throws: StoreError.self) { try transaction.save(TransactionEntry(text: "after")) }
            }
        }
        #expect(try await store.fetchAll(TransactionAccount.self) == [a, b])
        #expect(try await store.count(of: TransactionEntry.self) == 0)
        try await store.save(TransactionEntry(text: "works"))
        #expect(try await store.count(of: TransactionEntry.self) == 1)
    }

    @Test
    func rolledBackFilesAreUnchanged() async throws {
        try await withTemporaryFolder { folder in
            let url = folder.appending(path: "store.db")
            do {
                let store = try await store(.file(url))
                try? await store.transaction { transaction in
                    try transaction.deleteAll(TransactionAccount.self)
                    throw TransactionFailure()
                }
                try await store.transaction { try $0.save(TransactionEntry(text: "kept")) }
            }
            let reopened = try Store(storing: TransactionOwner.self, TransactionEntry.self, location: .file(url))
            #expect(try await reopened.fetchAll(TransactionAccount.self) == [a, b])
            #expect(try await reopened.fetchAll(TransactionEntry.self).map(\.text) == ["kept"])
        }
    }

    // MARK: - Everything it can do

    @Test
    func readsSeeItsOwnWrites() async throws {
        let store = try await store()
        try await store.transaction { transaction in
            let c = TransactionAccount(id: "c", balance: 10, isOpen: false)
            try transaction.save(c)

            #expect(try transaction.fetchAll(TransactionAccount.self) == [a, b, c])
            #expect(try transaction.fetchAll(TransactionAccount.self, sort: { $0.balance.ascending() }, limit: 1, offset: 1) == [b])
            #expect(try transaction.fetch(TransactionAccount.self) { $0.balance < 60 } == [b, c])
            #expect(try transaction.fetch(TransactionAccount.self, sort: { $0.id.descending() }, limit: 1) { $0.isOpen } == [b])
            #expect(try transaction.fetch(matching: Filter<TransactionAccount> { $0.id == "c" }) == [c])
            #expect(try transaction.fetch(Query(TransactionAccount.self, offset: 2)) == [c])
            #expect(try transaction.fetch(TransactionAccount.self, id: "c") == c)
            #expect(try transaction.fetch(TransactionAccount.self, id: "d") == nil)
            #expect(try transaction.fetch(TransactionAccount.self, ids: ["c", "d", "a"]) == [c, a])

            #expect(try transaction.first(TransactionAccount.self) == a)
            #expect(try transaction.first(TransactionAccount.self) { $0.balance.ascending() } == c)
            #expect(try transaction.first(TransactionAccount.self, where: { $0.balance < 100 }) == b)
            #expect(try transaction.first(TransactionAccount.self, where: { $0.isOpen }) == a)
            #expect(try transaction.first(matching: Filter<TransactionAccount> { $0.id == "c" }) == c)

            #expect(try transaction.count(of: TransactionAccount.self) == 3)
            #expect(try transaction.count(of: TransactionAccount.self) { $0.balance < 60 } == 2)
            #expect(try transaction.count(of: TransactionAccount.self) { $0.isOpen } == 2)
            #expect(try transaction.count(Query(TransactionAccount.self, offset: 1)) == 2)
            #expect(try transaction.exists(TransactionEntry.self) == false)
            #expect(try transaction.exists(TransactionAccount.self) { $0.id == "c" })
            #expect(try transaction.exists(TransactionAccount.self) { $0.isOpen })
            #expect(try transaction.exists(Query(TransactionAccount.self, offset: 3)) == false)
        }
    }

    @Test
    func deleting() async throws {
        let store = try await store()
        try await store.transaction { transaction in
            for n in 1 ... 6 { try transaction.save(TransactionAccount(id: "\(n)", balance: n, isOpen: n == 6)) }
            try transaction.delete(a, b)
            #expect(try transaction.delete(TransactionAccount.self) { $0.balance == 1 } == 1)
            #expect(try transaction.delete(TransactionAccount.self) { $0.isOpen } == 1)
            #expect(try transaction.delete(matching: Filter<TransactionAccount> { $0.id == "2" }) == 1)
            #expect(try transaction.deleteAll(TransactionAccount.self) { $0.id == "3" } == 1)
            #expect(try transaction.deleteAll(TransactionAccount.self) { $0.isOpen } == 0)
            #expect(try transaction.deleteAll(Query(TransactionAccount.self, limit: 1)) == 1)
            #expect(try transaction.fetchAll(TransactionAccount.self).map(\.id) == ["5"])
            #expect(try transaction.deleteAll(matching: Filter<TransactionAccount> { $0.id == "x" }) == 0)
            #expect(try transaction.deleteAll(TransactionAccount.self) == 1)
        }
        #expect(try await store.count(of: TransactionAccount.self) == 0)
    }

    @Test
    func updating() async throws {
        let store = try await store()
        let updated = try await store.transaction { transaction in
            var updated = Array<Int>()
            updated.append(try transaction.update(TransactionAccount.self, where: { $0.balance > 60 }) { $0.isOpen = false })
            updated.append(try transaction.update(TransactionAccount.self, where: { $0.isOpen }) { $0.balance = 7 })
            updated.append(try transaction.update(matching: Filter<TransactionAccount> { $0.id == "a" }) { $0.balance = 8 })
            return updated
        }
        #expect(updated == [1, 1, 1])
        #expect(try await store.fetchAll(TransactionAccount.self).map(\.balance) == [8, 7])
    }

    // MARK: - Observing

    @Test
    func changesAreReportedOnceAtTheEnd() async throws {
        let store = try await store()
        let before = await store.changeVersion
        try await store.transaction { transaction in
            for n in 0 ..< 10 { try transaction.save(TransactionEntry(text: "\(n)")) }
            try transaction.delete(b)
        }
        #expect(await store.changeVersion == before + 1)
    }

    @Test
    func rollingBackReportsNothing() async throws {
        let store = try await store()
        let before = await store.changeVersion
        try? await store.transaction { transaction in
            try transaction.save(TransactionEntry(text: "x"))
            try transaction.delete(b)
            throw TransactionFailure()
        }
        #expect(await store.changeVersion == before)
        // and what was rolled back isn't reported by the next commit either
        try await store.save(TransactionEntry(text: "y"))
        #expect(await store.changeVersion == before + 1)
    }

    @MainActor @Test
    func queriesUpdateOnce() async throws {
        let store = try await store()
        let query = store.observeAll(TransactionAccount.self)
        try await store.settle()

        let changes = ChangeCounter()
        changes.track { _ = query.values }
        try await store.transaction { transaction in
            try transaction.save(TransactionAccount(id: "c", balance: 1))
            try transaction.save(TransactionAccount(id: "d", balance: 1))
        }
        try await until { query.values.count == 4 }
        #expect(changes.count == 1)
        try await store.settle()

        let unchanged = ChangeCounter()
        unchanged.track { _ = query.values }
        try? await store.transaction { transaction in
            try transaction.deleteAll(TransactionAccount.self)
            throw TransactionFailure()
        }
        // it's still waiting, because nothing changed
        #expect(await store.waiterCount == 1)
        #expect(unchanged.count == 0)
        #expect(query.values.count == 4)
    }
}
