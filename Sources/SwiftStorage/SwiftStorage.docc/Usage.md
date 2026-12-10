# Usage

Define types and open a store.

## Defining Types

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
- Primitive types (`Bool`, integers, `Float`, `Double`, `Decimal`, `Date`, `String`, `Character`, `UUID`, `URL`, `Data`)
- RawRepresentable types backed by a primitive
- `Array`, `Set`, and `Dictionary` values (with primitive keys)
- Structs made of any of these
- Optionals of primitives or structs (but not collections)

If a struct conforms to `Identifiable`, it is stored once and shared by every value that refers to it.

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

## Opening a Store

```swift
let store = try Store(storing: Book.self)
```

The types that `Book` refers to (`Author` and `Review`) are part of the store too. Pass more than one type to store types that aren't related.

By default, a store's database is in the user's Application Support folder, at `<name>/<name>.sqlite`, where the name is the app's bundle identifier (or the process's name, if it doesn't have one). To put it somewhere else:

```swift
let store = try Store(storing: Book.self, location: .file(url))
let temporary = try Store(storing: Book.self, location: .memory)
```

## Several Stores

Several stores can have the same database file open, whether they're in one process or in several, such as an app and its extensions. When one of them changes something, observed queries in the others are updated. Each has its own connections, so while one is writing, the others wait for it. If they ask for different `FileProtection`, the file has whichever the last one to open it asked for.

This needs a table named `SwiftStorage_changes`, where each store notes what it has changed. A change made in some other way, like with the `sqlite3` tool, is found the next time a store in that process saves something or is told of a change.

## Destroying a Store

To close a store and delete its database:

```swift
try await store.destroy()
try await Store.destroy(at: .file(url))
```

Using a store after it's destroyed throws `StoreError.destroyed`, and its observed queries stop updating, keeping the values they had. Opening a new store at the same location starts out empty. `Store.destroy(at:)` deletes a database without opening it. Either way, every store in this process that has the database open is destroyed along with it, and it's fine if there's nothing to delete.

Only destroy a database that no other process is using. They can't be stopped, and what happens to them when its files are deleted depends on the system.

## Tracing and Profiling

To see the SQL a store runs, or how long it takes:

```swift
let tracer = store.trace { sql in print(sql) }
let profiler = store.profile { sql, duration in print(duration, sql) }
store.unregister(tracer)
store.unregister(profiler)
```

A tracer is called as each statement starts, and a profiler once it's finished. The SQL has its parameters left as `?`. Reads can run at the same time, so they can be called on several threads at once, and they mustn't use the store.

## Topics

- <doc:ReadingStores>
- <doc:WritingStores>
- <doc:ObservingStores>
- <doc:MigratingStores>
