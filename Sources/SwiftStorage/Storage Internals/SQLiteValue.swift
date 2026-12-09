//
//  SQLiteValue.swift
//  ORM
//
//  Created by Dave DeLong on 11/30/26.
//

import Foundation
import SQLite3

/// A single value as SQLite stores it.
internal enum SQLiteValue: Hashable, Sendable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)
    case blob(Data)
    /// An id that's stored in several columns, which are bound and read separately. See `CompositeID.swift`.
    case tuple(Array<SQLiteValue>)
    /// Not stored: a filter's regex, only ever bound to a statement.
    case regex(FilterRegex)
    /// Not stored: a Swift function a filter calls, only ever bound to a statement.
    case function(FilterFunction)

    /// Converts a value of one of the schema's primitive types (or an optional of one). Returns `nil` for anything else.
    init?(primitive value: Any) {
        guard let value = unwrap(value) else {
            self = .null
            return
        }

        switch value {
            case let v as Bool: self = .integer(v ? 1 : 0)
            case let v as Int8: self = .integer(Int64(v))
            case let v as Int16: self = .integer(Int64(v))
            case let v as Int32: self = .integer(Int64(v))
            case let v as Int64: self = .integer(v)
            case let v as Int: self = .integer(Int64(v))
            case let v as UInt8: self = .integer(Int64(v))
            case let v as UInt16: self = .integer(Int64(v))
            case let v as UInt32: self = .integer(Int64(v))
            // by bit pattern, so values above Int64.max survive a round trip instead of trapping
            case let v as UInt64: self = .integer(Int64(bitPattern: v))
            case let v as UInt: self = .integer(Int64(bitPattern: UInt64(v)))

            case let v as Float: self = .real(Double(v))
            case let v as Double: self = .real(v)
            // the Unix epoch, so SQLite's own date functions ('unixepoch') can read it
            case let v as Date: self = .real(v.timeIntervalSince1970)
            // as text, since REAL would lose the precision that's the point of Decimal
            case let v as Decimal: self = .text(v.description)

            case let v as Character: self = .text(String(v))
            case let v as String: self = .text(v)
            case let v as UUID: self = .text(v.uuidString)
            case let v as URL: self = .text(v.absoluteString)

            case let v as Data: self = .blob(v)

            case let v as any RawRepresentable:
                guard let raw = SQLiteValue(primitive: v.rawValue) else { return nil }
                self = raw

            default:
                return nil
        }
    }
    
    var string: String? {
        if case .text(let string) = self { return string }
        return nil
    }
}

// SQLite copies the bytes before the bind call returns, so Swift's temporary buffers are safe to pass.
private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

extension SQLiteValue {

    func bind(to statement: OpaquePointer, at index: Int32) -> Int32 {
        switch self {
            case .null:
                return sqlite3_bind_null(statement, index)
            case .integer(let i):
                return sqlite3_bind_int64(statement, index, i)
            case .real(let d):
                return sqlite3_bind_double(statement, index, d)
            case .text(let s):
                // an explicit length, so text containing NUL isn't truncated
                return sqlite3_bind_text(statement, index, s, Int32(s.utf8.count), SQLITE_TRANSIENT)
            case .blob(let d):
                // empty Data has no base address, and binding a nil blob would store NULL instead of an empty one
                if d.isEmpty { return sqlite3_bind_zeroblob(statement, index, 0) }
                return d.withUnsafeBytes { bytes in
                    sqlite3_bind_blob(statement, index, bytes.baseAddress, Int32(bytes.count), SQLITE_TRANSIENT)
                }
            case .regex(let regex):
                return regex.bind(to: statement, at: index)
            case .function(let function):
                return function.bind(to: statement, at: index)
            case .tuple:
                return SQLITE_MISMATCH
        }
    }

    /// Makes this the result of the SQL function running in `context`.
    func returnResult(to context: OpaquePointer?) {
        switch self {
            case .null:
                sqlite3_result_null(context)
            case .integer(let i):
                sqlite3_result_int64(context, i)
            case .real(let d):
                sqlite3_result_double(context, d)
            case .text(let s):
                sqlite3_result_text(context, s, Int32(s.utf8.count), SQLITE_TRANSIENT)
            case .blob(let d):
                if d.isEmpty { return sqlite3_result_zeroblob(context, 0) }
                d.withUnsafeBytes { sqlite3_result_blob(context, $0.baseAddress, Int32($0.count), SQLITE_TRANSIENT) }
            case .regex, .function, .tuple:
                sqlite3_result_error(context, "A filter's functions can only be bound", -1)
        }
    }

