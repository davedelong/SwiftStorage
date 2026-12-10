//
//  Statements.swift
//  ORM
//

import SQLiteSyntax

// Every statement is built from SQLiteSyntax, so names are quoted and the SQL is checked against the linked SQLite.

extension BeginStatement {
    /// `deferred` takes no lock until the first statement; otherwise it takes the write lock straight away.
    static func transaction(deferred: Bool) -> Self {
        Self(begin: deferred ? .deferred : .immediate, transaction: Transaction())
    }
}

extension CommitStatement {
    static var transaction: Self { Self(keyword: .commit, transaction: Transaction()) }
}

extension RollbackStatement {
    static var transaction: Self { Self(transaction: Transaction()) }

    /// Undoes what was done since the savepoint, which stays open.
    static func to(_ savepoint: Name<Savepoint>) -> Self {
        Self(to: To(savepoint: true, savepointName: savepoint))
    }
}

extension ReleaseStatement {
    static func savepoint(_ name: Name<Savepoint>) -> Self {
        Self(savepoint: true, savepointName: name)
    }
}

extension Select {

    /// `SELECT expressions FROM table [WHERE condition]`
    static func results(_ expressions: Array<Expression>, from table: Name<Table>, where condition: Expression? = nil) -> Select {
        var select = Select.star(from: table)
        select.resultColumns = List(expressions.map { ResultColumn.expression(expression: $0) })
        select.where = condition
        return select
    }

    /// `SELECT columns FROM table [WHERE condition]`
    static func columns(_ columns: Array<Name<SQLiteSyntax.Column>>, from table: Name<Table>, where condition: Expression? = nil) -> Select {
        results(columns.map { .columnName(nil, nil, $0) }, from: table, where: condition)
    }

    /// A row if any row of `table` matches `condition`, and none otherwise.
    static func anyRow(of table: Name<Table>, where condition: Expression? = nil) -> Select {
        var select = results([1], from: table, where: condition)
        select.limit = Limit(limit: 1)
        return select
    }

    /// Reading anything is what tells a connection about the file, such as that it uses WAL.
    static var schemaCount: Select {
        results([.function("count", .star, nil, nil)], from: "sqlite_schema")
    }
}

extension Expression {

    /// Whether the row of `columns` isn't one that `select` produces.
    internal static func columns(_ columns: Array<Name<SQLiteSyntax.Column>>, notIn select: Select) -> Expression {
        .inStatement(.row(columns.map { .columnName(nil, nil, $0) }), negated: true, select)
    }

    /// `max(expression)`, the aggregate.
    internal static func maximum(_ expression: Expression) -> Expression {
        .function("max", .arguments(expressions: [expression]), nil, nil)
    }
}
