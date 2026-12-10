# Writing Stores

Save, update, and delete values, alone or in a transaction.

## Saving

```swift
try await store.save(book)
try await store.save(book, otherBook, ada)
try await store.save(contentsOf: books)
```

Saving several values at once, or a whole array of them, does it all in one transaction, and observed queries are updated once. Saving a book saves its author and editor too. Saving a value whose id is already stored replaces it, but only writes what's different about it. If nothing is, then nothing is written, and observed queries aren't updated.

## Changing Many Values

```swift
try await store.update(Book.self, where: { $0.author.id == "ada" }) { $0.tags.insert("classic") }
```

It returns how many values there were, and either changes all of them or, if something goes wrong, none of them. An update can't change a value's `id`.

## Deleting

```swift
try await store.delete(book)
try await store.delete(Book.self) { $0.title.isEmpty }
try await store.deleteAll(Book.self)
```

Deleting by filter returns how many values there were. Deleting a book deletes its reviews, but not its author. Deleting an author that a book requires throws.

## Transactions

```swift
try await store.transaction { transaction in
    guard var book = try transaction.fetch(Book.self, id: 1) else { return }
    book.title = "Second Edition"
    try transaction.save(book)
    try transaction.delete(Book.self) { $0.title == "First Edition" }
}
```

If the closure throws an error, everything it did is undone. The closure isn't `async`, so nothing else can change the store until it's done, and observed queries only update once, at the end.
