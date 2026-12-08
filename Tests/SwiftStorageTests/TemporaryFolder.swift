//
//  TemporaryFolder.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import Testing

/// Runs `body` with a new folder, and deletes it once nothing in it is open.
///
/// SQLite complains when an open database is deleted. A store can stay open for a moment after a test is done with it, because
/// its live queries stop asynchronously. If it stays open for longer than that, something leaked, and the test fails.
func withTemporaryFolder(isolation: isolated (any Actor)? = #isolation, sourceLocation: SourceLocation = #_sourceLocation,
                         _ body: (URL) async throws -> Void) async throws {
    let name = UUID().uuidString
    let folder = FileManager.default.temporaryDirectory.appending(path: name, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }

    let result: Result<Void, any Error>
    do {
        result = .success(try await body(folder))
    } catch {
        result = .failure(error)
    }
    try? await until("A database was never closed", sourceLocation: sourceLocation) { try hasOpenFile(in: name) == false }
    try result.get()
}

/// Whether this process has a file open in a folder called `name`.
private func hasOpenFile(in name: String) throws -> Bool {
    try FileManager.default.contentsOfDirectory(atPath: "/dev/fd").lazy.compactMap { Int32($0) }.contains { descriptor in
        withUnsafeTemporaryAllocation(of: CChar.self, capacity: Int(MAXPATHLEN)) { path in
            fcntl(descriptor, F_GETPATH, path.baseAddress!) != -1 && String(cString: path.baseAddress!).contains("/\(name)/")
        }
    }
}

/// Gives each of a suite's tests its own `TemporaryFolder.current`.
struct TemporaryFolder: SuiteTrait, TestTrait, TestScoping {

    @TaskLocal static var current: URL?

    var isRecursive: Bool { true }

    func provideScope(for test: Test, testCase: Test.Case?, performing function: @concurrent @Sendable () async throws -> Void) async throws {
        // only around the tests themselves
        guard testCase != nil else { return try await function() }
        try await withTemporaryFolder { folder in
            try await TemporaryFolder.$current.withValue(folder) { try await function() }
        }
    }
}

extension Trait where Self == TemporaryFolder {
    static var temporaryFolder: Self { TemporaryFolder() }
}
