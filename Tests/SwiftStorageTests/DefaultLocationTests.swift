//
//  DefaultLocationTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import Testing
@testable import SwiftStorage

struct DefaultThing: Identifiable, Equatable { var id: Int }

struct DefaultLocationTests {

    /// Runs `body` with a temporary folder in place of Application Support.
    private func withApplicationSupport(_ body: (URL) async throws -> Void) async throws {
        try await withTemporaryFolder { folder in
            // it doesn't necessarily exist yet
            let support = folder.appending(path: "Application Support", directoryHint: .isDirectory)
            try await Store.Location.$applicationSupport.withValue(support) { try await body(support) }
        }
    }

    // MARK: - Where it is

    @Test
    func namedForTheBundle() {
        let url = Store.Location.url(in: URL(filePath: "/Support/"), bundleIdentifier: "com.example.app", processName: "App")
        #expect(url.path(percentEncoded: false) == "/Support/com.example.app/com.example.app.sqlite")
    }

    @Test(arguments: [nil, ""])
    func namedForTheProcess(_ identifier: String?) {
        let url = Store.Location.url(in: URL(filePath: "/Support/"), bundleIdentifier: identifier, processName: "my tool")
        #expect(url.path(percentEncoded: false) == "/Support/my tool/my tool.sqlite")
    }

    @Test
    func inApplicationSupport() throws {
        guard case .file(let url, nil) = Store.Location.default else {
            Issue.record("It's not a file")
            return
        }
        #expect(url.path().hasPrefix(URL.applicationSupportDirectory.path()))
        #expect(url.pathExtension == "sqlite")
        #expect(url.deletingPathExtension().lastPathComponent == url.deletingLastPathComponent().lastPathComponent)
        // asking where it would be doesn't create anything
        #expect(FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) == false)
    }

    // MARK: - Using it

    @Test
    func isTheDefault() async throws {
        try await withApplicationSupport { support in
            let expected = Store.Location.defaultURL
            #expect(expected.path().hasPrefix(support.path()))
            do {
                let store = try Store(storing: DefaultThing.self)
                guard case .file(let url, nil) = await store.location else {
                    Issue.record("It's not a file")
                    return
                }
                #expect(url == expected)
                #expect(FileManager.default.fileExists(atPath: expected.path(percentEncoded: false)))
                try await store.save(DefaultThing(id: 1))
            }
            // it's still there the next time, whichever way it's opened
            do {
                let store = try Store(schema: try Schema(DefaultThing.self))
                #expect(try await store.fetchAll(DefaultThing.self) == [DefaultThing(id: 1)])
            }
            let store = try Store(storing: DefaultThing.self, location: .default)
            #expect(try await store.fetchAll(DefaultThing.self) == [DefaultThing(id: 1)])
        }
    }

    @Test
    func onlyOneStoreCanUseIt() async throws {
        try await withApplicationSupport { _ in
            let store = try Store(storing: DefaultThing.self)
            #expect { try Store(storing: DefaultThing.self) } throws: { error in
                if case .alreadyOpen? = error as? StoreError { return true }
                return false
            }
            withExtendedLifetime(store) { }
        }
    }

    @Test
    func itsFolderCannotBeCreated() async throws {
        try await withApplicationSupport { support in
            // there's a file where the folder should be
            try Data().write(to: URL(filePath: String(support.path(percentEncoded: false).dropLast())))
            #expect(throws: StoreError.self) { try Store(storing: DefaultThing.self) }
        }
    }

    @Test
    func otherFoldersAreNotCreated() async throws {
        try await withTemporaryFolder { folder in
            let url = folder.appending(path: "missing/store.sqlite")
            #expect(throws: StoreError.self) { try Store(storing: DefaultThing.self, location: .file(url)) }
            #expect(FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path()) == false)
        }
    }
}
