//
//  OpenFiles.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import SQLite3
import Synchronization

/// Which file it is, however its path is written.
internal struct FileID: Hashable, Sendable {
    private let device: dev_t
    private let number: ino_t

    /// `nil` if there's no file at `url`.
    init?(_ url: URL) {
        var info = stat()
        guard stat(url.path(percentEncoded: false), &info) == 0 else { return nil }
        self.device = info.st_dev
        self.number = info.st_ino
    }

    /// The notice that's posted when the file changes, which is the same in every process.
    var noticeName: String { "SwiftStorage.\(device).\(number)" }
}

/// The database files that this process's stores have open. Any number of stores can have the same file open,
/// and this is how they find each other.
internal enum OpenFiles {

    private struct WeakStore {
        weak var store: Store?
        // so that it can be found without a strong reference, which could turn out to be the store's last
        let id: ObjectIdentifier

        init(_ store: Store) {
            self.store = store
            self.id = ObjectIdentifier(store)
        }
    }

    private struct Entry {
        /// How many stores are being opened, which can't be closed yet.
        var opening = 0
        var stores = Array<WeakStore>()

        /// The stores that still exist; the rest are forgotten.
        ///
        /// Don't release these while `all` is locked: one could be the last reference to its store, and closing a database takes a while.
        mutating func liveStores() -> Array<Store> {
            let live = stores.compactMap(\.store)
            stores = live.map { WeakStore($0) }
            return live
        }
    }

    private static let all = Mutex<Dictionary<FileID, Entry>>([:])

    /// How many stores are in the middle of opening the file.
    static func openingCount(of id: FileID) -> Int {
        all.withLock { $0[id]?.opening ?? 0 }
    }

    private static func update(_ id: FileID, _ change: (inout Entry) -> Void) {
        // returned from the closure so that they're released after it's unlocked
        _ = all.withLock { all -> Array<Store> in
            var entry = all[id] ?? Entry()
            change(&entry)
            let stores = entry.liveStores()
            all[id] = entry.opening == 0 && stores.isEmpty ? nil : entry
            return stores
        }
    }

    // MARK: - Opening

    /// A connection that a store is being opened with. Until a store owns it, nothing can delete its file.
    ///
    /// If no store ever does, because something went wrong, the connection is closed.
    struct Opening: ~Copyable {
        let connection: Connection
        /// `nil` if it's in memory.
        let file: FileID?
        /// Whether the database had to be deleted and started over.
        var wasReset = false
        private var isOwned = false

        fileprivate init(connection: Connection, file: FileID?) {
            self.connection = connection
            self.file = file
        }

        /// Lets `store` be found by whatever deletes the file. That could close it right away on another thread, so it has to be completely set up.
        consuming func finish(ownedBy store: Store) {
            isOwned = true
            guard let file else { return }
            // at the same time, so that there's never a moment when the file seems not to be open
            OpenFiles.update(file) {
                $0.opening -= 1
                $0.stores.append(WeakStore(store))
            }
        }

        deinit {
            guard isOwned == false else { return }
            // first, because the file could be deleted as soon as this isn't counted
            connection.close()
            if let file { OpenFiles.update(file) { $0.opening -= 1 } }
        }
    }

    /// Connects to the database at `location`, for a store.
    static func connect(to location: Store.Location, hooks: StatementHooks? = nil) throws(StoreError) -> sending Opening {
        do {
            guard case .file(let url, _) = location else {
                return Opening(connection: try Connection(location: location, hooks: hooks), file: nil)
            }

            // it's nobody else's job to make this one's folder
            if url == Store.Location.defaultURL {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            }

            // locked until the file is open: a new file can't be identified before then, and it mustn't be deleted part of the way through
            return try all.withLock { all in
                let connection = try Connection(location: location, hooks: hooks)
                guard let id = FileID(url) else { throw SQLiteError(code: SQLITE_CANTOPEN, message: nil, handle: nil) }
                all[id, default: Entry()].opening += 1
                return Opening(connection: connection, file: id)
            }
        } catch {
            throw .init(error)
        }
    }

    /// Called once `store` has closed its connection, so that the file can be deleted.
    static func remove(_ store: Store, from file: FileID) {
        update(file) { $0.stores.removeAll { $0.id == ObjectIdentifier(store) } }
    }

    // MARK: - Deleting

    /// Deletes the database at `url`, and the files SQLite keeps beside it, once every store in this process that has it open is closed.
    static func delete(_ url: URL) async throws(StoreError) {
        while true {
            // locked, so that no other store can open the file part of the way through
            let (deleted, stores) = try all.withLock { all throws(StoreError) -> (Bool, Array<Store>) in
                if let id = FileID(url) {
                    let stores = all[id]?.liveStores() ?? []
                    guard stores.isEmpty, all[id]?.opening ?? 0 == 0 else { return (false, stores) }
                    all[id] = nil
                }
                try deleteFiles(url)
                return (true, [])
            }
            if deleted { return }
            for store in stores { await store.close() }
            // a store that's still being opened
            if stores.isEmpty { try? await Task.sleep(for: .milliseconds(1)) }
        }
    }

    /// Closes the connection and deletes its database, so that it can be created again. Nothing else in this process can have it open.
    static func reset(_ opening: consuming Opening, at url: URL) throws(StoreError) {
        guard let file = opening.file else { return }
        let connection = opening.connection
        let (deleted, _) = try all.withLock { all throws(StoreError) -> (Bool, Array<Store>) in
            let stores = all[file]?.liveStores() ?? []
            guard stores.isEmpty, all[file]?.opening == 1 else { return (false, stores) }
            connection.close()
            try deleteFiles(url)
            return (true, [])
        }
        if deleted == false { throw .cannotResetOpenFile(url) }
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
}
