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
/// A dictionary's value for a key is a `LEFT JOIN` on its join table's row for that key; a missing key leaves it `NULL`, as
/// Swift's subscript gives nil.
internal struct FilterCompiler {

    struct Compiled {
        let condition: Expression
        /// The root table, plus the joins the condition's relationships need.
        let from: SelectCore.Source.From
        let orderBy: Array<OrderingTerm>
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
    // a closure named the value being filtered, so nothing else can mean it
    private var isRootNamed = false

    init(schema: Schema, root: TypeDescriptor) throws(StoreError) {
        guard let table = schema.directTable(for: root.id) else { throw .typeNotPartOfSchema(root.rawType) }
        self.schema = schema
        self.root = root
        self.table = table
    }

    static func compile<T>(_ filter: Filter<T>, sort: Array<Sort<T>> = [], schema: Schema) throws(StoreError) -> Compiled {
        var compiler = try FilterCompiler(schema: schema, root: TypeDescriptor.for(T.self))
        return try compiler.compile(filter.node, root: filter.root, sort: sort)
    }

    mutating func compile(_ node: FilterNode, root filterRoot: FilterRoot? = nil, sort: Array<Sort<some Any>> = Array<Sort<Any>>()) throws(StoreError) -> Compiled {
        bindings = []
        aliasCount = 0
        queries = [Query(root: Scope(type: root, alias: table.tableName, level: 0), filterRoot)]
        if filterRoot == nil { queries[0].names = node.outermostRoots.filter { $0.type == root } }
        for sort in sort {
            queries[0].names.formUnion(sort.root.map { [$0] } ?? sort.operand.outermostRoots.filter { $0.type == root })
        }
        isRootNamed = filterRoot != nil
        let condition = try expression(for: node)
        var orderBy = Array<OrderingTerm>()
        for sort in sort {
            isRootNamed = sort.root != nil
            orderBy.append(try term(for: sort))
        }
        let query = queries.removeLast()

        let rootTable = TableOrSubquery.tableName(tableName: table.tableName)
        let from: SelectCore.Source.From = query.joins.isEmpty
            ? .tables([rootTable])
            : .join(Join(tableOrSubquery: rootTable, joins: List(query.joins)))
        return Compiled(condition: condition, from: from, orderBy: orderBy, bindings: bindings)
    }

    private mutating func term(for sort: Sort<some Any>) throws(StoreError) -> OrderingTerm {
        let resolved = try resolve(sort.operand)
        if let (owner, field) = resolved.related?.origin {
            throw .unsupportedKeyPath(owner.type.rawType, field: field.name, reason: "a relationship can only be sorted by one of its properties")
        }
        let nulls: OrderingTerm.Nulls? = switch sort.nils {
            case .first: .first
            case .last: .last
            case nil: nil
        }
        return OrderingTerm(expression: resolved.expression, sortDirection: sort.isAscending ? .ascending : .descending, nulls: nulls)
    }

    // MARK: - Scopes

    /// Where a path's properties are found: a stored type's columns under `alias`, or a primitive collection element.
    private struct Scope {
        let type: TypeDescriptor
        let alias: Name<Table>?
        /// The query it's in, as an index into `queries`. Anything joined to it goes in that query too.
        let level: Int
        /// A primitive element's value; it has no properties.
        var value: Expression? = nil
        /// Reached through an optional relationship, so its columns may all be `NULL`.
        var canBeNull = false
        /// Set when this is a dictionary's key and value, which are the only properties it has.
        var entry: Entry? = nil
        /// Set when this is an id that's a struct, or part of one. It's in the columns whose names start with this.
        var prefix: String? = nil

        /// The columns of its id.
        var id: Array<Expression> { FilterCompiler.columns("id", holding: type, in: alias) }

        func column(_ name: String) -> Expression { .columnName(nil, alias, Name((prefix ?? "") + name)) }
    }

    /// The columns of `alias` that hold a value of `type`, or a reference to one.
    private static func columns(_ name: Name<Column>, holding type: TypeDescriptor, in alias: Name<Table>?) -> Array<Expression> {
        type.idColumns(name).map { .columnName(nil, alias, $0) }
    }
    private func columns(_ name: Name<Column>, holding type: TypeDescriptor, in alias: Name<Table>?) -> Array<Expression> {
        FilterCompiler.columns(name, holding: type, in: alias)
    }

    /// The condition that two ids are the same.
    private func equal(_ left: Array<Expression>, _ right: Array<Expression>) -> Expression {
        .all(zip(left, right).map { $0 == $1 })
    }

    /// The same, where two nils are the same too.
    private func identical(_ left: Array<Expression>, _ right: Array<Expression>) -> Expression {
        .all(zip(left, right).map { .equals($0, negated: false, distinct: false, from: $1) })
    }

    /// The part of `scope` that `field` is, if it's a struct stored in its columns.
    private func inlineScope(_ field: TypeDescriptor.Field, in scope: Scope) -> Scope? {
        guard field.type.isComposite, scope.prefix != nil || field == scope.type.idField else { return nil }
        return Scope(type: field.type.resolvedTypeDescriptor, alias: scope.alias, level: scope.level, canBeNull: scope.canBeNull,
                     prefix: (scope.prefix ?? "") + field.name + "_")
    }

