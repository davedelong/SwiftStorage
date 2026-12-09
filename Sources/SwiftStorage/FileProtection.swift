//
//  FileProtection.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import SQLite3

extension Store {

    /// When a store's files can be used, on a device that's locked with a passcode.
    ///
    /// While they can't be, using the store throws `StoreError.fileProtected`. That includes anything an app does in the background,
    /// and its extensions, such as widgets. Observed queries don't find out about changes until later, and may have that error in the meantime.
    public enum FileProtection: Sendable, CaseIterable {

        /// Only while the device is unlocked. They're unavailable shortly after it's locked, even to a store that's already open.
        case complete

        /// While the device is unlocked, or for as long as the store's been open since it was. A store can't be opened while it's locked.
        ///
        /// A store opens some of its files as it needs them, so reading can fail while it's locked too.
        case completeUnlessOpen

        /// Once the device has been unlocked for the first time since it started up. This is what most files are unless you choose something else.
        case completeUntilFirstUserAuthentication

        /// Always.
        // if this were named `none`, then passing it as an optional would mean nil
        case unprotected

        /// The flag that makes SQLite create files this way.
        internal var openFlag: Int32 {
            switch self {
                case .complete: return SQLITE_OPEN_FILEPROTECTION_COMPLETE
                case .completeUnlessOpen: return SQLITE_OPEN_FILEPROTECTION_COMPLETEUNLESSOPEN
                case .completeUntilFirstUserAuthentication: return SQLITE_OPEN_FILEPROTECTION_COMPLETEUNTILFIRSTUSERAUTHENTICATION
                case .unprotected: return SQLITE_OPEN_FILEPROTECTION_NONE
            }
        }

        internal var type: FileProtectionType {
            switch self {
                case .complete: return .complete
                case .completeUnlessOpen: return .completeUnlessOpen
                case .completeUntilFirstUserAuthentication: return .completeUntilFirstUserAuthentication
                case .unprotected: return .none
            }
        }

        /// Changes the files of a database that already exist, which SQLite doesn't.
        internal func apply(to database: URL) throws {
            let manager = FileManager.default
            for suffix in ["", "-wal", "-journal", "-shm"] {
                let path = database.path(percentEncoded: false) + suffix
                // this is mapped into memory, so it would crash if it became unavailable. It doesn't have any values in it.
                // SQLite does the same thing
                let type = suffix == "-shm" && self == .complete ? FileProtectionType.completeUntilFirstUserAuthentication : self.type
                // it's nil if there's no such file, or it's not on a volume with file protection
                guard let current = try? manager.attributesOfItem(atPath: path)[.protectionKey] as? FileProtectionType, current != type else { continue }
                do {
                    try manager.setAttributes([.protectionKey: type], ofItemAtPath: path)
                } catch where manager.fileExists(atPath: path) == false {
                    // another process has just finished with it
                    continue
                }
            }
        }
    }
}
