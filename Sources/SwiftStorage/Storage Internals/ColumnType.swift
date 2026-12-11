//
//  ColumnType.swift
//  ORM
//
//  Created by Dave DeLong on 12/9/26.
//

import SQLiteSyntax

/// What a column holds: how SQLite stores it, and for a number, which Swift type it's read as.
internal struct ColumnType: Hashable {
    let storageType: TypeName
    /// Every integer is an INTEGER, so the table records which one with a named CHECK constraint, such as
    /// `CONSTRAINT Int8 CHECK ("x" BETWEEN -128 AND 127)`. That's how a change is noticed when a store is opened.
    private let integerType: IntegerType?
    /// Likewise, `Float` and `Double` are both REAL.
    private let floatingPointType: FloatingPointType?

    init(_ storageType: TypeName) {
        self.storageType = storageType
        self.integerType = nil
        self.floatingPointType = nil
    }

    init(_ primitive: any PrimitiveType.Type) {
        self.storageType = primitive.storageType
        self.integerType = IntegerType(primitive)
        self.floatingPointType = FloatingPointType(primitive)
    }

    static let integer = ColumnType(TypeName.integer)
    private static let real = ColumnType(TypeName.real)
    static let text = ColumnType(TypeName.text)
    private static let blob = ColumnType(TypeName.blob)
    
    /// The constraints that record this in the column named `name`.
    func constraints(for name: Name<Column>) -> Array<ColumnConstraint> {
        if let integerType { return [integerType.constraint(for: name)] }
        if let floatingPointType { return [floatingPointType.constraint] }
        return []
    }
}

/// The Swift integer types, which are all stored as INTEGER.
///
/// `UInt64` and `UInt` are stored as the `Int64` with the same bits, so the ones larger than `Int64.max` are negative in the database.
internal enum IntegerType: String, CaseIterable, Hashable, Sendable {
    case int8 = "Int8"
    case int16 = "Int16"
    case int32 = "Int32"
    case int64 = "Int64"
    case int = "Int"
    case uint8 = "UInt8"
    case uint16 = "UInt16"
    case uint32 = "UInt32"
    case uint64 = "UInt64"
    case uint = "UInt"

    init?(_ type: any PrimitiveType.Type) {
        switch type {
            case is Int8.Type: self = .int8
            case is Int16.Type: self = .int16
            case is Int32.Type: self = .int32
            case is Int64.Type: self = .int64
            case is Int.Type: self = .int
            case is UInt8.Type: self = .uint8
            case is UInt16.Type: self = .uint16
            case is UInt32.Type: self = .uint32
            case is UInt64.Type: self = .uint64
            case is UInt.Type: self = .uint
            default: return nil
        }
    }

    /// The type recorded by a column's constraints, if any.
    init?(recordedIn constraints: some Sequence<ColumnConstraint>) {
        for constraint in constraints {
            guard let name = constraint.name, case .check? = constraint.constraint,
                  let type = IntegerType(rawValue: name.value) else { continue }
            self = type
            return
        }
        return nil
    }

    /// The values of the type.
    var values: ClosedRange<Int128> {
        switch self {
            case .int8: return Int128(Int8.min)...Int128(Int8.max)
            case .int16: return Int128(Int16.min)...Int128(Int16.max)
            case .int32: return Int128(Int32.min)...Int128(Int32.max)
            case .int64: return Int128(Int64.min)...Int128(Int64.max)
            case .int: return Int128(Int.min)...Int128(Int.max)
            case .uint8: return 0...Int128(UInt8.max)
            case .uint16: return 0...Int128(UInt16.max)
            case .uint32: return 0...Int128(UInt32.max)
            case .uint64: return 0...Int128(UInt64.max)
            case .uint: return 0...Int128(UInt.max)
        }
    }

    /// Whether it's stored as its bit pattern, rather than as its value.
    var isStoredAsBitPattern: Bool { self == .uint64 || self == .uint }

