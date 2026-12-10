//
//  OpenFile.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import SQLite3
import Synchronization

/// A database file that a `Store` has open. Any number of stores in the process can have the same file open,
/// and this is how they find each other, however the file's path is written.
internal final class OpenFile: Sendable {

    /// Which file it is, however its path is written.
    private struct ID: Hashable {
        let device: dev_t
        let number: ino_t

        /// `nil` if there's no file at `url`.
        init?(_ url: URL) {
            var info = stat()
            guard stat(url.path(percentEncoded: false), &info) == 0 else { return nil }
            self.device = info.st_dev
            self.number = info.st_ino
        }
    }

    /// One of the ways a file is open. It's not the `OpenFile` itself, which mustn't be released while `all` is locked.
    private final class Member: Sendable {
        private struct WeakStore {
            weak var store: Store?
        }
        private let owner = Mutex(WeakStore())

        var store: Store? {
            get { owner.withLock { $0.store } }
            set { owner.withLock { $0.store = newValue } }
        }
    }

    /// The files that are open, and the ways each of them is.
    private static let all = Mutex<Dictionary<ID, Array<Member>>>([:])

    private let id: ID
    private let member = Member()

    private init(id: ID) {
        self.id = id
    }

    /// The notice that's posted when the file changes, which is the same in every process.
    var noticeName: String { "SwiftStorage.\(id.device).\(id.number)" }

    /// The store that has the file open this way.
    var store: Store? {
        get { member.store }
        set { member.store = newValue }
    }

    deinit {
        OpenFile.all.withLock { [id, member] all in
            all[id]?.removeAll { $0 === member }
            if all[id]?.isEmpty == true { all[id] = nil }
        }
    }

    /// The stores in this process that have the database at `url` open.
    private static func stores(at url: URL) -> Array<Store> {
        let members = all.withLock { all in ID(url).flatMap { all[$0] } ?? [] }
        return members.compactMap(\.store)
    }

    /// Deletes the database at `url`, and the files SQLite keeps beside it, once every store in this process that has it open is closed.
    static func delete(_ url: URL) async throws(StoreError) {
        while true {
            for store in stores(at: url) { await store.close() }
            // locked, so that no other store can open the file part of the way through
            let deleted = try all.withLock { all throws(StoreError) -> Bool in
                // another store could have opened it in the meantime
                if let id = ID(url), all[id]?.isEmpty == false { return false }
                try deleteFiles(url)
                return true
            }
            if deleted { return }
            // a store that's still being opened
            try? await Task.sleep(for: .milliseconds(1))
        }
    }

    /// Closes `connection` and deletes its database, so that it can be created again. Nothing else in this process can have it open.
    static func reset(_ connection: Connection, at url: URL) throws(StoreError) {
        let own = connection.file?.member
        let others = all.withLock { all in ID(url).flatMap { all[$0] }?.contains { $0 !== own } ?? false }
        if others { throw .cannotResetOpenFile(url) }
        connection.close()
        connection.file = nil
        try all.withLock { all throws(StoreError) in
            // another store could have opened it in the meantime
            if let id = ID(url), all[id]?.isEmpty == false { throw .cannotResetOpenFile(url) }
            try deleteFiles(url)
        }
    }

    private static func deleteFiles(_ url: URL) throws(StoreError) {
        let path = url.path(percentEncoded: false)
        // the database last: a journal left without it could be mistaken for a new database's
        for suffix in ["-journal", "-wal", "-shm", ""] {
            do {
                try FileManager.default.removeItem(atPath: path + suffix)
            } catch CocoaError.fileNoSuchFile {
                continue
            } catch {
                throw StoreError(error)
            }
        }
    }

    /// A connection to the database at `location`, for a store.
    static func connect(to location: Store.Location, hooks: StatementHooks? = nil) throws(StoreError) -> sending Connection {
        do {
            guard case .file(let url, _) = location else { return try Connection(location: location, hooks: hooks) }

            // it's nobody else's job to make this one's folder
            if url == Store.Location.defaultURL {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            }

            // locked until the file is open: a new file can't be identified before then, and it mustn't be deleted part of the way through
            return try all.withLock { all in
                let connection = try Connection(location: location, hooks: hooks)
                guard let id = ID(url) else { throw SQLiteError(code: SQLITE_CANTOPEN, message: nil, handle: nil) }
                let file = OpenFile(id: id)
                all[id, default: []].append(file.member)
                connection.file = file
                return connection
            }
        } catch {
            throw .init(error)
        }
    }
}
