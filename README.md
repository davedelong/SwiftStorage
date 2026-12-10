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

## Usage

### Defining Types

Define your schema as simple Swift structs and RawRepresentable enums:

```swift
struct Author: Identifiable {
    let id: String
    var name: String
}

struct Book: Identifiable {
    enum Format: String {
        case hardcover, paperback, ebook
    }

    struct Review {
        var stars: Int
        var text: String
    }

    let id: Int
    var title: String
    var author: Author
    var editor: Author?
    var format: Format
    var published: Date
    var isAvailable: Bool
    var tags: Set<String>
    var reviews: Array<Review>
}
```

SwiftStorage supports:
- Pprimitive types (`Bool`, integers, `Float`, `Double`, `Decimal`, `Date`, `String`, `Character`, `UUID`, `URL`, `Data`)
- RawRepresentable types backed by a primitive
- `Array`, `Set`, and `Dictionary` values (with primitive keys)
- Structs made of any of these
- Optionals of primitives or structs (but not collections)

It a struct conforms to `Identifiable`, it is stored once and shared by every value that refers to it.

### Opening a Store

```swift
let store = try Store(storing: Book.self)
```

The types that `Book` refers to (`Author` and `Review`) are part of the store too. Pass more than one type to store types that aren't related.

By default, a store's database is in the user's Application Support folder, at `<name>/<name>.sqlite`, where the name is the app's bundle identifier (or the process's name, if it doesn't have one). To put it somewhere else:

```swift
let store = try Store(storing: Book.self, location: .file(url))
let temporary = try Store(storing: Book.self, location: .memory)
```

### Saving

```swift
try await store.save(book)
try await store.save(book, otherBook, ada)
try await store.save(contentsOf: books)
```

Saving several values at once, or a whole array of them, does it all in one transaction, and observed queries are updated once. Saving a book saves its author and editor too. Saving a value whose id is already stored replaces it, but only writes what's different about it. If nothing is, then nothing is written, and observed queries aren't updated.

### Fetching

```swift
let books = try await store.fetchAll(Book.self)
let book = try await store.fetch(Book.self, id: 1)              // nil if it's not stored
let some = try await store.fetch(Book.self, ids: [3, 1, 2])     // in that order, without any that aren't stored
let authors = try await store.fetchAll(Author.self)
```

Fetching doesn't wait for anything that's being saved, such as by a long transaction. It finds whatever was stored before that. (In-memory stores do one thing at a time.)

### Filtering

A filter is a closure that looks like Swift, and is turned into SQL:

```swift
let classics = try await store.fetch(Book.self) { $0.published < cutoff && $0.format != .ebook }
let titled = try await store.fetch(Book.self) { $0.title.hasPrefix("The ") || $0.title.contains("Swift") }
let byAda = try await store.fetch(Book.self) { $0.author.name == "Ada" }
let unedited = try await store.fetch(Book.self) { $0.editor == nil }
let tagged = try await store.fetch(Book.self) { $0.tags.contains("swift") }
let liked = try await store.fetch(Book.self) { $0.reviews.contains { $0.stars >= 4 } }
let loved = try await store.fetch(Book.self) { $0.reviews.allSatisfy { $0.stars == 5 } }
let available = try await store.fetch(Book.self) { $0.isAvailable }
let unavailable = try await store.fetch(Book.self) { !$0.isAvailable }
```

Filters can follow relationships (`$0.author.name`), look inside collections, and match text with regexes (`$0.title.contains(/[0-9]+/)`). Filtering on a property that isn't stored, such as a computed one, throws `StoreError.unknownKeyPath`.

The tables' relationships to each other are indexed automatically.

### Sorting, Limits, and Counting

```swift
let newest = try await store.fetch(Book.self, sort: { $0.published.descending() }, limit: 10) { $0.isAvailable }
let page = try await store.fetchAll(Book.self, sort: { $0.author.name.ascending(); $0.title.ascending() }, limit: 20, offset: 40)
let first = try await store.first(Book.self, sort: { $0.title.ascending() })
let ebooks = try await store.count(of: Book.self) { $0.format == .ebook }
let anyUntagged = try await store.exists(Book.self) { $0.tags.isEmpty }
```

To describe a query once and use it in more than one place:

```swift
let recent = Query(Book.self, sort: { $0.published.descending() }, limit: 10) { $0.isAvailable }
let recentBooks = try await store.fetch(recent)
let howMany = try await store.count(recent)
```

### Going Through Many Values

To go through a lot of values without having all of them in memory at once, iterate over them:

```swift
for try await book in store.values(Book.self, where: { $0.tags.contains("swift") }) {
    print(book.title)
}
```

They're fetched 100 at a time. The store can be changed in the meantime; a value that's saved or deleted during the loop might or might not be part of it, but every other value is part of it exactly once. If the task is cancelled, the loop stops fetching and throws.

### Reading Several Things at Once

To fetch several things from the same moment, so that nothing is saved in between, read them together:

```swift
let (ada, adasBooks) = try await store.read { reader in
    (try reader.fetch(Author.self, id: "ada"), try reader.fetch(Book.self) { $0.author.id == "ada" })
}
```

