//
//  Filter.swift
//  ORM
//
//  Created by Dave DeLong on 12/1/26.
//

import Foundation

/// A condition on values of `T`, built from `Matcher`s and evaluated by the database.
public struct Filter<T>: Sendable {

    internal var node: FilterNode

    internal init(_ node: FilterNode) {
        self.node = node
    }
    
    public static prefix func ! (rhs: Self) -> Self { rhs.negated() }

    public static func && (lhs: Self, rhs: Self) -> Self {
        Filter(.and(lhs.node.conjuncts + rhs.node.conjuncts))
    }

    public static func || (lhs: Self, rhs: Self) -> Self {
        Filter(.or(lhs.node.disjuncts + rhs.node.disjuncts))
    }
    
    public init(and: Array<Filter<T>>) {
        self.node = .and(and.map(\.node))
    }
    
    public init(or: Array<Filter<T>>) {
        self.node = .or(or.map(\.node))
    }
    
    public mutating func and(_ other: Self) {
        if case .and(let array) = node {
            node = .and(array + [other.node])
        } else {
            node = .and([node, other.node])
        }
    }
    
    public mutating func or(_ other: Self) {
        if case .or(let array) = node {
            node = .or(array + [other.node])
        } else {
            node = .or([node, other.node])
        }
    }
    
    public mutating func negate() {
        if case .not(let filterNode) = node {
            node = filterNode
        } else {
            node = .not(node)
        }
    }
    
    public func negated() -> Self {
        if case .not(let filterNode) = node { return Filter(filterNode) }
        return Filter(.not(node))
    }

}

// MARK: - Captured filters

/// A filter as written, independent of any schema. `FilterCompiler` turns it into SQL.
internal indirect enum FilterNode: Sendable {
    /// A literal condition; SQLite treats it as true when it's a nonzero number.
    case constant(SQLiteValue)
    case compare(FilterOperand, FilterOperator, FilterOperand)
    /// The operand is one of the values.
    case member(FilterOperand, Array<FilterOperand>)
    /// The operand's text matches the regex.
    case matches(FilterOperand, FilterRegex)
    /// Some or every element of the collection the operand names matches the node, whose paths start at the element.
    case quantified(FilterOperand, Quantifier, FilterNode)
    case and(Array<FilterNode>)
    case or(Array<FilterNode>)
    case not(FilterNode)

    fileprivate var conjuncts: Array<FilterNode> {
        if case .and(let nodes) = self { return nodes }
        return [self]
    }

    fileprivate var disjuncts: Array<FilterNode> {
        if case .or(let nodes) = self { return nodes }
        return [self]
    }
}

internal enum Quantifier: Sendable, Equatable {
    case any, all
}

internal enum FilterOperator: Sendable, Equatable {
    case equal, notEqual
    case less, lessOrEqual, greater, greaterOrEqual
    case contains, hasPrefix, hasSuffix
}

internal enum ArithmeticOperator: Sendable, Equatable {
    case add, subtract, multiply, divide, remainder
    /// Joins two strings.
    case concatenate
}

/// One step of a path: a stored property, or the value for a dictionary key.
internal enum PathComponent: Sendable {
    case property(AnyKeyPath)
    case key(FilterOperand)
}

extension Array where Element == PathComponent {
    var keyPaths: Array<AnyKeyPath> {
        compactMap { if case .property(let keyPath) = $0 { return keyPath } else { return nil } }
    }
}

internal indirect enum FilterOperand: Sendable {
    /// Steps followed from the filter's root, or from a collection's element; empty is the root itself.
    case path(Array<PathComponent>)
    // encoded when the filter is written, exactly as saving would encode it
    case value(SQLiteValue)
    /// A value that has no stored form; compiling the filter throws.
    case unsupported(TypeDescriptor)
    /// The first operand, or the second where the first is nil.
    case coalesce(FilterOperand, FilterOperand)
    /// A property of something that isn't a stored property (like the result of `??`); compiling the filter throws.
    case member(FilterOperand, AnyKeyPath)
    /// The result of calling a Swift function with the operands' values.
    case call(FilterFunction, Array<FilterOperand>)
    /// The result of one of SQLite's functions.
    case sqlFunction(String, Array<FilterOperand>)
    /// Whether the operand equals the empty value of its type; nil where it's nil.
    case isEmpty(FilterOperand, SQLiteValue)
    /// A calculation; nil where either side is.
    case arithmetic(FilterOperand, ArithmeticOperator, FilterOperand)
    /// A value of a stored type, which a relationship can be compared to.
    case record(TypeDescriptor, RecordValue)

    init<T, V>(_ matcher: Matcher<T, V>) {
        self = matcher.operand
    }

    init<V>(_ value: V) {
        self = FilterOperand.encode(value, as: TypeDescriptor.for(V.self))
    }

    /// The value of a primitive's computed property, for the few the database can work out.
    static func computed(_ keyPath: AnyKeyPath, of operand: FilterOperand) -> FilterOperand? {
        switch keyPath {
            case \String.count: return .call(.characterCount, [operand])
            case \String.isEmpty: return .isEmpty(operand, .text(""))
            case \Data.count: return .sqlFunction("length", [operand])
            case \Data.isEmpty: return .isEmpty(operand, .blob(Data()))
            default: return nil
        }
    }

    private static func encode(_ value: Any, as type: TypeDescriptor) -> FilterOperand {
        if let encoded = SQLiteValue(primitive: value) { return .value(encoded) }

        let resolved = type.resolvedTypeDescriptor
        guard let fields = resolved.fields else { return .unsupported(type) }
        guard let unwrapped = unwrap(value) else { return .value(.null) }

        // an Identifiable value is the row with its id, whatever its other fields hold now
        if let idField = resolved.idField {
            guard let id = unwrapped[keyPath: idField.keyPath], let encoded = SQLiteValue(primitive: id) else { return .unsupported(type) }
            return .record(resolved, .identity(encoded))
        }

        var encoded = Array<(String, FilterOperand)>()
        for field in fields {
            guard let fieldValue = unwrapped[keyPath: field.keyPath] else { return .unsupported(type) }
            let operand = encode(fieldValue, as: field.type)
            // nothing in a collection can be compared, so neither can a value holding one
            if case .unsupported = operand { return .unsupported(type) }
            encoded.append((field.name, operand))
        }
        return .record(resolved, .fields(encoded))
    }
}

internal enum RecordValue: Sendable {
    /// An `Identifiable` value's encoded id.
    case identity(SQLiteValue)
    /// Every stored field of any other value, by name.
    case fields(Array<(String, FilterOperand)>)
}