    /// What it's stored as; nil if that's any INTEGER.
    private var storedValues: ClosedRange<Int64>? {
        if isStoredAsBitPattern { return nil }
        let values = self.values
        if values == Int128(Int64.min)...Int128(Int64.max) { return nil }
        return Int64(values.lowerBound)...Int64(values.upperBound)
    }

    /// Records the type in the column named `name`, and keeps SQLite from storing a value that isn't one.
    func constraint(for name: Name<Column>) -> ColumnConstraint {
        let check: Expression
        if let stored = storedValues {
            check = .between(.columnName(nil, nil, name), negated: false,
                             lower: .literalValue(.integer(stored.lowerBound)), upper: .literalValue(.integer(stored.upperBound)))
        } else {
            // every INTEGER is one of these, which a STRICT table already makes sure of
            check = .literalValue(.integer(1))
        }
        return .check(name: Name(value: rawValue), check)
    }

    /// Whether every value of this type is a value of `other`.
    func fits(in other: IntegerType) -> Bool {
        other.values.lowerBound <= values.lowerBound && values.upperBound <= other.values.upperBound
    }

    /// A condition on the column named `column`, holding values of this type, that's true of the ones that aren't values of `other`.
    /// `nil` if there can't be any.
    func valuesNotFitting(in other: IntegerType, column: Name<Column>) -> Expression? {
        if fits(in: other) { return nil }
        // what's stored, which is the same value in both if it's in both
        var lower = max(other.values.lowerBound, Int128(Int64.min))
        let upper = min(other.values.upperBound, Int128(Int64.max))
        // a negative bit pattern is a value larger than Int64.max
        if isStoredAsBitPattern { lower = max(lower, 0) }

        var conditions = Array<Expression>()
        if lower > Int128(Int64.min) { conditions.append(.column(column) < .literalValue(.integer(Int64(lower)))) }
        if upper < Int128(Int64.max) { conditions.append(.column(column) > .literalValue(.integer(Int64(upper)))) }
        guard let first = conditions.first else { return nil }
        return conditions.dropFirst().reduce(first) { $0 || $1 }
    }
}

/// The Swift floating-point types, which are both stored as REAL.
internal enum FloatingPointType: String, CaseIterable, Hashable, Sendable {
    case float = "Float"
    case double = "Double"
    
    init?(_ type: any PrimitiveType.Type) {
        switch type {
            case is Float.Type: self = .float
            case is Double.Type: self = .double
            default: return nil
        }
    }
    
    /// The type recorded by a column's constraints, if any.
    init?(recordedIn constraints: some Sequence<ColumnConstraint>) {
        for constraint in constraints {
            guard let name = constraint.name, case .check? = constraint.constraint,
                  let type = FloatingPointType(rawValue: name.value) else { continue }
            self = type
            return
        }
        return nil
    }
    
    /// Records the type. There's nothing to check: a `Float` is stored as the `Double` with the same value, and SQLite can't tell which those are.
    var constraint: ColumnConstraint { .check(name: Name(value: rawValue), .literalValue(.integer(1))) }
    
    /// Whether every value of this type is a value of `other`.
    func fits(in other: FloatingPointType) -> Bool { self == other || other == .double }
}

extension IntegerType {
    /// Whether every value of this type is exactly a value of `other`.
    func isExact(in other: FloatingPointType) -> Bool {
        let limit = Int128(1) << (other == .double ? 53 : 24)
        return -limit <= values.lowerBound && values.upperBound <= limit
    }
}

extension ColumnDefinition {
    /// The integer type this column records that it holds, if it's one that does.
    var recordedIntegerType: IntegerType? { IntegerType(recordedIn: constraints) }
    /// The floating-point type this column records that it holds, if it's one that does.
    var recordedFloatingPointType: FloatingPointType? { FloatingPointType(recordedIn: constraints) }
}
