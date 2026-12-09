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

Types are plain structs. There's nothing to subclass, conform to, or annotate.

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

A store can hold:

- **Primitives**: `Bool`, integers, `Float`, `Double`, `Decimal`, `Date`, `String`, `Character`, `UUID`, `URL`, `Data`
- **RawRepresentable** types backed by a primitive, like `Format`
- **Structs** made of any of these, like `Review`, including ones that refer to themselves
- **Collections**: `Array`, `Set`, and `Dictionary` (with primitive keys). Collections can't be optional, nested, or hold optionals.
- **Optionals** of primitives or structs

A type that's `Identifiable`, like `Author`, is stored once and shared by every value that refers to it; see [Identity](#identity). Other structs, like `Review`, belong to the value that holds them.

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

#### File Protection

To choose when the database can be used on a device that's locked with a passcode:

```swift
let store = try Store(storing: Book.self, location: .default(protection: .complete))
let other = try Store(storing: Book.self, location: .file(url, protection: .completeUnlessOpen))
```

- `.complete`: only while the device is unlocked
- `.completeUnlessOpen`: while it's unlocked, or for as long as the store has been open since it was
- `.completeUntilFirstUserAuthentication`: any time after it's first unlocked, which is normally the system's default
- `.unprotected`: always

This applies to all of the database's files. If they already exist, they're changed when the store is opened. Without a `protection`, they're left as they are.

When the files can't be used, the store throws `StoreError.fileProtected`. With `.complete`, that's whenever the device is locked, so background tasks, widgets and other extensions, and observed queries won't work then. Don't use it for a store that they need.

### Saving

```swift
try await store.save(book)
try await store.save(book, otherBook, ada)
```

Saving a book saves its author and editor too. Saving a value whose id is already stored replaces it, but only writes what's different about it. If nothing is, then nothing is written, and observed queries aren't updated.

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

To describe a fetch once and use it in more than one place:

```swift
let recent = Fetch(Book.self, sort: { $0.published.descending() }, limit: 10) { $0.isAvailable }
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
    @State private var books: ObservedQuery<Book>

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
try Store.destroy(at: .file(url))
```

Using a store after it's destroyed throws `StoreError.destroyed`, and its observed queries stop updating, keeping the values they had. Opening a new store at the same location starts out empty. `Store.destroy(at:)` deletes a database without opening it, and throws `StoreError.alreadyOpen` if a store in this process has it open. Either way, it's fine if there's nothing to delete.

Only destroy a database that no other process is using. They can't be stopped, and what happens to them when its files are deleted depends on the system.

## Identity

A type that is `Identifiable` with a *stored* `id` property is uniquely referenced by that id in the database:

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

## Migration

When a store opens a file that was made for an older version of its types, it changes the tables to match, and keeps what's stored. These changes are automatic:

- Adding an optional field, or an array, set, or dictionary (which starts out empty)
- Removing a field, other than `id`, along with what's stored in it
- Making a required field optional
- Making an optional field required, as long as none of the stored values are nil
- Changing an integer to a larger one, or a `Float` to a `Double`
- Changing an integer to a `Double` or `Float`, as long as it can represent all of the stored values exactly (up to 2⁵³, or 2²⁴ for a `Float`)
- Changing between a primitive and a `RawRepresentable` type that's backed by it
- Adding a required field, or changing a primitive to a different type, as long as no values of the type that has the field are stored

Anything else, such as changing the type of an `id`, throws `StoreError.incompatibleTable` and leaves the file as it was. Renaming a field is the same as removing it and adding another.

All integers are stored the same way, so changing to a smaller one isn't noticed right away: it's fetching a value that doesn't fit that throws an error. Don't change between signed integers and `UInt` or `UInt64`, where numbers that don't fit become different numbers.

## Other Processes

Several processes, such as an app and its extensions, can each have a store with the same database file. When one of them changes something, observed queries in the others are updated.

This needs a table named `SwiftStorage_changes`, where each store notes what it has changed. A change made in some other way, like with the `sqlite3` tool, is found the next time a store in that process saves something or is told of a change.

## Caveats

- Only one `Store` in a process can have a particular database file open, including the default one
- Some changes to types can't be migrated; see [Migration](#migration)
- Deletion logic may change
    - if you delete an `Identifiable` object that is referenced by another type, should that deletion A) fail, because the other object requires it (current behavior) or B) also delete the other object?

## Potential Enhancements

- `Codable` support: storing fields of types that aren't otherwise supported, such as enums with associated values, by encoding them
