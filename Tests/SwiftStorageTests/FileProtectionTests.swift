//
//  FileProtectionTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import SQLite3
import Testing
@testable import SwiftStorage

struct ProtectedThing: Identifiable, Equatable { var id: Int }

private typealias Protection = Store.FileProtection

private let flagMask: Int32 = 0x00700000

extension Store {
    fileprivate var writerFlags: Int32 { connection.openFlags }
    fileprivate func snapshotFlags() throws -> Array<Int32> {
        let pin = try connection.transaction(deferred: true) { executor in
            _ = try executor.query("SELECT count(*) FROM Q_ProtectedThing")
            return try snapshots.pin(executor)
        }
        return withExtendedLifetime(pin) { snapshots.reader?.openFlags ?? [] }
    }
}

@Suite(.temporaryFolder)
struct FileProtectionTests {

    private let file: URL

    init() throws {
        file = try #require(TemporaryFolder.current).appending(path: "store.db")
    }

    private func open(_ protection: Store.FileProtection?) async throws -> Store {
        let store = try Store(storing: ProtectedThing.self, location: .file(file, protection: protection))
        // so that there's a write-ahead log
        try await store.save(ProtectedThing(id: .random(in: 0 ... .max)))
        return store
    }

    private func type(_ suffix: String = "") throws -> FileProtectionType? {
        try FileManager.default.attributesOfItem(atPath: file.path(percentEncoded: false) + suffix)[.protectionKey] as? FileProtectionType
    }

    /// Whether files here can be protected. Not every kind of volume, or computer, can do that.
    private func isSupported() throws -> Bool {
        let test = file.deletingLastPathComponent().appending(path: "test")
        try Data().write(to: test)
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: test.path(percentEncoded: false))
        return try FileManager.default.attributesOfItem(atPath: test.path(percentEncoded: false))[.protectionKey] as? FileProtectionType == .complete
    }

    // MARK: - Opening

    @Test(arguments: Store.FileProtection.allCases)
    func everyConnectionIsProtected(_ protection: Store.FileProtection) async throws {
        let expected: Int32 = switch protection {
            case .complete: 0x00100000
            case .completeUnlessOpen: 0x00200000
            case .completeUntilFirstUserAuthentication: 0x00300000
            case .unprotected: 0x00400000
        }
        let store = try await open(protection)
        #expect(await store.writerFlags & flagMask == expected)
        let readers = try #require(store.readers)
        #expect(try await readers.read { $0.openFlags } & flagMask == expected)
        #expect(try await store.snapshotFlags().map { $0 & flagMask } == [expected, expected])
        #expect(try await store.count(of: ProtectedThing.self) == 1)
    }

    @Test
    func connectionsWithoutAPreference() async throws {
        let store = try await open(nil)
        #expect(await store.writerFlags & flagMask == 0)
        #expect(try await store.readers?.read { $0.openFlags & flagMask } == 0)
        #expect(try await store.snapshotFlags().map { $0 & flagMask } == [0, 0])
        let memory = try Store(storing: ProtectedThing.self, location: .memory)
        #expect(await memory.writerFlags & flagMask == 0)
    }

    // MARK: - Files

    // a Mac can't have files with none
    @Test(arguments: [Store.FileProtection.complete, .completeUnlessOpen, .completeUntilFirstUserAuthentication])
    func newFiles(_ protection: Store.FileProtection) async throws {
        guard try isSupported() else { return }
        let store = try await open(protection)
        #expect(try type() == protection.type)
        #expect(try type("-wal") == protection.type)
        // it can't be completely protected, since it's mapped into memory
        #expect(try type("-shm") == (protection == .complete ? .completeUntilFirstUserAuthentication : protection.type))
        withExtendedLifetime(store) { }
    }

    @Test
    func changingIt() async throws {
        guard try isSupported() else { return }
        for protection in [nil, .complete, .completeUnlessOpen, .completeUntilFirstUserAuthentication, .complete] as Array<Store.FileProtection?> {
            let store = try await open(protection)
            if let protection {
                #expect(try type() == protection.type)
                #expect(try type("-wal") == protection.type)
            }
            withExtendedLifetime(store) { }
        }
        // no preference, so it's left alone
        let store = try await open(nil)
        #expect(try type() == .complete)
        #expect(try await store.count(of: ProtectedThing.self) == 6)
    }

    @Test
    func changingFilesThatAreInUse() async throws {
        guard try isSupported() else { return }
        let store = try await open(.completeUntilFirstUserAuthentication)
        try Protection.complete.apply(to: file)
        #expect(try type() == .complete)
        #expect(try type("-wal") == .complete)
        #expect(try type("-shm") == .completeUntilFirstUserAuthentication)
        try await store.save(ProtectedThing(id: 1))
        #expect(try await store.count(of: ProtectedThing.self) == 2)
    }

    @Test
    func filesThatDoNotExist() throws {
        try Protection.complete.apply(to: file)
        #expect(FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) == false)
    }

    @Test
    func theDefaultLocation() async throws {
        guard case .file(let url, .complete) = Store.Location.default(protection: .complete), case .file(url, nil) = Store.Location.default else {
            Issue.record("They should be the same file")
            return
        }
        try await Store.Location.$applicationSupport.withValue(file.deletingLastPathComponent()) {
            let store = try Store(storing: ProtectedThing.self, location: .default(protection: .completeUnlessOpen))
            #expect(await store.writerFlags & flagMask == SQLITE_OPEN_FILEPROTECTION_COMPLETEUNLESSOPEN)
            #expect(FileManager.default.fileExists(atPath: Store.Location.defaultURL.path(percentEncoded: false)))
        }
    }

    // MARK: - Errors

    private func isProtected(_ error: SQLiteError) -> Bool {
        if case .fileProtected(file) = StoreError(error) { return true }
        return false
    }

    @Test
    func errorsFromAProtectedFile() {
        // a Mac's files can't be made unavailable, so this is what it would look like if they were
        let denied = SQLiteError(code: SQLITE_AUTH, message: nil, handle: nil)
        #expect(isProtected(denied.checkingProtection(of: file)))
        #expect(isProtected(denied.checkingProtection(of: nil)) == false)
        let busy = SQLiteError(code: SQLITE_BUSY, message: nil, handle: nil)
        #expect(isProtected(busy.checkingProtection(of: file)) == false)
        let full = SQLiteError(code: SQLITE_IOERR, message: nil, handle: nil)
        #expect(isProtected(full.checkingProtection(of: file)) == false)

        func changing(_ code: POSIXErrorCode) -> SQLiteError {
            SQLiteError(protecting: file, CocoaError(.fileWriteNoPermission, userInfo: [NSUnderlyingErrorKey: POSIXError(code)]))
        }
        #expect(isProtected(changing(.EPERM)))
        #expect(isProtected(changing(.ENOSPC)) == false)
    }

    @Test
    func otherProblemsOpeningAFile() throws {
        let missing = file.appending(path: "folder/store.db")
        do {
            _ = try Store(storing: ProtectedThing.self, location: .file(missing, protection: .complete))
            Issue.record("It shouldn't exist")
        } catch StoreError.sqlite(let error) {
            #expect(error.code & 0xff == SQLITE_CANTOPEN)
        }
    }
}
