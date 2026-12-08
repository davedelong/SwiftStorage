//
//  FilterRegex.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

import SQLite3

/// A regex captured by a filter, which SQLite's `REGEXP` operator runs against a column's text.
///
/// It's bound to the statement as a pointer, because a `Regex` can't be turned back into a pattern.
//
// Unchecked because `Regex` isn't Sendable: one made with RegexBuilder can hold arbitrary closures.
// Matching doesn't mutate it, so that only matters for closures with state, which the public methods warn about.
internal final class FilterRegex: @unchecked Sendable {

    enum Match: Sendable {
        case anywhere, prefix, whole
    }

    let match: Match
    private let test: (String) throws -> Bool

    init(_ component: some RegexComponent, match: Match) {
        let regex = component.regex
        self.match = match
        switch match {
            case .anywhere: test = { try regex.firstMatch(in: $0) != nil }
            case .prefix: test = { try regex.prefixMatch(in: $0) != nil }
            case .whole: test = { try regex.wholeMatch(in: $0) != nil }
        }
    }

    func matches(_ text: String) throws -> Bool { try test(text) }
}

// By identity: regexes can't be compared.
extension FilterRegex: Hashable {
    static func == (lhs: FilterRegex, rhs: FilterRegex) -> Bool { lhs === rhs }
    func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}

// MARK: - SQLite

extension FilterRegex {

    // SQLite only hands a pointer back to code that knows its type name; it keeps this string without copying it
    private static let pointerType: StaticString = "SwiftStorage.FilterRegex"

    private static var pointerTypeName: UnsafePointer<CChar> {
        UnsafeRawPointer(pointerType.utf8Start).assumingMemoryBound(to: CChar.self)
    }

    /// The statement keeps the regex alive until it's finalized.
    func bind(to statement: OpaquePointer, at index: Int32) -> Int32 {
        // SQLite calls the destructor even when binding fails
        sqlite3_bind_pointer(statement, index, Unmanaged.passRetained(self).toOpaque(), FilterRegex.pointerTypeName) { pointer in
            if let pointer { Unmanaged<FilterRegex>.fromOpaque(pointer).release() }
        }
    }

    /// Adds the function behind `REGEXP`, which SQLite doesn't have on its own: `text REGEXP regex` calls `regexp(regex, text)`.
    static func register(on handle: OpaquePointer) -> Int32 {
        // DIRECTONLY: not callable from triggers or views, which couldn't have a regex to pass
        sqlite3_create_function_v2(handle, "regexp", 2, SQLITE_UTF8 | SQLITE_DIRECTONLY, nil, { context, _, arguments in
            guard let arguments, let pointer = sqlite3_value_pointer(arguments[0], FilterRegex.pointerTypeName) else {
                sqlite3_result_error(context, "REGEXP needs a regex from a filter", -1)
                return
            }
            // NULL gives NULL, like SQLite's other operators
            guard let bytes = sqlite3_value_text(arguments[1]) else {
                sqlite3_result_null(context)
                return
            }
            // an explicit length, so text containing NUL isn't truncated
            let count = Int(sqlite3_value_bytes(arguments[1]))
            let text = String(decoding: UnsafeBufferPointer(start: bytes, count: count), as: UTF8.self)

            do {
                let regex = Unmanaged<FilterRegex>.fromOpaque(pointer).takeUnretainedValue()
                sqlite3_result_int(context, try regex.matches(text) ? 1 : 0)
            } catch {
                sqlite3_result_error(context, "\(error)", -1)
            }
        }, nil, nil, nil)
    }
}
