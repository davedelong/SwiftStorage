//
//  QueryPage.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import SQLiteSyntax

/// Where a row is among everything a query asks for.
internal struct QueryPosition: Sendable {
    /// What the row is sorted by.
    fileprivate let sort: Array<SQLiteValue>
    fileprivate let rowid: SQLiteValue
}

/// Some of the values that a query asks for.
internal struct QueryPage<T> {
    let values: Array<T>
    /// The position of the last one; nil if there aren't any.
    let end: QueryPosition?
}

extension StoreOperations {

    /// Up to `count` of the values `query` asks for, starting after `position`, or from its offset.
    func page<T>(of query: Query<T>, after position: QueryPosition?, count: Int) throws -> QueryPage<T> {
        let select = try schema.pageSelect(query, after: position, count: count)
        let rows = try executor.query(select.sql, select.bindings)

        let type = TypeDescriptor.for(T.self)
        let idCount = type.idColumns("id").count
        var fetcher = ValueFetcher(schema: schema, executor: executor)
        let values = try fetcher.fetch(type, ids: rows.map { type.id(fromColumns: $0.prefix(idCount)) }).map { $0 as! T }
        return QueryPage(values: values, end: rows.last.map { QueryPosition(sort: Array($0.dropFirst(idCount + 1)), rowid: $0[idCount]) })
    }
}

extension Schema {

    /// Selects the id of each value on a page, followed by its position.
    fileprivate func pageSelect<T>(_ query: Query<T>, after position: QueryPosition?, count: Int) throws -> (sql: SQL, bindings: Array<SQLiteValue>) {
        guard let table = directTable(for: TypeDescriptor.for(T.self).id) else { throw StoreError.typeNotPartOfSchema(T.self) }
        let compiled = try FilterCompiler.compile(query.filter, sort: query.sort, schema: self)
        var bindings = compiled.bindings
        func bind(_ value: SQLiteValue) -> Expression {
            bindings.append(value)
            return .bindParameter(.nth(bindings.count))
        }

        // skipping to a position instead of counting, so a later page doesn't have to read the ones before it,
        // and isn't thrown off if any of them are deleted
        let rowid = Expression.columnName(nil, table.tableName, "rowid")
        var condition = compiled.condition
        if let position {
            var isAfter = rowid > bind(position.rowid)
            for (term, value) in zip(compiled.orderBy, position.sort).reversed() {
                let isTied = Expression.equals(term.expression, negated: false, distinct: false, from: bind(value)) && isAfter
                isAfter = term.isAfter(value, bind: bind) || isTied
            }
            condition = condition && isAfter
        }

        let columns = table.sqlNames("id").map { .columnName(nil, table.tableName, $0) } + [rowid] + compiled.orderBy.map(\.expression)
        var select = Select(selectCore: .select(resultColumns: List(columns.map { .expression(expression: $0) }),
                                                source: .from(from: compiled.from, where: condition)))
        select.orderBy = OrderBy(terms: List(compiled.orderBy + [OrderingTerm(expression: rowid)]))
        let offset = position == nil ? query.offset : 0
        select.limit = Limit(limit: bind(.integer(Int64(count))), offset: offset > 0 ? .offset(bind(.integer(Int64(offset)))) : nil)
        return (try SQL(select), bindings)
    }
}

extension OrderingTerm {

    /// Whether a row is sorted after one where the expression is `value`.
    fileprivate func isAfter(_ value: SQLiteValue, bind: (SQLiteValue) -> Expression) -> Expression {
        let isAscending = sortDirection != .descending
        let nullsAreFirst = nulls.map { $0 == .first } ?? isAscending

        if value == .null { return nullsAreFirst ? .notNull(expression) : .literalValue(.false) }
        let isPast = isAscending ? expression > bind(value) : expression < bind(value)
        return nullsAreFirst ? isPast : isPast || .isNull(expression)
    }
}
