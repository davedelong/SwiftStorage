# Reading Stores

Fetch, filter, sort, count, and iterate over stored values.

## Fetching

```swift
let books = try await store.fetchAll(Book.self)
let book = try await store.fetch(Book.self, id: 1)              // nil if it's not stored
let some = try await store.fetch(Book.self, ids: [3, 1, 2])     // in that order, without any that aren't stored
let authors = try await store.fetchAll(Author.self)
```

Fetching doesn't wait for anything that's being saved, such as by a long transaction. It finds whatever was stored before that. (In-memory stores do one thing at a time.)

## Filtering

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

## Sorting, Limits, and Counting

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

## Going Through Many Values

To go through a lot of values without having all of them in memory at once, iterate over them:

```swift
for try await book in store.values(Book.self, where: { $0.tags.contains("swift") }) {
    print(book.title)
}
```

They're fetched 100 at a time. The store can be changed in the meantime; a value that's saved or deleted during the loop might or might not be part of it, but every other value is part of it exactly once. If the task is cancelled, the loop stops fetching and throws.

## Reading Several Things at Once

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