The closure's `reader` has the same methods for fetching as the store, but without `await`. Like fetching, reading doesn't wait for anything that's being saved.

Several `Query` values can be fetched together, and put together on the caller's actor:

```swift
let shelf = try await store.fetch(Query(Author.self), Query(Book.self) { $0.isAvailable }) { authors, books in
    Shelf(authors: authors, books: books)
}
```

A function that takes a `StoreReader` can be used both in a read and in a transaction, where it finds what the transaction has saved so far:

```swift
func catalog(of author: Author.ID, _ reader: borrowing some StoreReader & ~Copyable) throws(StoreError) -> Array<Book> {
    try reader.fetch(Book.self) { $0.author.id == author }
}
```

### Observing

An observed query's values stay up to date as the store changes, including changes from other processes:

```swift
let query = store.observe(Book.self, sort: { $0.title.ascending() }) { $0.isAvailable }
query.values      // empty until query.isLoaded
query.error       // why the latest update failed, if it did
query.limit = 50  // fetches again
```

It's `@Observable`, so SwiftUI updates a view that uses it:

```swift
struct BookList: View {
    @State var books: ObservedQuery<Book>

    init(store: Store) {
        _books = State(initialValue: store.observeAll(Book.self) { $0.title.ascending() })
    }

    var body: some View {
        List(books.values) { book in
            Text(book.title)
        }
    }
}
```

A query belongs to the actor that creates it (here, the main actor), and updates for as long as something holds onto it.

To observe something built from several queries, observe a request. It's built again whenever something it fetched changes:

```swift
let request = store.observe { reader in
    Shelf(authors: try reader.fetchAll(Author.self), books: try reader.fetch(Book.self) { $0.isAvailable })
}
request.value     // nil until request.isLoaded
let counts = store.observe(Query(Author.self), Query(Book.self)) { authors, books in "\(authors.count) authors, \(books.count) books" }
```

What it waits for is found again each time, so a request can fetch different things depending on what it finds. A value that's `Equatable` isn't published again if it hasn't changed, and merged queries are only merged when what they find has. A request builds everything it fetches each time, so for a long list, observe a query instead, which only builds the values that are used.

### Changing Many Values

```swift
try await store.update(Book.self, where: { $0.author.id == "ada" }) { $0.tags.insert("classic") }
```

It returns how many values there were, and either changes all of them or, if something goes wrong, none of them. An update can't change a value's `id`.

### Deleting

```swift
try await store.delete(book)
try await store.delete(Book.self) { $0.title.isEmpty }
try await store.deleteAll(Book.self)
```

Deleting by filter returns how many values there were. Deleting a book deletes its reviews, but not its author. Deleting an author that a book requires throws.

### Transactions

```swift
try await store.transaction { transaction in
    guard var book = try transaction.fetch(Book.self, id: 1) else { return }
    book.title = "Second Edition"
    try transaction.save(book)
    try transaction.delete(Book.self) { $0.title == "First Edition" }
}
```

If the closure throws an error, everything it did is undone. The closure isn't `async`, so nothing else can change the store until it's done, and observed queries only update once, at the end.

### Destroying a Store

To close a store and delete its database:

```swift
try await store.destroy()
try await Store.destroy(at: .file(url))
```

Using a store after it's destroyed throws `StoreError.destroyed`, and its observed queries stop updating, keeping the values they had. Opening a new store at the same location starts out empty. `Store.destroy(at:)` deletes a database without opening it. Either way, every store in this process that has the database open is destroyed along with it, and it's fine if there's nothing to delete.

Only destroy a database that no other process is using. They can't be stopped, and what happens to them when its files are deleted depends on the system.

### Tracing and Profiling

To see the SQL a store runs, or how long it takes:

```swift
let tracer = store.trace { sql in print(sql) }
let profiler = store.profile { sql, duration in print(duration, sql) }
store.unregister(tracer)
store.unregister(profiler)
```

A tracer is called as each statement starts, and a profiler once it's finished. The SQL has its parameters left as `?`. Reads can run at the same time, so they can be called on several threads at once, and they mustn't use the store.

## Identity

A type that is `Identifiable` is uniquely referenced by its id in the database:

- Saving a value whose id is already stored updates and replaces the existing saved value
- Identified values are *uniqued*

An `id` can be a primitive, or a struct made of them:

```swift
struct Seat: Identifiable {
    struct ID: Hashable {
        var section: String
        var number: Int
    }
    let id: ID
    var price: Decimal
}

let seat = try await store.fetch(Seat.self, id: Seat.ID(section: "A", number: 12))
let front = try await store.fetch(Seat.self) { $0.id.section == "A" && $0.id.number < 10 }
```

Such an id can hold other structs like it, but not optionals, collections, or anything that's `Identifiable` itself. Values can be sorted by the id's properties, but not by the id as a whole.

An `id` can also be computed from other properties:

```swift
struct Score: Identifiable {
    var game: String
    var player: String
    var points: Int
    var id: String { "\(game)/\(player)" }
}

let score = try await store.fetch(Score.self, id: "chess/ada")
let ada = try await store.fetch(Score.self) { $0.id.hasSuffix("/ada") }
```

It's stored along with the other properties, and works the same way as a stored one. It's stored each time a value is saved, so if the way it's computed changes, values that were saved before keep their old ids until they're saved again. An update can't change the properties it's computed from in a way that changes it.

## IDs That Refer to Stored Values

With the package's `Tagged` trait, a field whose type is another type's [`Tagged`](https://github.com/pointfreeco/swift-tagged) id refers to the stored value with that id:

```
.package(url: "https://github.com/davedelong/orm.git", branch: "main", traits: ["Tagged"])
```

```swift
struct Shop: Identifiable {
    var id: Tagged<Shop, String>
    var name: String
}

struct Order: Identifiable {
    var id: Int
    var shopID: Shop.ID
    var giftShopID: Shop.ID?
}

let store = try Store(storing: Order.self)   // stores shops too
try await store.save(Shop(id: "corner", name: "Corner Shop"))
try await store.save(Order(id: 1, shopID: "corner"))
let corner = try await store.fetch(Order.self) { $0.shopID == "corner" }
```

It's stored the way it would be without the trait, as the raw id, but with a foreign key to the shop. Fetching an order fetches only the id, not the shop. A shop has to be stored by the end of the save or transaction that stores an order referring to it, or the save throws. Deleting a shop that a required id refers to throws `StoreError.cannotDelete`; an optional id that refers to it becomes nil, and an array, set, or dictionary loses it.

That's any `Tagged` whose tag is `Identifiable` with that `Tagged` as its `id` (stored or computed), and whose raw value is a primitive. Other `Tagged` values, and ids whose raw value is a struct, are stored as values, the same as without the trait. Changing a field from a plain id to a `Tagged` one is migrated as long as every stored id refers to a stored value.

## Migration

When a store opens a file that was made for an older version of its types, it changes the tables to match, and keeps what's stored. These changes are automatic:

- Adding an optional field, or an array, set, or dictionary (which starts out empty)
- Removing a field, other than `id`, along with what's stored in it
- Making a required field optional
- Making an optional field required, as long as none of the stored values are nil
- Changing an integer to a larger one, or a `Float` to a `Double`
- Changing an integer to a smaller one, or between signed and unsigned (such as `Int` to `Int8`, or `Int64` to `UInt64`), as long as every stored value fits
- Changing an integer to a `Double` or `Float`, as long as it can represent all of the stored values exactly (up to 2⁵³, or 2²⁴ for a `Float`), which every `Int32` or `UInt32` can as a `Double`, and every `Int16` or `UInt16` can as a `Float`
- Changing a `Double` to a `Float`, as long as none are stored, since there's no telling which are exactly a `Float`
- Changing between a primitive and a `RawRepresentable` type that's backed by it
- Adding a required field, or changing a primitive to a different type, as long as no values of the type that has the field are stored

Anything else, such as changing the type of an `id` (other than from one integer type to another), throws `StoreError.incompatibleTable` and leaves the file as it was. Renaming a field is the same as removing it and adding another.

If the data can be lost, such as a cache, a store can start over instead:

```swift
let store = try Store(storing: Book.self, onIncompatibleSchema: .reset)
```

That deletes the whole database and creates an empty one, and the store's `wasReset` is `true`. Other kinds of failure, such as a file that isn't a database, still throw. It isn't reset if another store in this process has it open, which throws `StoreError.cannotResetOpenFile`. As with destroying a store, only reset a database that no other process is using.

SQLite stores every integer the same way, so each integer column records which Swift type it holds with a named `CHECK` constraint, such as `CONSTRAINT Int8 CHECK (x BETWEEN -128 AND 127)`. A `Float` or `Double` column records which it is the same way. That's how a change is noticed, and it also keeps a value that doesn't fit from being stored some other way, like with the `sqlite3` tool. Tables made by earlier versions of SwiftStorage don't record this, so changing one of their integers to a smaller one isn't noticed until fetching a value that doesn't fit throws an error, and changing a `Double` to a `Float` rounds the values that are fetched. A table starts recording it when some other change rebuilds it.

## Several Stores

Several stores can have the same database file open, whether they're in one process or in several, such as an app and its extensions. When one of them changes something, observed queries in the others are updated. Each has its own connections, so while one is writing, the others wait for it. If they ask for different `FileProtection`, the file has whichever the last one to open it asked for.

This needs a table named `SwiftStorage_changes`, where each store notes what it has changed. A change made in some other way, like with the `sqlite3` tool, is found the next time a store in that process saves something or is told of a change.

## Caveats

- Some changes to types can't be migrated; see [Migration](#migration)
- Deletion logic may change
    - if you delete an `Identifiable` object that is referenced by another type, should that deletion A) fail, because the other object requires it (current behavior) or B) also delete the other object?

## Potential Enhancements

- `Codable` support: storing fields of types that aren't otherwise supported, such as enums with associated values, by encoding them