    /// One element of a dictionary: a row of its join table.
    private struct Entry {
        let owner: TypeDescriptor
        let field: TypeDescriptor.Field
        let key: TypeDescriptor
        let value: TypeDescriptor
        let row: Name<Table>
    }

    /// Which half of a dictionary's element `keyPath` is.
    private func half(_ keyPath: AnyKeyPath, of entry: Entry) -> Name<Column>? {
        guard let dictionary = entry.field.type.resolvedType as? any DictionaryType.Type else { return nil }
        if keyPath == dictionary.elementKeyKeyPath { return "key" }
        if keyPath == dictionary.elementValueKeyPath { return "value" }
        return nil
    }

    /// The `FROM` of one query level, and the relationships already joined into it.
    private struct Query {
        let root: Scope
        /// What the filter calls this query's value.
        var names: Set<FilterRoot>
        var joins = Array<Join.JoinsElement>()
        /// "scope alias.field" (or "scope alias.field[key]") → the join table's alias
        var joinRows = Dictionary<String, Name<Table>>()
        /// the join table's alias → the related type's scope
        var joinTargets = Dictionary<String, Scope>()

        init(root: Scope, _ name: FilterRoot?) {
            self.root = root
            self.names = name.map { [$0] } ?? []
        }
    }

    /// The value a path starts from, in this query or an enclosing one.
    private mutating func scope(_ root: FilterRoot?) throws(StoreError) -> Scope {
        guard let root else { return queries[queries.count - 1].root }
        if let query = queries.last(where: { $0.names.contains(root) }) { return query.root }

        // a filter built ahead of time, which applies to the nearest value of its type
        guard let index = queries.lastIndex(where: { $0.root.type == root.type }) else {
            throw .unsupportedKeyPath(root.type.rawType, field: "self", reason: "it isn't the value being filtered, or one of its elements")
        }
        // unless it could as easily mean the value being filtered
        if index > 0, isRootNamed == false, queries[0].root.type == root.type {
            throw .unsupportedKeyPath(root.type.rawType, field: "self", reason: "it could be the value being filtered or an element of a collection; write the filter in a closure, and use the closure's argument")
        }
        queries[index].names.insert(root)
        return queries[index].root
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
        if let alias = queries[scope.level].joinRows[key] { return alias }

        let table = try joinTable(for: field, of: scope)
        let alias = nextAliases().row
        let on = equal(columns("owner", holding: scope.type, in: alias), scope.id)
        queries[scope.level].joins.append(Join.JoinsElement(joinOperator: .join(kind: .left),
                                                                  tableOrSubquery: aliased(table, as: alias),
                                                                  joinConstraint: .on(on)))
        queries[scope.level].joinRows[key] = alias
        return alias
    }

    /// Joins the row a dictionary has for a key, or an array has at an index, once per query, and returns its alias.
    private mutating func joinElement(_ component: PathComponent, of field: TypeDescriptor.Field, in scope: Scope) throws(StoreError) -> Name<Table> {
        let name: String
        switch component {
            case .key(.value(let value)) where value != .null: name = "\(value)"
            case .key(.unsupported(let type)): throw .unsupportedValue(type.rawType)
            case .index(let index): name = "\(index)"
            case .last: name = "last"
            case .key, .property: throw .unsupportedKeyPath(scope.type.rawType, field: field.name, reason: "its keys can only be looked up by value")
        }
        let cacheKey = "\(scope.alias?.value ?? "").\(field.name)[\(name)]"
        if let alias = queries[scope.level].joinRows[cacheKey] { return alias }

        let table = try joinTable(for: field, of: scope)
        let alias = nextAliases().row
        let owned = equal(columns("owner", holding: scope.type, in: alias), scope.id)
        let on: Expression
        switch component {
            case .key(.value(let value)):
                on = owned && Expression.columnName(nil, alias, "key") == bind(value)
            case .index(let index) where index < 0:
                on = .literalValue(.false)
            default:
                // its own alias, since the one for the target (t…) may be joined too
                let others = Name<Table>("l" + alias.value.dropFirst())
                let order = Expression.columnName(nil, others, "order")
                var position = selectOne(from: .tables([aliased(table, as: others)]), where: equal(columns("owner", holding: scope.type, in: others), scope.id))
                if case .index(let index) = component {
                    // counted, since deleting an element leaves a gap in the order
                    position.resultColumns = [.expression(expression: order)]
                    position.orderBy = OrderBy(terms: [OrderingTerm(expression: order)])
                    position.limit = Limit(limit: .literalValue(.integer(1)), offset: .offset(bind(.integer(Int64(index)))))
                } else {
                    position.resultColumns = [.expression(expression: function("max", order))]
                }
                on = owned && Expression.columnName(nil, alias, "order") == .select(position)
        }
        queries[scope.level].joins.append(Join.JoinsElement(joinOperator: .join(kind: .left),
                                                            tableOrSubquery: aliased(table, as: alias),
                                                            joinConstraint: .on(on)))
        queries[scope.level].joinRows[cacheKey] = alias
        return alias
    }

    /// The type of the elements `component` picks one of; nil if `field` isn't that kind of collection.
    private func elementType(_ component: PathComponent, of field: TypeDescriptor.Field) -> TypeDescriptor? {
        switch (component, field.type.kind) {
            case (.key, .dictionary(_, let value)): return value
            case (.index, .array(let element)), (.last, .array(let element)): return element
            default: return nil
        }
    }

