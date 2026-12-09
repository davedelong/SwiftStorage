# SwiftStorage

SwiftStorage is a package to vastly simplify persisting plain Swift structs in an automatically-created SQLite database.

This experimental package requires macOS 15 and Swift 6.3.

## Quick Start

```swift
import SwiftStorage

struct Person: Identifiable {
    let id: String
    var name: String
}

struct Book: Identifiable {
    let id: Int
    var title: String
    var author: Person
    var editor: Person?
    var tags: Set<String>
    var ratings: Dictionary<String, Int>
}

let store = try Store(storing: Book.self)
try await store.save(book1, book2)
let books = try await store.fetchAll(Book.self)
let people = try await store.fetchAll(Person.self)
let ada = try await store.fetch(Person.self, id: "ada")
try await store.delete(book1)
```

Types referenced by a schema type (`Person` above) are part of the schema too.

## Usage

`SwiftStorage` uses the Swift runtime to analyze the types its given and automatically constructs tables in a SQLite database to store values.

By default, `SwiftStorage` can store any of the following values:

- **Structs** composed entirely of primitive values, arrays, sets, and dictionaries.
- **Primitives** of type `Bool`, integers, `Float`, `Double`, `Decimal`, `Date`, `String`, `Character`, `UUID`, `URL`, `Data`
- **RawRepresentable** types that are ultimately backed by a primitive value
- **Collections** of type `Array`, `Set` and `Dictionaries` (with primitive keys). Collections can't be optional, nested, or hold optionals.
- **Optionals** of primitive values or other structs

## Location

By default, a store's database is in the user's Application Support folder, at `<name>/<name>.sqlite`, where the name is the app's bundle identifier (or the process's name, if it doesn't have one). To put it somewhere else:

```swift
let store = try Store(storing: Book.self, location: .file(url))
let temporary = try Store(storing: Book.self, location: .memory)
```

## Fetching

```swift
let book = try await store.fetch(Book.self, id: 1)                  // nil if it's not stored
let books = try await store.fetch(Book.self, ids: [3, 1, 2])        // in that order, without any that aren't stored
let tagged = try await store.fetch(Book.self) { $0.tags.contains("swift") }
```

The tables' relationships to each other are indexed automatically.

## Changing Many Values

```swift
try await store.update(Book.self, where: { $0.author.id == "ada" }) { $0.tags.insert("classic") }
try await store.delete(Book.self) { $0.title.isEmpty }
```

Both return how many values there were, and either change all of them or, if something goes wrong, none of them. An update can't change a value's `id`.

## Transactions

```swift
try await store.transaction { transaction in
    guard var book = try transaction.fetch(Book.self, id: 1) else { return }
    book.title = "Second Edition"
    try transaction.save(book)
    try transaction.delete(Book.self) { $0.title == "First Edition" }
}
```

If the closure throws an error, everything it did is undone. The closure isn't `async`, so nothing else can use the store until it's done, and observed queries only update once, at the end.

## Saving

Saving a value that's already stored only writes what's different about it. If nothing is, then nothing is written, and observed queries aren't updated.

## Identity

A type that is `Identifiable` with a *stored* `id` property is uniquely referenced by that id in the database:

- Saving a value whose id is already stored updates and replaces the existing saved value
- Identified values are *uniqued*

## Caveats

- Only one `Store` in a process can have a particular database file open, including the default one
- Simple migrations: optional fields can be added, and non-`id` fields may be removed. Just about everything else is an error
- Deletion logic may change
    - if you delete an `Identifiable` object that is referenced by another type, should that deletion A) fail, because the other object requires it (current behavior) or B) also delete the other object?

## Potential Enhancements

- `Codable` support: storing fields of types that aren't otherwise supported, such as enums with associated values, by encoding them
