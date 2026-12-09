//
//  OpenFile.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import SQLite3
import Synchronization

/// A database file that a `Store` has open, which keeps any other store in the process from opening it.
/// The file can be opened again once this is deallocated.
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

    private static let all = Mutex<Set<ID>>([])

    private let id: ID

    private init(id: ID) {
        self.id = id
    }

    /// The notice that's posted when the file changes, which is the same in every process.
    var noticeName: String { "SwiftStorage.\(id.device).\(id.number)" }

    deinit {
        _ = OpenFile.all.withLock { $0.remove(id) }
    }

    /// A connection to the database at `location`, for a store. Throws if another store already has it open.
    static func connect(to location: Store.Location) throws(StoreError) -> sending Connection {
        do {
            guard case .file(let url, _) = location else { return try Connection(location: location) }

            // it's nobody else's job to make this one's folder
            if url == Store.Location.defaultURL {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            }

            // locked until the file is open: a new file can't be identified before then, and two stores could be creating it at once
            return try all.withLock { open in
                if let id = ID(url), open.contains(id) { throw StoreError.alreadyOpen(url) }

                let connection = try Connection(location: location)
                guard let id = ID(url) else { throw SQLiteError(code: SQLITE_CANTOPEN, message: nil, handle: nil) }
                open.insert(id)
                connection.file = OpenFile(id: id)
                return connection
            }
        } catch {
            throw .init(error)
        }
    }
}
