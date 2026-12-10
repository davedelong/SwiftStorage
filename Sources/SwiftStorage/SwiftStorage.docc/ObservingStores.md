# Observing Stores

Keep values up to date as a store changes.

## Observing Queries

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

## Observing Requests

To observe something built from several queries, observe a request. It's built again whenever something it fetched changes:

```swift
let request = store.observe { reader in
    Shelf(authors: try reader.fetchAll(Author.self), books: try reader.fetch(Book.self) { $0.isAvailable })
}
request.value     // nil until request.isLoaded
let counts = store.observe(Query(Author.self), Query(Book.self)) { authors, books in "\(authors.count) authors, \(books.count) books" }
```

What it waits for is found again each time, so a request can fetch different things depending on what it finds. A value that's `Equatable` isn't published again if it hasn't changed, and merged queries are only merged when what they find has. A request builds everything it fetches each time, so for a long list, observe a query instead, which only builds the values that are used.
