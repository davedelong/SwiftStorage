//
//  FileProtection.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import SQLite3

extension FileProtectionType {
    
    static var knownCases: Array<Self> {
        [.complete, .completeUnlessOpen, .completeUntilFirstUserAuthentication, .none]
    }
    
    internal var openFlag: Int32 {
        switch self {
            case .complete: return SQLITE_OPEN_FILEPROTECTION_COMPLETE
            case .completeUnlessOpen: return SQLITE_OPEN_FILEPROTECTION_COMPLETEUNLESSOPEN
            case .completeUntilFirstUserAuthentication: return SQLITE_OPEN_FILEPROTECTION_COMPLETEUNTILFIRSTUSERAUTHENTICATION
            case .none: return SQLITE_OPEN_FILEPROTECTION_NONE
            default: return SQLITE_OPEN_FILEPROTECTION_NONE
        }
    }
    
    /// Changes the files of a database that already exist, which SQLite doesn't.
    internal func apply(to database: URL) throws {
        let manager = FileManager.default
        for suffix in ["", "-wal", "-journal", "-shm"] {
            let path = database.path(percentEncoded: false) + suffix
            // this is mapped into memory, so it would crash if it became unavailable. It doesn't have any values in it.
            // SQLite does the same thing
            let type = suffix == "-shm" && self == .complete ? .completeUntilFirstUserAuthentication : self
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