    /// Joins the type a to-one relationship refers to, once per query, and returns its scope.
    private mutating func hop(_ field: TypeDescriptor.Field, from scope: Scope) throws(StoreError) -> Scope {
        if let inline = inlineScope(field, in: scope) { return inline }
        let row = try joinRow(field, of: scope)
        return try joinTarget(of: row, in: scope.level, type: field.type.resolvedTypeDescriptor, canBeNull: scope.canBeNull || field.type.isOptional)
    }

    /// Joins the stored value a join table row refers to, once per query, and returns its scope.
    private mutating func joinTarget(of row: Name<Table>, in level: Int, type: TypeDescriptor, canBeNull: Bool) throws(StoreError) -> Scope {
        if let target = queries[level].joinTargets[row.value] { return target }

        guard let table = schema.directTable(for: type.id) else { throw .typeNotPartOfSchema(type.rawType) }
        // the target shares the row's number: j3 → t3
        let alias = Name<Table>("t" + row.value.dropFirst())
        let on = equal(columns("id", holding: type, in: alias), columns("value", holding: type, in: row))
        queries[level].joins.append(Join.JoinsElement(joinOperator: .join(kind: .left),
                                                                  tableOrSubquery: aliased(table, as: alias),
                                                                  joinConstraint: .on(on)))

        let target = Scope(type: type, alias: alias, level: level, canBeNull: canBeNull)
        queries[level].joinTargets[row.value] = target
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
                if let related = try relatedComparison(lhs, op, rhs) { return related }
                let l = try resolve(lhs)
                try requireNilComparison(l, against: rhs)
                let r = try resolve(rhs)
                try requireNilComparison(r, against: lhs)
                return comparison(l.expression, op, r.expression)

            case .member(let lhs, let values):
                return try membership(lhs, in: values)

            case .matches(let value, let regex):
                let text = try operand(value).expression
                return .regexp(text, negated: false, regexp: bind(.regex(regex)))

            case .quantified(let collection, let quantifier, let inner, let element):
                return try quantified(collection, quantifier, inner, named: element)

            case .sql(let sql):
                return try expression(for: sql)
        }
    }

    /// Parsed on its own, so whatever the text has in it stays within its part of the filter.
    private mutating func expression(for sql: FilterSQL) throws(StoreError) -> Expression {
        var text = ""
        for piece in sql.pieces {
            switch piece {
                case .text(let string): text += string
                case .operand(let value): text += "(\(try self.sql(try operand(value).expression)))"
                case .filter(let node): text += "(\(try self.sql(try expression(for: node))))"
                case .list(let values):
                    let list = try values.map { value throws(StoreError) in try self.sql(try operand(value).expression) }
                    text += "(\(list.joined(separator: ", ")))"
            }
        }
        if let problem = sql.problem { throw .invalidSQL(text, reason: problem) }
        do {
            return try Expression(parsing: text)
        } catch {
            throw .invalidSQL(text, reason: "\(error)")
        }
    }

    private func sql(_ expression: Expression) throws(StoreError) -> String {
        do {
            return try expression.sql()
        } catch {
            throw .unknown(error)
        }
    }

    // MARK: - Comparing stored values

    /// One side of a comparison between stored values.
    private enum Side {
        /// A to-one relationship of `owner`'s type.
        case related(owner: Scope, field: TypeDescriptor.Field)
        /// The value for one key of `owner`'s dictionary `field`, or one element of its array, whose row is `row`.
        case keyed(owner: Scope, field: TypeDescriptor.Field, row: Name<Table>)
        /// The collection element a filter starts from, when it's a stored type.
        case element(Scope)
        /// An id that's a struct, or part of one.
        case inline(Scope)
        case record(TypeDescriptor, RecordValue)
    }

    /// The side `operand` is, if it's a stored value; nil for primitives, which compare as usual.
    private mutating func side(_ operand: FilterOperand) throws(StoreError) -> Side? {
        switch operand {
            case .record(let type, let value):
                return .record(type, value)
            case .path(let path) where path.isEmpty:
                let scope = try scope(path.root)
                return scope.value == nil ? .element(scope) : nil
            case .path(let path):
                switch try resolve(path).related {
                    case .field(let owner, let field)?: return .related(owner: owner, field: field)
                    case .keyed(let owner, let field, let row)?: return .keyed(owner: owner, field: field, row: row)
                    case .inline(let owner, let field)?: return side(field, of: owner)
                    case nil: return nil
                }
            default:
                return nil
        }
    }

    /// The side that a stored value held by another one is.
    private func side(_ field: TypeDescriptor.Field, of owner: Scope) -> Side {
        inlineScope(field, in: owner).map { .inline($0) } ?? .related(owner: owner, field: field)
    }

    /// `==` or `!=` between stored values: Identifiable ones by id, others field by field.
    /// Returns nil when the comparison is between primitives, or a relationship and nil.
    private mutating func relatedComparison(_ lhs: FilterOperand, _ op: FilterOperator, _ rhs: FilterOperand) throws(StoreError) -> Expression? {
        // only look closer when a stored value is involved, so other comparisons keep their errors and their order
        func isRecord(_ operand: FilterOperand) -> Bool { if case .record = operand { return true } else { return false } }
        func isPath(_ operand: FilterOperand) -> Bool { if case .path = operand { return true } else { return false } }
        guard isRecord(lhs) || isRecord(rhs) || (isPath(lhs) && isPath(rhs)) else { return nil }

        guard let l = try side(lhs), let r = try side(rhs) else { return nil }
        guard op == .equal || op == .notEqual else {
            throw .unsupportedKeyPath(root.rawType, field: "\(lhs)", reason: "stored values can only be compared with == and !=")
        }
        let equal = try matches(l, r)
        return op == .equal ? equal : !equal
    }