    /// An argument to a SQL function.
    init(value: OpaquePointer?) {
        switch sqlite3_value_type(value) {
            case SQLITE_INTEGER:
                self = .integer(sqlite3_value_int64(value))
            case SQLITE_FLOAT:
                self = .real(sqlite3_value_double(value))
            case SQLITE_TEXT:
                let bytes = sqlite3_value_text(value)
                let count = Int(sqlite3_value_bytes(value))
                self = .text(bytes.map { String(decoding: UnsafeBufferPointer(start: $0, count: count), as: UTF8.self) } ?? "")
            case SQLITE_BLOB:
                let count = Int(sqlite3_value_bytes(value))
                self = .blob(sqlite3_value_blob(value).map { Data(bytes: $0, count: count) } ?? Data())
            default:
                self = .null
        }
    }

    init(column index: Int32, of statement: OpaquePointer) {
        switch sqlite3_column_type(statement, index) {
            case SQLITE_INTEGER:
                self = .integer(sqlite3_column_int64(statement, index))
            case SQLITE_FLOAT:
                self = .real(sqlite3_column_double(statement, index))
            case SQLITE_TEXT:
                let count = Int(sqlite3_column_bytes(statement, index))
                let bytes = sqlite3_column_text(statement, index).map { UnsafeBufferPointer(start: $0, count: count) }
                self = .text(bytes.map { String(decoding: $0, as: UTF8.self) } ?? "")
            case SQLITE_BLOB:
                let count = Int(sqlite3_column_bytes(statement, index))
                self = .blob(sqlite3_column_blob(statement, index).map { Data(bytes: $0, count: count) } ?? Data())
            default:
                self = .null
        }
    }
}

extension SQLiteValue {

    /// The inverse of `init(primitive:)`: this value as an instance of `type`, one of the schema's primitive types
    /// (or an optional of one). Returns `nil` if the stored value can't be one.
    func decode(as type: Any.Type) -> Any? {
        if let optional = type as? any OptionalType.Type {
            // a typed nil, since an untyped one won't cast to the field's Optional type
            if self == .null { return optional.nilValue }
            return decode(as: optional.wrappedType)
        }

        switch self {
            case .integer(let i):
                switch type {
                    case is Bool.Type: return i == 0 ? false : (i == 1 ? true : nil)
                    case is Int8.Type: return Int8(exactly: i)
                    case is Int16.Type: return Int16(exactly: i)
                    case is Int32.Type: return Int32(exactly: i)
                    case is Int64.Type: return i
                    case is Int.Type: return Int(exactly: i)
                    case is UInt8.Type: return UInt8(exactly: i)
                    case is UInt16.Type: return UInt16(exactly: i)
                    case is UInt32.Type: return UInt32(exactly: i)
                    case is UInt64.Type: return UInt64(bitPattern: i)
                    case is UInt.Type: return UInt(exactly: UInt64(bitPattern: i))
                    default: break
                }
            case .real(let d):
                switch type {
                    case is Float.Type: return Float(d)
                    case is Double.Type: return d
                    case is Date.Type: return Date(timeIntervalSince1970: d)
                    default: break
                }
            case .text(let s):
                switch type {
                    case is String.Type: return s
                    case is Character.Type: return s.count == 1 ? s.first : nil
                    case is UUID.Type: return UUID(uuidString: s)
                    case is URL.Type: return URL(string: s)
                    case is Decimal.Type: return Decimal(string: s, locale: Locale(identifier: "en_US_POSIX"))
                    default: break
                }
            case .blob(let d):
                if type is Data.Type { return d }
            case .tuple(let parts):
                return SQLiteValue.decode(parts, as: type)
            case .null, .regex, .function:
                return nil
        }

        if let raw = type as? any RawRepresentable.Type {
            return raw.decoded(from: self)
        }
        return nil
    }
}

extension RawRepresentable {
    fileprivate static func decoded(from value: SQLiteValue) -> Any? {
        guard let raw = value.decode(as: RawValue.self) as? RawValue else { return nil }
        return Self(rawValue: raw)
    }
}
