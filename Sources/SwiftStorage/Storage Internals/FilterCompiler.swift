//
//  FilterCompiler.swift
//  ORM
//
//  Created by Dave DeLong on 12/2/26.
//

import SQLiteSyntax

/// Turns a `FilterNode` into a `WHERE` condition on `root`'s table, checking every property it names against the schema.
///
/// Equality follows Swift rather than SQL: `nil == nil` is true and `nil != 5` is true, so `==`/`!=` compile to `IS`/`IS NOT`.
internal struct FilterCompiler {

    struct Compiled {
        let condition: Expression
        /// In parameter order; the condition refers to them as `?1`, `?2`, ….
        let bindings: Array<SQLiteValue>
    }

    let schema: Schema
    let root: TypeDescriptor
    let table: StoredTable

    private var bindings = Array<SQLiteValue>()

    init(schema: Schema, root: TypeDescriptor) throws(StoreError) {
        guard let table = schema.directTable(for: root.id) else { throw .typeNotPartOfSchema(root.rawType) }
        self.schema = schema
        self.root = root
        self.table = table
    }

    static func compile<T>(_ filter: Filter<T>, schema: Schema) throws(StoreError) -> Compiled {
        var compiler = try FilterCompiler(schema: schema, root: TypeDescriptor.for(T.self))
        return try compiler.compile(filter.node)
    }

    mutating func compile(_ node: FilterNode) throws(StoreError) -> Compiled {
        bindings = []
        let condition = try expression(for: node)
        return Compiled(condition: condition, bindings: bindings)
    }

    // MARK: - Nodes

    private mutating func expression(for node: FilterNode) throws(StoreError) -> Expression {
        switch node {
            case .constant(let value):
                return .literalValue(literal(value))

            case .and(let nodes):
                guard let first = nodes.first else { return .literalValue(.true) }
                var result = try expression(for: first)
                for next in nodes.dropFirst() {
                    let rhs = try expression(for: next)
                    result = result && rhs
                }
                return result

            case .or(let nodes):
                guard let first = nodes.first else { return .literalValue(.false) }
                var result = try expression(for: first)
                for next in nodes.dropFirst() {
                    let rhs = try expression(for: next)
                    result = result || rhs
                }
                return result

            case .not(let inner):
                let negated = try expression(for: inner)
                return !negated

            case .compare(let lhs, let op, let rhs):
                let l = try operand(lhs)
                let r = try operand(rhs)
                return comparison(l.expression, op, r.expression)

            case .member(let lhs, let values):
                return try membership(lhs, in: values)
        }
    }

    private func comparison(_ l: Expression, _ op: FilterOperator, _ r: Expression) -> Expression {
        switch op {
            case .equal: return .equals(l, negated: false, distinct: false, from: r)
            case .notEqual: return .equals(l, negated: true, distinct: false, from: r)
            case .less: return l < r
            case .lessOrEqual: return l <= r
            case .greater: return l > r
            case .greaterOrEqual: return l >= r
            case .contains:
                // instr, not LIKE: LIKE ignores ASCII case and treats % and _ as wildcards
                return function("instr", l, r) > 0
            case .hasPrefix:
                return function("substr", l, 1, function("length", r)) == r
            case .hasSuffix:
                // starts one past the end for an empty suffix, which gives '', so "" is a suffix of everything like in Swift
                let start = function("length", l) - function("length", r) + 1
                return function("substr", l, start) == r
        }
    }

    private mutating func membership(_ lhs: FilterOperand, in values: Array<FilterOperand>) throws(StoreError) -> Expression {
        let l = try operand(lhs)

        var includesNil = false
        var list = Array<Expression>()
        for value in values {
            if case .value(.null) = value {
                includesNil = true
            } else {
                list.append(try operand(value).expression)
            }
        }

        if list.isEmpty {
            return includesNil ? .isNull(l.expression) : .literalValue(.false)
        }
        let isIn = Expression.inExpression(l.expression, negated: false, list)
        if includesNil { return .isNull(l.expression) || isIn }
        // `NULL IN (…)` is NULL, which `NOT` would keep as NULL; Swift says a nil is simply not in the list
        if l.canBeNull { return .notNull(l.expression) && isIn }
        return isIn
    }

    // MARK: - Operands

    private struct ResolvedOperand {
        let expression: Expression
        let canBeNull: Bool
    }

    private mutating func operand(_ operand: FilterOperand) throws(StoreError) -> ResolvedOperand {
        switch operand {
            case .value(let value):
                bindings.append(value)
                return ResolvedOperand(expression: .bindParameter(.nth(bindings.count)), canBeNull: value == .null)
            case .unsupported(let type):
                throw .unsupportedValue(type.rawType)
            case .path(let components):
                return try column(for: components)
        }
    }

    private func column(for components: Array<AnyKeyPath>) throws(StoreError) -> ResolvedOperand {
        // relationships will walk the components through join tables; until then a path is one stored property
        guard components.count == 1, let keyPath = components.first else {
            throw .unsupportedKeyPath(root.rawType, field: "\(components)", reason: "relationships can't be filtered on yet")
        }
        guard let field = self.field(matching: keyPath) else {
            throw .unknownKeyPath(root.rawType, keyPath)
        }

        let type = field.type
        if type.isCollection {
            throw .unsupportedKeyPath(root.rawType, field: field.name, reason: "collections can't be filtered on yet")
        }
        if type.isComposite {
            throw .unsupportedKeyPath(root.rawType, field: field.name, reason: "relationships can't be filtered on yet")
        }
        guard type.primitiveSingleValueType != nil else {
            throw .unsupportedKeyPath(root.rawType, field: field.name, reason: "\(type.name) isn't a stored primitive")
        }

        let name = Name<Column>(field.name)
        guard table.columns.contains(where: { $0.name == name }) else {
            throw .unsupportedKeyPath(root.rawType, field: field.name, reason: "it has no column in \(table.tableName.value)")
        }
        return ResolvedOperand(expression: .columnName(nil, table.tableName, name), canBeNull: type.isOptional)
    }

    /// The schema field `keyPath` refers to. Computed properties have none.
    private func field(matching keyPath: AnyKeyPath) -> TypeDescriptor.Field? {
        guard let fields = root.fields else { return nil }
        if let match = fields.first(where: { $0.keyPath == keyPath }) { return match }

        // a key path written in source and one built by reflection may differ in form but name the same storage
        guard let offset = storedOffset(of: keyPath) else { return nil }
        return fields.first { field in
            isEqual(field.keyPath.erasedValueType, keyPath.erasedValueType) && storedOffset(of: field.keyPath) == offset
        }
    }

    private func storedOffset(of keyPath: AnyKeyPath) -> Int? {
        func offset<Root>(_: Root.Type) -> Int? {
            guard let partial = keyPath as? PartialKeyPath<Root> else { return nil }
            return MemoryLayout<Root>.offset(of: partial)
        }
        return _openExistential(keyPath.erasedRootType, do: offset)
    }

    // inlined rather than bound: a constant is part of the filter's shape, not a value it compares against
    private func literal(_ value: SQLiteValue) -> LiteralValue {
        switch value {
            case .null: return .null
            case .integer(let i): return .integer(i)
            case .real(let d): return .real(d)
            case .text(let s): return .string(s)
            case .blob(let d): return .blob(d)
        }
    }

    private func function(_ name: String, _ arguments: Expression...) -> Expression {
        .function(Name(name), .arguments(expressions: List(arguments)), nil, nil)
    }
}