    private func storedType(of side: Side) -> TypeDescriptor {
        switch side {
            case .related(_, let field): return field.type.resolvedTypeDescriptor
            case .keyed(_, let field, _): return elementType(of: field)
            case .element(let scope), .inline(let scope): return scope.type
            case .record(let type, _): return type
        }
    }

    /// The id of the row a side refers to; NULL for a nil relationship.
    private mutating func identity(of side: Side) throws(StoreError) -> Array<Expression> {
        switch side {
            case .related(let owner, let field): return columns("value", holding: storedType(of: side), in: try joinRow(field, of: owner))
            case .keyed(_, _, let row): return columns("value", holding: storedType(of: side), in: row)
            case .element(let scope): return scope.id
            case .record(_, .identity(let id)): return id.columns.map { bind($0) }
            case .inline(let scope): throw .unsupportedValue(scope.type.rawType)
            case .record(let type, .fields):
                throw .unsupportedValue(type.rawType)
        }
    }

    /// Where a side's fields are, and what's NULL when it's a nil relationship.
    private mutating func target(of side: Side) throws(StoreError) -> (scope: Scope, presence: Expression?) {
        switch side {
            case .related(let owner, let field):
                let presence = try identity(of: side)[0]
                return (try hop(field, from: owner), presence)
            case .keyed(let owner, let field, let row):
                let presence = try identity(of: side)[0]
                return (try joinTarget(of: row, in: owner.level, type: elementType(of: field), canBeNull: true), presence)
            case .element(let scope):
                return (scope, nil)
            case .inline(let scope):
                return (scope, scope.canBeNull ? presence(of: scope) : nil)
            case .record(let type, _):
                throw .unsupportedValue(type.rawType)
        }
    }

    /// One of the columns of an id, which are either all NULL or none of them are.
    private func presence(of inline: Scope) -> Expression {
        inline.column(inline.type.parts?.first?.name ?? "")
    }

    private mutating func matches(_ l: Side, _ r: Side) throws(StoreError) -> Expression {
        switch (l, r) {
            case (.record, .record):
                throw .unsupportedValue(storedType(of: l).rawType)

            case (.record(_, .identity), _), (_, .record(_, .identity)):
                return identical(try identity(of: l), try identity(of: r))

            case (.record(_, .fields(let fields)), let other), (let other, .record(_, .fields(let fields))):
                let (scope, presence) = try target(of: other)
                let equal = try matches(scope, fields)
                // a nil relationship's columns are NULL, which would match a value whose fields are all nil
                guard let presence else { return equal }
                return Expression.notNull(presence) && equal

            default:
                let type = storedType(of: l)
                if type.isIdentifiable {
                    return identical(try identity(of: l), try identity(of: r))
                }
                let (left, leftPresence) = try target(of: l)
                let (right, rightPresence) = try target(of: r)
                var equal = try matches(left, right, as: type)
                for presence in [leftPresence, rightPresence].compactMap({ $0 }) {
                    equal = Expression.notNull(presence) && equal
                }
                // two nil relationships are equal, as two nil optionals are in Swift
                if let leftPresence, let rightPresence {
                    let bothNil = Expression.isNull(leftPresence) && Expression.isNull(rightPresence)
                    equal = bothNil || equal
                }
                return equal
        }
    }

    /// Every field of the value in `scope` equals the captured one.
    private mutating func matches(_ scope: Scope, _ fields: Array<(String, FilterOperand)>) throws(StoreError) -> Expression {
        var conditions = Array<Expression>()
        for (name, value) in fields {
            guard let field = scope.type.fields?.first(where: { $0.name == name }) else {
                throw .unsupportedKeyPath(scope.type.rawType, field: name, reason: "it isn't a stored field")
            }
            switch value {
                case .record(let type, let record):
                    conditions.append(try matches(side(field, of: scope), .record(type, record)))
                case .value(.null) where field.type.isComposite:
                    conditions.append(.isNull(try identity(of: .related(owner: scope, field: field))[0]))
                case .value(let v):
                    conditions.append(.equals(scope.column(name), negated: false, distinct: false, from: bind(v)))
                case .unsupported(let type):
                    throw .unsupportedValue(type.rawType)
                default:
                    throw .unsupportedKeyPath(scope.type.rawType, field: name, reason: "it can't be compared")
            }
        }
        return .all(conditions)
    }

    /// Every field of the value in `left` equals the same field of the value in `right`.
    private mutating func matches(_ left: Scope, _ right: Scope, as type: TypeDescriptor) throws(StoreError) -> Expression {
        var conditions = Array<Expression>()
        for field in type.fields ?? [] {
            if field.type.isCollection {
                throw .unsupportedKeyPath(type.rawType, field: field.name, reason: "a value holding a collection can't be compared")
            }
            if field.type.isComposite {
                conditions.append(try matches(side(field, of: left), side(field, of: right)))
            } else {
                conditions.append(.equals(left.column(field.name), negated: false, distinct: false, from: right.column(field.name)))
            }
        }
        return .all(conditions)
    }

