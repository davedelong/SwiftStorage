//
//  ValueBuilder.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

/// The rows some values were saved as.
internal struct StoredRows: Sendable {

    struct Key: Hashable {
        let type: ObjectIdentifier
        let id: SQLiteValue
    }

    struct JoinRow {
        let key: SQLiteValue?
        let order: Int64?
        let value: SQLiteValue
    }

    struct Record {
        let columns: Dictionary<String, SQLiteValue>
        /// Join rows by field name.
        var related = Dictionary<String, Array<JoinRow>>()
    }

    var records = Dictionary<Key, Record>()
}

/// Constructs values from the rows they were saved as, building each referenced value before the value that holds it.
internal struct ValueBuilder {

    private let schema: Schema
    private let rows: StoredRows

    private var built = Dictionary<StoredRows.Key, Any>()
    /// Values being assembled, to catch rows that refer to each other in a cycle instead of recursing forever.
    private var building = Set<StoredRows.Key>()

    init(schema: Schema, rows: StoredRows) {
        self.schema = schema
        self.rows = rows
    }

    /// The value of `type` with this id, which must be one of the rows.
    mutating func construct(_ type: TypeDescriptor, id: SQLiteValue) throws -> Any {
        let key = StoredRows.Key(type: type.id, id: id)
        if let existing = built[key] { return existing }

        guard let record = rows.records[key], let fields = type.fields else {
            throw StoreError.cannotConstruct(type.rawType, reason: "no row with id \(id)")
        }
        guard building.insert(key).inserted else {
            throw StoreError.cannotConstruct(type.rawType, reason: "the row with id \(id) refers back to itself")
        }
        defer { building.remove(key) }

        let relatedTables = Dictionary(uniqueKeysWithValues: schema.multiValueTables(for: type.id).compactMap { table in
            if case .multiValue(_, let field) = table.kind { return (field, table) }
            return nil
        })

        var values = Dictionary<String, Any>()
        for field in fields {
            if let stored = record.columns[field.name] {
                guard let value = stored.decode(as: field.type.rawType) else {
                    throw StoreError.unreadableValue(type.rawType, field: field.name)
                }
                values[field.name] = value
            } else if let table = relatedTables[field.name] {
                values[field.name] = try relatedValue(of: field, owner: type, rows: record.related[field.name] ?? [], in: table)
            } else {
                throw StoreError.cannotConstruct(type.rawType, reason: "no storage for \(field.name)")
            }
        }

        let value: Any
        do {
            value = try SwiftStorage.construct(type.rawType, values: values)
        } catch {
            throw StoreError.cannotConstruct(type.rawType, reason: "\(error)")
        }
        built[key] = value
        return value
    }

    private mutating func relatedValue(of field: TypeDescriptor.Field, owner: TypeDescriptor,
                                       rows: Array<StoredRows.JoinRow>, in table: StoredTable) throws -> Any {
        let unreadable = StoreError.unreadableValue(owner.rawType, field: field.name)
        let target: TypeDescriptor? = table.columns.compactMap {
            if case .foreignKey("value", let target, _) = $0 { return target }
            return nil
        }.first

        func element(_ stored: SQLiteValue, as type: TypeDescriptor) throws -> Any {
            if let target { return try construct(target, id: stored) }
            guard let value = stored.decode(as: type.rawType) else { throw unreadable }
            return value
        }

        switch field.type.kind {
            case .composite:
                // a to-one relationship: one row, whose value is NULL when the relationship is empty
                guard rows.count <= 1, let target else { throw unreadable }
                guard let row = rows.first, row.value != .null else {
                    guard let optional = field.type.rawType as? any OptionalType.Type else { throw unreadable }
                    return optional.nilValue
                }
                return try construct(target, id: row.value)

            case .array(let elementType):
                let elements = try rows.sorted { ($0.order ?? 0) < ($1.order ?? 0) }.map { try element($0.value, as: elementType) }
                guard let array = field.type.rawType as? any ArrayType.Type, let value = array.make(from: elements) else { throw unreadable }
                return value

            case .set(let elementType):
                let elements = try rows.map { try element($0.value, as: elementType) }
                guard let set = field.type.rawType as? any SetType.Type, let value = set.make(from: elements) else { throw unreadable }
                return value

            case .dictionary(let keyType, let valueType):
                let pairs = try rows.map { row -> (Any, Any) in
                    guard let key = row.key?.decode(as: keyType.rawType) else { throw unreadable }
                    return (key, try element(row.value, as: valueType))
                }
                guard let dictionary = field.type.rawType as? any DictionaryType.Type, let value = dictionary.make(from: pairs) else { throw unreadable }
                return value

            case .singleValue, .unknown:
                throw unreadable
        }
    }
}
