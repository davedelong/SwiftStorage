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
///
/// A to-one relationship is followed with a pair of `LEFT JOIN`s (its join table, then the related table), added once per
/// relationship however often the filter uses it. A nil relationship leaves the joined columns `NULL`, which is what
/// `?.` gives in Swift. Collections are filtered through `EXISTS` subqueries, since joining them would repeat the root's rows.
internal struct FilterCompiler {

    struct Compiled {
        let condition: Expression
        /// The root table, plus the joins the condition's relationships need.
        let from: SelectCore.Source.From
        /// In parameter order; the condition refers to them as `?1`, `?2`, ….
        let bindings: Array<SQLiteValue>
    }

    let schema: Schema
    let root: TypeDescriptor
    let table: StoredTable

    private var bindings = Array<SQLiteValue>()
    // one counter for the whole filter, so aliases in nested subqueries never collide
    private var aliasCount = 0
    // the query being built is last: the fetch itself, then one per enclosing EXISTS
    private var queries = Array<Query>()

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
        aliasCount = 0
        queries = [Query(root: Scope(type: root, alias: table.tableName))]
        let condition = try expression(for: node)
        let query = queries.removeLast()

        let rootTable = TableOrSubquery.tableName(tableName: table.tableName)
        let from: SelectCore.Source.From = query.joins.isEmpty
            ? .tables([rootTable])
            : .join(Join(tableOrSubquery: rootTable, joins: List(query.joins)))
        return Compiled(condition: condition, from: from, bindings: bindings)
    }

    // MARK: - Scopes

    /// Where a path's properties are found: a stored type's columns under `alias`, or a primitive collection element.
    private struct Scope {
        let type: TypeDescriptor
        let alias: Name<Table>?
        /// A primitive element's value; it has no properties.
        var value: Expression? = nil
        /// Reached through an optional relationship, so its columns may all be `NULL`.
        var canBeNull = false

        var id: Expression { .columnName(nil, alias, "id") }
    }

    /// The `FROM` of one query level, and the relationships already joined into it.
    private struct Query {
        let root: Scope
        var joins = Array<Join.JoinsElement>()
        /// "scope alias.field" → the join table's alias
        var joinRows = Dictionary<String, Name<Table>>()
        /// the join table's alias → the related type's scope
        var joinTargets = Dictionary<String, Scope>()
    }

    private mutating func nextAliases() -> (row: Name<Table>, target: Name<Table>) {
        aliasCount += 1
        return (Name("j\(aliasCount)"), Name("t\(aliasCount)"))
    }

    private func aliased(_ table: StoredTable, as alias: Name<Table>) -> TableOrSubquery {
        .tableName(tableName: table.tableName, suffix: .tableAlias(as: true, tableAlias: alias))
    }

    /// The join table holding `field` of `scope`'s type.
    private func joinTable(for field: TypeDescriptor.Field, of scope: Scope) throws(StoreError) -> StoredTable {
        let match = schema.multiValueTables(for: scope.type.id).first {
            if case .multiValue(_, let name) = $0.kind { return name == field.name }
            return false
        }
        guard let match else {
            throw .unsupportedKeyPath(scope.type.rawType, field: field.name, reason: "it has no table in the schema")
        }
        return match
    }

    /// Joins the join table of a to-one relationship, once per query, and returns its alias.
    private mutating func joinRow(_ field: TypeDescriptor.Field, of scope: Scope) throws(StoreError) -> Name<Table> {
        let key = "\(scope.alias?.value ?? "").\(field.name)"
        if let alias = queries[queries.count - 1].joinRows[key] { return alias }

        let table = try joinTable(for: field, of: scope)
        let alias = nextAliases().row
        let on = Expression.columnName(nil, alias, "owner") == scope.id
        queries[queries.count - 1].joins.append(Join.JoinsElement(joinOperator: .join(kind: .left),
                                                                  tableOrSubquery: aliased(table, as: alias),
                                                                  joinConstraint: .on(on)))
        queries[queries.count - 1].joinRows[key] = alias
        return alias
    }

    /// Joins the type a to-one relationship refers to, once per query, and returns its scope.
    private mutating func hop(_ field: TypeDescriptor.Field, from scope: Scope) throws(StoreError) -> Scope {
        let row = try joinRow(field, of: scope)
        if let target = queries[queries.count - 1].joinTargets[row.value] { return target }

        let type = field.type.resolvedTypeDescriptor
        guard let table = schema.directTable(for: type.id) else { throw .typeNotPartOfSchema(type.rawType) }
        // the target shares the row's number: j3 → t3
        let alias = Name<Table>("t" + row.value.dropFirst())
        let on = Expression.columnName(nil, alias, "id") == .columnName(nil, row, "value")
        queries[queries.count - 1].joins.append(Join.JoinsElement(joinOperator: .join(kind: .left),
                                                                  tableOrSubquery: aliased(table, as: alias),
                                                                  joinConstraint: .on(on)))

        let target = Scope(type: type, alias: alias, canBeNull: scope.canBeNull || field.type.isOptional)
        queries[queries.count - 1].joinTargets[row.value] = target
        return target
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
                try requireNilComparison(l, against: rhs)
                let r = try operand(rhs)
                try requireNilComparison(r, against: lhs)
                return comparison(l.expression, op, r.expression)

            case .member(let lhs, let values):
                return try membership(lhs, in: values)

            case .quantified(let collection, let quantifier, let inner):
                return try quantified(collection, quantifier, inner)
        }
    }

    /// A relationship has no stored form to compare, but whether it's there does.
    private func requireNilComparison(_ resolved: ResolvedOperand, against other: FilterOperand) throws(StoreError) {
        guard let relationship = resolved.relationship else { return }
        if case .value(.null) = other { return }
        throw .unsupportedKeyPath(relationship.owner.rawType, field: relationship.field, reason: "a relationship can only be compared to nil")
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
                try requireNilComparison(l, against: value)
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

    /// `EXISTS` for "some element matches"; `NOT EXISTS` an element that doesn't, for "every element matches".
    private mutating func quantified(_ collection: FilterOperand, _ quantifier: Quantifier, _ inner: FilterNode) throws(StoreError) -> Expression {
        guard case .path(let components) = collection, let last = components.last else {
            throw .unsupportedKeyPath(root.rawType, field: "\(collection)", reason: "only a stored collection can be searched")
        }
        let owner = try follow(components.dropLast())
        let field = try self.field(last, in: owner)

        let element: TypeDescriptor
        switch field.type.kind {
            case .array(let e), .set(let e): element = e
            case .dictionary:
                throw .unsupportedKeyPath(owner.type.rawType, field: field.name, reason: "dictionaries can't be searched yet")
            default:
                throw .unsupportedKeyPath(owner.type.rawType, field: field.name, reason: "it isn't a collection")
        }

        let table = try joinTable(for: field, of: owner)
        let aliases = nextAliases()
        var query: Query
        if element.isComposite {
            let type = element.resolvedTypeDescriptor
            guard let target = schema.directTable(for: type.id) else { throw .typeNotPartOfSchema(type.rawType) }
            query = Query(root: Scope(type: type, alias: aliases.target))
            // every row refers to an element, so this join can be inner
            let on = Expression.columnName(nil, aliases.target, "id") == .columnName(nil, aliases.row, "value")
            query.joins.append(Join.JoinsElement(joinOperator: .join, tableOrSubquery: aliased(target, as: aliases.target), joinConstraint: .on(on)))
        } else {
            query = Query(root: Scope(type: element, alias: nil, value: .columnName(nil, aliases.row, "value")))
        }

        queries.append(query)
        let condition = try expression(for: inner)
        let finished = queries.removeLast()

        let owned = Expression.columnName(nil, aliases.row, "owner") == owner.id
        // a NULL condition has to count against "every": the Swift closure could only have returned false
        let test = quantifier == .any ? condition : .equals(condition, negated: true, distinct: false, from: .literalValue(.true))
        let from = Join(tableOrSubquery: aliased(table, as: aliases.row), joins: finished.joins.isEmpty ? nil : List(finished.joins))
        return .exists(negated: quantifier == .all, selectOne(from: .join(from), where: owned && test))
    }

    // MARK: - Operands

    private struct ResolvedOperand {
        let expression: Expression
        let canBeNull: Bool
        /// Set when the operand is a to-one relationship, which may only be compared to nil.
        var relationship: (owner: TypeDescriptor, field: String)? = nil
    }

    private mutating func operand(_ operand: FilterOperand) throws(StoreError) -> ResolvedOperand {
        switch operand {
            case .value(let value):
                bindings.append(value)
                return ResolvedOperand(expression: .bindParameter(.nth(bindings.count)), canBeNull: value == .null)
            case .unsupported(let type):
                throw .unsupportedValue(type.rawType)
            case .path(let components):
                return try resolve(components)
            case .coalesce(let value, let fallback):
                let v = try self.operand(value)
                let f = try self.operand(fallback)
                return ResolvedOperand(expression: function("coalesce", v.expression, f.expression), canBeNull: v.canBeNull && f.canBeNull)
            case .member(_, let keyPath):
                throw .unsupportedKeyPath(root.rawType, field: "\(keyPath)", reason: "only stored properties can be followed")
        }
    }

    /// Follows every component as a to-one relationship, joining as it goes.
    private mutating func follow(_ components: ArraySlice<AnyKeyPath>) throws(StoreError) -> Scope {
        var scope = queries[queries.count - 1].root
        for keyPath in components {
            let field = try self.field(keyPath, in: scope)
            if field.type.isCollection {
                throw .unsupportedKeyPath(scope.type.rawType, field: field.name, reason: "a collection's elements can only be filtered with contains(where:) or allSatisfy(_:)")
            }
            guard field.type.isComposite else {
                throw .unsupportedKeyPath(scope.type.rawType, field: field.name, reason: "\(field.type.name) is stored as a single value, so its properties can't be filtered on")
            }
            scope = try hop(field, from: scope)
        }
        return scope
    }

    private mutating func resolve(_ components: Array<AnyKeyPath>) throws(StoreError) -> ResolvedOperand {
        guard let last = components.last else {
            let scope = queries[queries.count - 1].root
            if let value = scope.value { return ResolvedOperand(expression: value, canBeNull: false) }
            throw .unsupportedKeyPath(scope.type.rawType, field: "self", reason: "only a primitive element can be compared directly")
        }

        // `count` and `isEmpty` are properties of the collection, not of a stored type
        if components.count >= 2 {
            let owner = try follow(components.dropLast(2))
            let field = try self.field(components[components.count - 2], in: owner)
            if field.type.isCollection { return try size(of: field, in: owner, keyPath: last) }
        }

        let scope = try follow(components.dropLast())
        let field = try self.field(last, in: scope)
        let type = field.type
        if type.isCollection {
            throw .unsupportedKeyPath(scope.type.rawType, field: field.name, reason: "collections can only be filtered with contains, allSatisfy, count or isEmpty")
        }
        if type.isComposite {
            let row = try joinRow(field, of: scope)
            return ResolvedOperand(expression: .columnName(nil, row, "value"), canBeNull: scope.canBeNull || type.isOptional,
                                   relationship: (scope.type, field.name))
        }
        guard type.primitiveSingleValueType != nil else {
            throw .unsupportedKeyPath(scope.type.rawType, field: field.name, reason: "\(type.name) isn't a stored primitive")
        }

        let name = Name<Column>(field.name)
        guard let table = schema.directTable(for: scope.type.id), table.columns.contains(where: { $0.name == name }) else {
            throw .unsupportedKeyPath(scope.type.rawType, field: field.name, reason: "it has no column in the schema")
        }
        return ResolvedOperand(expression: .columnName(nil, scope.alias, name), canBeNull: scope.canBeNull || type.isOptional)
    }

    /// `count` or `isEmpty` of a collection field, worked out from its join table.
    private mutating func size(of field: TypeDescriptor.Field, in owner: Scope, keyPath: AnyKeyPath) throws(StoreError) -> ResolvedOperand {
        guard let keyPaths = field.type.resolvedType as? any CollectionSizeKeyPaths.Type else {
            throw .unsupportedKeyPath(owner.type.rawType, field: field.name, reason: "it isn't a collection")
        }
        let isCount = keyPath == keyPaths.countKeyPath
        guard isCount || keyPath == keyPaths.isEmptyKeyPath else {
            throw .unsupportedKeyPath(owner.type.rawType, field: field.name, reason: "only a collection's count and isEmpty can be filtered on")
        }

        let table = try joinTable(for: field, of: owner)
        let alias = nextAliases().row
        let owned = Expression.columnName(nil, alias, "owner") == owner.id
        let from = SelectCore.Source.From.tables([aliased(table, as: alias)])

        var size: Expression
        if isCount {
            var select = selectOne(from: from, where: owned)
            select.resultColumns = [.expression(expression: .function("count", .star, nil, nil))]
            size = .select(select)
        } else {
            size = .exists(negated: true, selectOne(from: from, where: owned))
        }
        // through a nil optional relationship the whole collection is nil, as `?.` makes it
        if owner.canBeNull {
            size = .when(nil, [Expression.Branch(when: .isNull(owner.id), then: .literalValue(.null))], else: size)
        }
        return ResolvedOperand(expression: size, canBeNull: owner.canBeNull)
    }

    // MARK: - Helpers

    /// The schema field `keyPath` refers to in `scope`'s type. Computed properties have none.
    private func field(_ keyPath: AnyKeyPath, in scope: Scope) throws(StoreError) -> TypeDescriptor.Field {
        guard let field = field(matching: keyPath, in: scope.type) else { throw .unknownKeyPath(scope.type.rawType, keyPath) }
        return field
    }

    private func field(matching keyPath: AnyKeyPath, in type: TypeDescriptor) -> TypeDescriptor.Field? {
        guard let fields = type.fields else { return nil }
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

    private func selectOne(from: SelectCore.Source.From, where condition: Expression) -> Select {
        Select(selectCore: .select(resultColumns: [.expression(expression: .literalValue(.integer(1)))],
                                   source: .from(from: from, where: condition)))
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
