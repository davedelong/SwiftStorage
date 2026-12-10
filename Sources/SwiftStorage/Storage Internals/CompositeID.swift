//
//  CompositeID.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import SQLiteSyntax

// An id that's a struct is stored as several columns, one for each primitive in it. Everywhere else it's a single `SQLiteValue`,
// a `tuple`, which is only taken apart to bind it, and put back together when it's read.

/// One of the primitives that a struct is made of.
internal struct IDPart: Hashable {
    /// The names of the fields it's reached by, joined by underscores.
    let name: String
    let type: ColumnType
}

extension TypeDescriptor {

    /// What this type's id is made of, if it's a struct.
    internal var idParts: Array<IDPart>? {
        guard let id = resolvedTypeDescriptor.idField?.type, id.isComposite else { return nil }
        return id.parts
    }

    /// The primitives this struct is made of; nil if it has anything else in it.
    ///
    /// They're in order by name, so that it doesn't matter what order a struct declares its fields in.
    internal var parts: Array<IDPart>? {
        // a filter only knows an Identifiable value by its id
        guard isOptional == false, isIdentifiable == false, let fields, fields.isEmpty == false else { return nil }

        var parts = Array<IDPart>()
        for field in fields {
            let type = field.type
            if type.isOptional { return nil }
            if let primitive = type.primitiveSingleValueType {
                parts.append(IDPart(name: field.name, type: ColumnType(primitive)))
            } else {
                guard let nested = type.parts else { return nil }
                parts += nested.map { IDPart(name: field.name + "_" + $0.name, type: $0.type) }
            }
        }
        // SQLite ignores case
        guard Set(parts.map { $0.name.lowercased() }).count == parts.count else { return nil }
        return parts.sorted { $0.name < $1.name }
    }

    /// The columns that hold an id of this type, where `name` is the column that would if it's a primitive.
    internal func idColumns(_ name: Name<Column>) -> Array<Name<Column>> {
        idParts?.map { Name("\(name.value)_\($0.name)") } ?? [name]
    }

    /// An id of this type, read from its columns.
    internal func id(fromColumns values: some Collection<SQLiteValue>) -> SQLiteValue {
        guard idParts != nil else { return values.first ?? .null }
        // a nil relationship
        if values.allSatisfy({ $0 == .null }) { return .null }
        return .tuple(Array(values))
    }

    /// How the id of `value`, which is of this type, is stored.
    internal func storedID(of value: Any) -> SQLiteValue? {
        idField.flatMap { value[keyPath: $0.keyPath] }.flatMap { SQLiteValue(id: $0) }
    }
}

extension SQLiteValue {

    /// Converts an id, which is either a primitive or a struct of them. Returns `nil` for anything else.
    internal init?(id value: Any) {
        if let primitive = SQLiteValue(primitive: value) {
            self = primitive
            return
        }

        var parts = Array<(name: String, value: SQLiteValue)>()
        func add(_ value: Any, prefix: String) -> Bool {
            guard let fields = TypeDescriptor.for(type(of: value)).fields else { return false }
            for field in fields {
                guard let part = value[keyPath: field.keyPath] else { return false }
                if let primitive = SQLiteValue(primitive: part) {
                    parts.append((prefix + field.name, primitive))
                } else if add(part, prefix: prefix + field.name + "_") == false {
                    return false
                }
            }
            return true
        }
        guard add(value, prefix: "") else { return nil }
        self = .tuple(parts.sorted { $0.name < $1.name }.map(\.value))
    }

    /// What's bound to the columns that hold this.
    internal var columns: Array<SQLiteValue> {
        if case .tuple(let parts) = self { return parts }
        return [self]
    }

    /// The inverse of `init(id:)`, for a struct.
    internal static func decode(_ parts: Array<SQLiteValue>, as type: any Any.Type) -> Any? {
        let descriptor = TypeDescriptor.for(type)
        guard let names = descriptor.parts?.map(\.name), names.count == parts.count else { return nil }
        let values = Dictionary(uniqueKeysWithValues: zip(names, parts))

        func make(_ type: TypeDescriptor, prefix: String) -> Any? {
            var fields = Dictionary<String, Any>()
            for field in type.fields ?? [] {
                let name = prefix + field.name
                let value = field.type.isComposite ? make(field.type, prefix: name + "_") : values[name]?.decode(as: field.type.rawType)
                guard let value else { return nil }
                fields[field.name] = value
            }
            return try? construct(type.rawType, values: fields)
        }
        return make(descriptor, prefix: "")
    }
}

extension Expression {

    /// Whether `columns` hold one of `count` ids, whose columns are bound in turn.
    internal static func columns(_ columns: Array<Name<Column>>, areOneOf count: Int) -> Expression {
        if columns.count == 1 {
            return .inExpression(.columnName(nil, nil, columns[0]), negated: false, Array(repeating: .bindParameter(.next), count: count))
        }
        let row = SQLiteSyntax.Values.ValuesElement(expressions: List(columns.map { _ in Expression.bindParameter(.next) }))
        let values = SelectStatement(selectCore: .values(SQLiteSyntax.Values(values: List(Array(repeating: row, count: count)))))
        return .inStatement(.row(columns.map { .columnName(nil, nil, $0) }), negated: false, values)
    }

    /// Several expressions as one; just the expression, if there's only one.
    internal static func row(_ expressions: Array<Expression>) -> Expression {
        expressions.count == 1 ? expressions[0] : .expressionList(List(expressions))
    }

    /// Whether all of them are true.
    internal static func all(_ conditions: Array<Expression>) -> Expression {
        conditions.dropFirst().reduce(conditions.first ?? .literalValue(.true)) { $0 && $1 }
    }
}
