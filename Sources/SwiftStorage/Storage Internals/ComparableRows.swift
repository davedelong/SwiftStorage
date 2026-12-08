//
//  ComparableRows.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

/// Rows in a form where two that are equal would make the same values.
///
/// They may not be the same rows. Saving a value gives any non-Identifiable values it holds new rows, with new ids,
/// and the rows of sets and dictionaries can be in any order.
internal struct ComparableRows: Equatable {

    private indirect enum Element: Hashable {
        /// A primitive, or the id of an Identifiable value.
        case stored(SQLiteValue)
        case nested(Value)
    }

    private struct Position: Hashable {
        let key: SQLiteValue?
        let order: Int64?
        let element: Element
    }

    private struct Value: Hashable {
        var columns: Dictionary<String, SQLiteValue>
        /// How many of each element there are, by field name.
        var related = Dictionary<String, Dictionary<Position, Int>>()
    }

    /// The values with ids that mean something.
    private var values = Dictionary<StoredRows.Key, Value>()

    /// - Parameter type: The type of the values the rows are for, whose ids are compared even if it's not Identifiable.
    init(_ rows: StoredRows, of type: TypeDescriptor, schema: Schema) {
        // the non-Identifiable types that each type's fields hold
        var nestedTypes = Dictionary<ObjectIdentifier, Dictionary<String, ObjectIdentifier>>()
        var identified: Set = [type.id]
        for table in schema.storedTables {
            switch table.kind {
                case .direct(let type):
                    if type.isIdentifiable { identified.insert(type.id) }
                case .multiValue(let owner, let field):
                    for case .foreignKey("value", let target, _) in table.columns where target.isIdentifiable == false {
                        nestedTypes[owner.id, default: [:]][field] = target.id
                    }
            }
        }

        // the keys of the values being compared, in case a row somehow contains itself
        var path = Set<StoredRows.Key>()

        func makeValue(_ key: StoredRows.Key, _ record: StoredRows.Record, hasID: Bool) -> Value {
            path.insert(key)
            defer { path.remove(key) }

            var value = Value(columns: record.columns)
            if hasID == false { value.columns["id"] = nil }
            for (field, joins) in record.related {
                let nested = nestedTypes[key.type]?[field]
                for join in joins {
                    var element = Element.stored(join.value)
                    if let nested {
                        let key = StoredRows.Key(type: nested, id: join.value)
                        if path.contains(key) == false, let record = rows.records[key] {
                            element = .nested(makeValue(key, record, hasID: false))
                        }
                    }
                    value.related[field, default: [:]][Position(key: join.key, order: join.order, element: element), default: 0] += 1
                }
            }
            return value
        }

        for (key, record) in rows.records where identified.contains(key.type) {
            values[key] = makeValue(key, record, hasID: true)
        }
    }
}
