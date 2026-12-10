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

    /// Keeps a file from being deleted, for as long as this exists.
    ///
    /// Every connection that a store has to the file holds onto the same one, and only lets go once it's closed. A store that's being
    /// deallocated can't be found any more, but its connections could still be writing to the file, and SQLite deletes the log when
    /// they close, which by then could be a new database's.
    final class Registration: Sendable {

        /// What can close the connections.
        struct Owners {
            weak var store: Store?
            /// Values that a live query found can keep using this after the store is gone.
            weak var snapshots: SnapshotReader?
        }

        let file: FileID
        private let owners = Mutex(Owners())

        fileprivate init(_ file: FileID) {
            self.file = file
        }

        func update(_ change: (inout Owners) -> Void) {
            owners.withLock { change(&$0) }
        }

        fileprivate var current: (store: Store?, snapshots: SnapshotReader?) {
            owners.withLock { ($0.store, $0.snapshots) }
        }
    }

    private struct WeakRegistration {
        // weak, so that whatever's using the file doesn't have to say when it's done, even if it fails to open
        weak var registration: Registration?
    }

    private static let all = Mutex<Array<WeakRegistration>>([])

    // Nothing is closed by releasing these, so it's fine while `all` is locked
    private static func registrations(of file: FileID, in all: inout Array<WeakRegistration>) -> Array<Registration> {
        all.removeAll { $0.registration == nil }
        return all.compactMap(\.registration).filter { $0.file == file }
    }

    /// How many stores have the file open, including ones that are still being opened or closed.
    static func count(of file: FileID) -> Int {
        all.withLock { registrations(of: file, in: &$0).count }
    }

    // MARK: - Opening

    /// Connects to the database at `location`, for a store. A file can't be deleted until the connection is closed.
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
                guard let file = FileID(url) else { throw SQLiteError(code: SQLITE_CANTOPEN, message: nil, handle: nil) }
                let registration = Registration(file)
                connection.registration = registration
                all.append(WeakRegistration(registration: registration))
                return connection
            }
        } catch {
            throw .init(error)
        }
    }

    // MARK: - Deleting

    /// Deletes the database at `url`, and the files SQLite keeps beside it, once every store in this process that has it open is closed.
    static func delete(_ url: URL) async throws(StoreError) {
        while true {
            // locked, so that no other store can open the file part of the way through
            let owners = try all.withLock { all throws(StoreError) -> Array<(store: Store?, snapshots: SnapshotReader?)>? in
                if let file = FileID(url) {
                    let registrations = registrations(of: file, in: &all)
                    // returned so that they're released after it's unlocked: one could be the last reference to its store, and closing
                    // a database takes a while. The registrations aren't, because that would make the file look open
                    guard registrations.isEmpty else { return registrations.map(\.current) }
                }
                try deleteFiles(url)
                return nil
            }
            guard let owners else { return }
            for owner in owners {
                await owner.store?.close()
                owner.snapshots?.close()
            }
            // one could still be opening, or finishing a read, or being deallocated
            try? await Task.sleep(for: .milliseconds(1))
        }
    }

    /// Closes the connection and deletes its database, so that it can be created again. Nothing else in this process can have it open.
    static func reset(_ connection: Connection, at url: URL) throws(StoreError) {
        guard let file = connection.registration?.file else { return }
        let isDeleted = try all.withLock { all throws(StoreError) in
            // the connection's own
            guard registrations(of: file, in: &all).count == 1 else { return false }
            connection.close()
            try deleteFiles(url)
            return true
        }
        if isDeleted == false { throw .cannotResetOpenFile(url) }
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
