//
//  FilterFunction.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

import Foundation
import SQLite3

/// A Swift function a filter calls on each row's values, for things SQLite can't work out the way Swift does.
///
/// It's bound to the statement as a pointer, like `FilterRegex`, so one SQL function can call any of them.
/// As with SQLite's own functions, a NULL argument makes the result NULL; the Swift function is never called with one.
internal final class FilterFunction: Sendable {

    private let body: @Sendable (Array<SQLiteValue>) throws -> SQLiteValue

    init(_ body: @escaping @Sendable (Array<SQLiteValue>) throws -> SQLiteValue) {
        self.body = body
    }

    /// A function of one string.
    convenience init(text body: @escaping @Sendable (String) -> SQLiteValue) {
        self.init { arguments in
            guard case .text(let text)? = arguments.first else { return .null }
            return body(text)
        }
    }

    /// A function of two strings.
    convenience init(texts body: @escaping @Sendable (String, String) -> SQLiteValue) {
        self.init { arguments in
            guard arguments.count == 2, case .text(let a) = arguments[0], case .text(let b) = arguments[1] else { return .null }
            return body(a, b)
        }
    }

    func call(_ arguments: Array<SQLiteValue>) throws -> SQLiteValue { try body(arguments) }
}

extension FilterFunction {
    /// `String.count`: SQLite's `length` counts unicode scalars, so an emoji or an accent may count more than once.
    static let characterCount = FilterFunction(text: { .integer(Int64($0.count)) })
}

// By identity: functions can't be compared.
extension FilterFunction: Hashable {
    static func == (lhs: FilterFunction, rhs: FilterFunction) -> Bool { lhs === rhs }
    func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}

// MARK: - SQLite

extension FilterFunction {

    /// The SQL function that calls a bound `FilterFunction`: `swift_call(function, arguments…)`.
    static let sqlName = "swift_call"

    private static let pointerType: StaticString = "SwiftStorage.FilterFunction"

    private static var pointerTypeName: UnsafePointer<CChar> {
        UnsafeRawPointer(pointerType.utf8Start).assumingMemoryBound(to: CChar.self)
    }

    /// The statement keeps the function alive until it's finalized.
    func bind(to statement: OpaquePointer, at index: Int32) -> Int32 {
        // SQLite calls the destructor even when binding fails
        sqlite3_bind_pointer(statement, index, Unmanaged.passRetained(self).toOpaque(), FilterFunction.pointerTypeName) { pointer in
            if let pointer { Unmanaged<FilterFunction>.fromOpaque(pointer).release() }
        }
    }

    static func register(on handle: OpaquePointer) -> Int32 {
        sqlite3_create_function_v2(handle, sqlName, -1, SQLITE_UTF8 | SQLITE_DIRECTONLY, nil, { context, count, arguments in
            guard count > 0, let arguments, let pointer = sqlite3_value_pointer(arguments[0], FilterFunction.pointerTypeName) else {
                sqlite3_result_error(context, "\(FilterFunction.sqlName) needs a function from a filter", -1)
                return
            }
            let values = (1 ..< Int(count)).map { SQLiteValue(value: arguments[$0]) }
            guard values.contains(.null) == false else {
                sqlite3_result_null(context)
                return
            }

            do {
                let function = Unmanaged<FilterFunction>.fromOpaque(pointer).takeUnretainedValue()
                try function.call(values).returnResult(to: context)
            } catch {
                sqlite3_result_error(context, "\(error)", -1)
            }
        }, nil, nil, nil)
    }
}
