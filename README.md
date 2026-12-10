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

Types that a stored type refers to (`Person` above) are stored too.

For more, see [Usage](Sources/SwiftStorage/SwiftStorage.docc/Usage.md), and articles on [reading](Sources/SwiftStorage/SwiftStorage.docc/ReadingStores.md), [writing](Sources/SwiftStorage/SwiftStorage.docc/WritingStores.md), [observing](Sources/SwiftStorage/SwiftStorage.docc/ObservingStores.md), and [migrating](Sources/SwiftStorage/SwiftStorage.docc/MigratingStores.md) stores.

## Caveats

- Some changes to types can't be migrated; see [Migration](Sources/SwiftStorage/SwiftStorage.docc/MigratingStores.md)
- Deletion logic may change
    - if you delete an `Identifiable` object that is referenced by another type, should that deletion A) fail, because the other object requires it (current behavior) or B) also delete the other object?

## Potential Enhancements

- `Codable` support: storing fields of types that aren't otherwise supported, such as enums with associated values, by encoding them