    private mutating func bind(_ value: SQLiteValue) -> Expression {
        bindings.append(value)
        return .bindParameter(.nth(bindings.count))
    }

    /// A relationship has no stored form to compare, but whether it's there does.
    private func requireNilComparison(_ resolved: ResolvedOperand, against other: FilterOperand) throws(StoreError) {
        guard let related = resolved.related else { return }
        if case .value(.null) = other { return }
        if case .unsupported(let type) = other { throw .unsupportedValue(type.rawType) }
        let (owner, field) = related.origin
        throw .unsupportedKeyPath(owner.type.rawType, field: field.name, reason: "a relationship can only be compared to nil or a value of its type")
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

    private func arithmetic(_ l: Expression, _ op: ArithmeticOperator, _ r: Expression) -> Expression {
        switch op {
            case .add: return l + r
            case .subtract: return l - r
            case .multiply: return l * r
            case .divide: return l / r
            case .remainder: return l % r
            case .concatenate: return .binaryOperator(l, .concat, r)
        }
    }

    private mutating func membership(_ lhs: FilterOperand, in values: Array<FilterOperand>) throws(StoreError) -> Expression {
        // stored values have no single column to look up in a list, so each is compared in turn
        if values.contains(where: { if case .record = $0 { return true } else { return false } }) {
            return try expression(for: .or(values.map { .compare(lhs, .equal, $0) }))
        }
        let l = try resolve(lhs)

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

    // MARK: - Collections

    /// A stored collection: the rows `owner` has in the join table of its `field`.
    private struct Elements {
        let owner: Scope
        let field: TypeDescriptor.Field
        /// The type of the elements, which are in `column`.
        let type: TypeDescriptor
        let column: Name<Column>
        /// The elements are a dictionary's keys and values together.
        var areEntries = false
    }

    private mutating func elements(of collection: FilterOperand) throws(StoreError) -> Elements {
        guard case .path(let path) = collection, case .property(let last)? = path.last else {
            throw .unsupportedKeyPath(root.rawType, field: "\(collection)", reason: "only a stored collection can be searched")
        }

        // `keys` and `values` are properties of the dictionary, searched through its join table's columns
        if path.count >= 2, case .property(let parent) = path[path.count - 2] {
            let owner = try follow(path.dropping(last: 2))
            let field = owner.entry == nil ? try self.field(parent, in: owner) : nil
            if let field, case .dictionary(let key, let value) = field.type.kind, let keyPaths = field.type.resolvedType as? any DictionaryType.Type {
                if last == keyPaths.keysKeyPath { return Elements(owner: owner, field: field, type: key, column: "key") }
                if last == keyPaths.valuesKeyPath { return Elements(owner: owner, field: field, type: value, column: "value") }
            }
        }

        let owner = try follow(path.dropping(last: 1))
        if let entry = owner.entry { throw .unsupportedKeyPath(entry.owner.rawType, field: entry.field.name, reason: "its elements aren't collections") }
        let field = try self.field(last, in: owner)
        switch field.type.kind {
            case .array(let element), .set(let element):
                return Elements(owner: owner, field: field, type: element, column: "value")
            case .dictionary:
                guard let dictionary = field.type.resolvedType as? any DictionaryType.Type else { fallthrough }
                return Elements(owner: owner, field: field, type: TypeDescriptor.for(dictionary.elementType), column: "value", areEntries: true)
            default:
                throw .unsupportedKeyPath(owner.type.rawType, field: field.name, reason: "it isn't a collection")
        }
    }

    /// The query of a collection's elements, for a subquery that tests or counts them.
    private struct ElementQuery<Result> {
        /// What the elements' conditions compiled to.
        let result: Result
        let from: SelectCore.Source.From
        /// Picks out the collection's elements from everything in `from`; nil if that's all of it.
        let owned: Expression?

        func `where`(_ condition: Expression?) -> Expression {
            guard let owned, let condition else { return owned ?? condition ?? .literalValue(.true) }
            return owned && condition
        }
    }

    /// Runs `body`, whose paths may start at an element of the collection.
    private mutating func query<Result>(_ collection: FilterOperand, named name: FilterRoot?,
                                        _ body: (inout Self) throws(StoreError) -> Result) throws(StoreError) -> ElementQuery<Result> {
        switch collection {
            case .stored(let type):
                return try query(type, named: name, owned: { _ in nil }, body)

            case .referrers(let value, let owner, let keyPath):
                // these belong to the enclosing query
                guard let side = try side(value) else { throw .unsupportedValue(owner.rawType) }
                let identity = try identity(of: side)

                let scope = Scope(type: owner, alias: nil, level: queries.count)
                guard schema.directTable(for: owner.id) != nil else { throw .typeNotPartOfSchema(owner.rawType) }
                let field = try field(keyPath, in: scope)
                guard field.type.isCollection || field.type.isComposite else {
                    throw .unsupportedKeyPath(owner.rawType, field: field.name, reason: "it doesn't refer to a stored value")
                }
                let table = try joinTable(for: field, of: scope)
                let row = nextAliases().row
                // IN, so an owner whose collection holds the value twice is still one element
                var owners = selectOne(from: .tables([aliased(table, as: row)]), where: equal(columns("value", holding: storedType(of: side), in: row), identity))
                owners.resultColumns = List(columns("owner", holding: owner, in: row).map { .expression(expression: $0) })
                return try query(owner, named: name, owned: { .inStatement(.row($0.id), negated: false, owners) }, body)

            default:
                return try query(try elements(of: collection), named: name, body)
        }
    }

    /// Runs `body`, whose paths may start at a stored value of `type`.
    private mutating func query<Result>(_ type: TypeDescriptor, named name: FilterRoot?, owned: (Scope) -> Expression?,
                                        _ body: (inout Self) throws(StoreError) -> Result) throws(StoreError) -> ElementQuery<Result> {
        guard let table = schema.directTable(for: type.id) else { throw .typeNotPartOfSchema(type.rawType) }
        let scope = Scope(type: type, alias: nextAliases().target, level: queries.count)
        queries.append(Query(root: scope, name))
        let result = try body(&self)
        let finished = queries.removeLast()

        let join = Join(tableOrSubquery: aliased(table, as: scope.alias!), joins: finished.joins.isEmpty ? nil : List(finished.joins))
        return ElementQuery(result: result, from: .join(join), owned: owned(scope))
    }

    /// Runs `body`, whose paths may start at an element of the collection.
    private mutating func query<Result>(_ elements: Elements, named name: FilterRoot?,
                                        _ body: (inout Self) throws(StoreError) -> Result) throws(StoreError) -> ElementQuery<Result> {
        let table = try joinTable(for: elements.field, of: elements.owner)
        let aliases = nextAliases()
        var query: Query
        if elements.areEntries, case .dictionary(let key, let value) = elements.field.type.kind {
            let entry = Entry(owner: elements.owner.type, field: elements.field, key: key, value: value, row: aliases.row)
            query = Query(root: Scope(type: elements.type, alias: nil, level: queries.count, entry: entry), name)
        } else if elements.type.isComposite {
            let type = elements.type.resolvedTypeDescriptor
            guard let target = schema.directTable(for: type.id) else { throw .typeNotPartOfSchema(type.rawType) }
            query = Query(root: Scope(type: type, alias: aliases.target, level: queries.count), name)
            // every row refers to an element, so this join can be inner
            let on = equal(columns("id", holding: type, in: aliases.target), columns(elements.column, holding: type, in: aliases.row))
            query.joins.append(Join.JoinsElement(joinOperator: .join, tableOrSubquery: aliased(target, as: aliases.target), joinConstraint: .on(on)))
        } else {
            let value = Expression.columnName(nil, aliases.row, elements.column)
            query = Query(root: Scope(type: elements.type, alias: nil, level: queries.count, value: value), name)
        }

        queries.append(query)
        let result = try body(&self)
        let finished = queries.removeLast()

        let join = Join(tableOrSubquery: aliased(table, as: aliases.row), joins: finished.joins.isEmpty ? nil : List(finished.joins))
        return ElementQuery(result: result, from: .join(join), owned: equal(columns("owner", holding: elements.owner.type, in: aliases.row), elements.owner.id))
    }

    /// `EXISTS` for "some element matches"; `NOT EXISTS` an element that doesn't, for "every element matches".
    private mutating func quantified(_ collection: FilterOperand, _ quantifier: Quantifier, _ inner: FilterNode,
                                     named name: FilterRoot?) throws(StoreError) -> Expression {
        let query = try query(collection, named: name) { compiler throws(StoreError) in try compiler.expression(for: inner) }
        // a NULL condition has to count against "every": the Swift closure could only have returned false
        let test = quantifier == .any ? query.result : .equals(query.result, negated: true, distinct: false, from: .literalValue(.true))
        return .exists(negated: quantifier == .all, selectOne(from: query.from, where: query.where(test)))
    }

    private mutating func aggregate(_ aggregate: FilterAggregate) throws(StoreError) -> ResolvedOperand {
        let query = try query(aggregate.collection, named: aggregate.element) { compiler throws(StoreError) in
            let value: Expression? = if let value = aggregate.value { try compiler.operand(value).expression } else { nil }
            let condition: Expression? = aggregate.condition.isAlwaysTrue ? nil : try compiler.expression(for: aggregate.condition)
            return (value: value, condition: condition)
        }
        let value = query.result.value ?? .literalValue(.integer(1))

        let result: Expression
        var isNullable = false
        switch aggregate.function {
            case .count: result = .function("count", .star, nil, nil)
            // sum is NULL for no rows; total is 0 but always floating point
            case .sum: result = function("coalesce", function("sum", value), 0)
            case .total: result = function("total", value)
            case .minimum: (result, isNullable) = (function("min", value), true)
            case .maximum: (result, isNullable) = (function("max", value), true)
            case .average: (result, isNullable) = (function("avg", value), true)
        }

        var select = selectOne(from: query.from, where: query.where(query.result.condition))
        select.resultColumns = [.expression(expression: result)]
        return ResolvedOperand(expression: .select(select), canBeNull: isNullable)
    }

    // MARK: - Operands

    private struct ResolvedOperand {
        let expression: Expression
        let canBeNull: Bool
        /// Set when the operand is a stored value, which compares to nil or another stored value.
        var related: Related? = nil
    }

    private enum Related {
        /// A to-one relationship of `owner`'s type.
        case field(owner: Scope, field: TypeDescriptor.Field)
        /// The value for one key of `owner`'s dictionary `field`, or one element of its array, whose row is `row`.
        case keyed(owner: Scope, field: TypeDescriptor.Field, row: Name<Table>)
        /// An id of `owner`'s type that's a struct, or part of one.
        case inline(owner: Scope, field: TypeDescriptor.Field)

        var origin: (Scope, TypeDescriptor.Field) {
            switch self {
                case .field(let owner, let field), .keyed(let owner, let field, _), .inline(let owner, let field): return (owner, field)
            }
        }
    }

    /// An operand whose value is a single expression.
    private mutating func operand(_ operand: FilterOperand) throws(StoreError) -> ResolvedOperand {
        let resolved = try resolve(operand)
        if let related = resolved.related {
            let (owner, field) = related.origin
            let type: TypeDescriptor = if case .keyed = related { elementType(of: field) } else { field.type }
            if inlineScope(field, in: owner) != nil || type.idParts != nil {
                throw .unsupportedKeyPath(owner.type.rawType, field: field.name, reason: "its id is stored as several values, so only its properties can be used here")
            }
        }
        return resolved
    }

    /// An operand that might only be comparable to nil or another stored value.
    private mutating func resolve(_ operand: FilterOperand) throws(StoreError) -> ResolvedOperand {
        switch operand {
            case .value(let value):
                return ResolvedOperand(expression: bind(value), canBeNull: value == .null)
            case .unsupported(let type), .record(let type, _):
                throw .unsupportedValue(type.rawType)
            case .path(let path):
                return try resolve(path)
            case .coalesce(let value, let fallback):
                let v = try self.operand(value)
                let f = try self.operand(fallback)
                return ResolvedOperand(expression: function("coalesce", v.expression, f.expression), canBeNull: v.canBeNull && f.canBeNull)
            case .call(let swift, let arguments):
                let function = bind(.function(swift))
                let resolved = try arguments.map { argument throws(StoreError) in try self.operand(argument) }
                return ResolvedOperand(expression: .function(Name(FilterFunction.sqlName), .arguments(expressions: List([function] + resolved.map(\.expression))), nil, nil),
                                       canBeNull: resolved.contains(where: \.canBeNull))
            case .sqlFunction(let name, let arguments):
                let resolved = try arguments.map { argument throws(StoreError) in try self.operand(argument) }
                return ResolvedOperand(expression: .function(Name(name), .arguments(expressions: List(resolved.map(\.expression))), nil, nil),
                                       canBeNull: resolved.contains(where: \.canBeNull))
            case .isEmpty(let value, let empty):
                // ==, not IS: whether a nil is empty is nil
                let v = try self.operand(value)
                return ResolvedOperand(expression: v.expression == bind(empty), canBeNull: v.canBeNull)
            case .arithmetic(let lhs, let op, let rhs):
                let l = try self.operand(lhs)
                let r = try self.operand(rhs)
                return ResolvedOperand(expression: arithmetic(l.expression, op, r.expression), canBeNull: l.canBeNull || r.canBeNull)
            case .aggregate(let aggregate):
                return try self.aggregate(aggregate)
            case .stored(let type), .referrers(_, let type, _):
                throw .unsupportedKeyPath(type.rawType, field: "self", reason: "collections can only be filtered with contains, allSatisfy, count or isEmpty")
            case .member(_, let keyPath):
                throw .unsupportedKeyPath(root.rawType, field: "\(keyPath)", reason: "only stored properties can be followed")
        }
    }

    /// Follows every component as a to-one relationship or a dictionary's stored value, joining as it goes.
    private mutating func follow(_ path: FilterPath) throws(StoreError) -> Scope {
        var scope = try scope(path.root)
        let components = path.components
        var index = components.startIndex
        while index < components.endIndex {
            guard case .property(let keyPath) = components[index] else {
                throw .unsupportedKeyPath(scope.type.rawType, field: "[key]", reason: "only a stored dictionary or array can be looked up by key or index")
            }
            let next = components.index(after: index)
            if let entry = scope.entry {
                guard half(keyPath, of: entry) == "value", entry.value.isComposite else {
                    throw .unsupportedKeyPath(entry.owner.rawType, field: entry.field.name, reason: "only the properties of a stored type can be filtered on")
                }
                scope = try joinTarget(of: entry.row, in: scope.level, type: entry.value.resolvedTypeDescriptor, canBeNull: false)
                index = next
                continue
            }
            let field = try self.field(keyPath, in: scope)
            if next < components.endIndex, let value = elementType(components[next], of: field) {
                guard value.isComposite else {
                    throw .unsupportedKeyPath(scope.type.rawType, field: field.name, reason: "\(value.name) is stored as a single value, so its properties can't be filtered on")
                }
                let row = try joinElement(components[next], of: field, in: scope)
                scope = try joinTarget(of: row, in: scope.level, type: value.resolvedTypeDescriptor, canBeNull: true)
                index = components.index(after: next)
                continue
            }
            if field.type.isCollection {
                throw .unsupportedKeyPath(scope.type.rawType, field: field.name, reason: "a collection's elements can only be filtered with contains(where:) or allSatisfy(_:)")
            }
            guard field.type.isComposite else {
                throw .unsupportedKeyPath(scope.type.rawType, field: field.name, reason: "\(field.type.name) is stored as a single value, so its properties can't be filtered on")
            }
            scope = try hop(field, from: scope)
            index = next
        }
        return scope
    }

    private mutating func resolve(_ path: FilterPath) throws(StoreError) -> ResolvedOperand {
        guard let last = path.last else {
            let scope = try scope(path.root)
            if let value = scope.value { return ResolvedOperand(expression: value, canBeNull: false) }
            throw .unsupportedKeyPath(scope.type.rawType, field: "self", reason: "only a primitive element can be compared directly")
        }

        guard case .property(let lastKeyPath) = last else {
            // a dictionary's value for a key, or an array's element; nil when there's no row for it
            guard path.count >= 2, case .property(let keyPath) = path[path.count - 2] else {
                throw .unsupportedKeyPath(root.rawType, field: "[key]", reason: "only a stored dictionary or array can be looked up by key or index")
            }
            let owner = try follow(path.dropping(last: 2))
            let field = try self.field(keyPath, in: owner)
            guard let value = elementType(last, of: field) else {
                throw .unsupportedKeyPath(owner.type.rawType, field: field.name, reason: "only a stored dictionary or array can be looked up by key or index")
            }
            let row = try joinElement(last, of: field, in: owner)
            let expression = columns("value", holding: value, in: row)[0]
            if value.isComposite {
                return ResolvedOperand(expression: expression, canBeNull: true, related: .keyed(owner: owner, field: field, row: row))
            }
            return ResolvedOperand(expression: expression, canBeNull: true)
        }

        // `count` and `isEmpty` are properties of the collection, not of a stored type
        if path.count >= 2, case .property(let parent) = path[path.count - 2] {
            let owner = try follow(path.dropping(last: 2))
            if owner.entry == nil {
                let field = try self.field(parent, in: owner)
                if field.type.isCollection { return try size(of: field, in: owner, keyPath: lastKeyPath) }
            }
        }

        let scope = try follow(path.dropping(last: 1))
        if let entry = scope.entry {
            guard let column = half(lastKeyPath, of: entry) else { throw .unknownKeyPath(scope.type.rawType, lastKeyPath) }
            let holding = column == "value" ? entry.value : entry.key
            var resolved = ResolvedOperand(expression: columns(column, holding: holding, in: entry.row)[0], canBeNull: false)
            if column == "value", entry.value.isComposite {
                // the value is in this query, even though the dictionary's owner may not be
                resolved.related = .keyed(owner: Scope(type: entry.owner, alias: nil, level: scope.level), field: entry.field, row: entry.row)
            }
            return resolved
        }
        let field = try self.field(lastKeyPath, in: scope)
        let type = field.type
        if type.isCollection {
            throw .unsupportedKeyPath(scope.type.rawType, field: field.name, reason: "collections can only be filtered with contains, allSatisfy, count or isEmpty")
        }
        if type.isComposite {
            if let inline = inlineScope(field, in: scope) {
                return ResolvedOperand(expression: presence(of: inline), canBeNull: scope.canBeNull, related: .inline(owner: scope, field: field))
            }
            let row = try joinRow(field, of: scope)
            return ResolvedOperand(expression: columns("value", holding: type, in: row)[0], canBeNull: scope.canBeNull || type.isOptional,
                                   related: .field(owner: scope, field: field))
        }
        guard type.primitiveSingleValueType != nil else {
            throw .unsupportedKeyPath(scope.type.rawType, field: field.name, reason: "\(type.name) isn't a stored primitive")
        }

        if scope.prefix != nil { return ResolvedOperand(expression: scope.column(field.name), canBeNull: scope.canBeNull) }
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
        let owned = equal(columns("owner", holding: owner.type, in: alias), owner.id)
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
            size = .when(nil, [Expression.Branch(when: .isNull(owner.id[0]), then: .literalValue(.null))], else: size)
        }
        return ResolvedOperand(expression: size, canBeNull: owner.canBeNull)
    }

    // MARK: - Helpers

    /// The type of a dictionary's values or an array's elements.
    private func elementType(of field: TypeDescriptor.Field) -> TypeDescriptor {
        switch field.type.kind {
            case .dictionary(_, let value): return value.resolvedTypeDescriptor
            case .array(let element): return element.resolvedTypeDescriptor
            default: return field.type
        }
    }

    /// The schema field `keyPath` refers to in `scope`'s type. Computed properties have none.
    private func field(_ keyPath: AnyKeyPath, in scope: Scope) throws(StoreError) -> TypeDescriptor.Field {
        guard let field = field(matching: keyPath, in: scope.type) else { throw .unknownKeyPath(scope.type.rawType, keyPath) }
        return field
    }

    private func field(matching keyPath: AnyKeyPath, in type: TypeDescriptor) -> TypeDescriptor.Field? {
        guard let fields = type.fields else { return nil }
        if let match = fields.first(where: { $0.keyPath == keyPath }) { return match }

        // a key path to a computed property can't be told apart from another by anything but how it's described
        if let id = type.computedIDField, id.keyPath == keyPath ||
            (isEqual(keyPath.erasedRootType, type.rawType) && keyPath.debugDescription == id.keyPath.debugDescription) {
            return id
        }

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
            case .regex, .function, .tuple: preconditionFailure("A filter's functions can only be bound")
        }
    }

    private func function(_ name: String, _ arguments: Expression...) -> Expression {
        .function(Name(name), .arguments(expressions: List(arguments)), nil, nil)
    }
}
