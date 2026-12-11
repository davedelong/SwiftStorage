# Schema Design

Following simple principles can make your stores more efficient

## Use "Plain Old Swift Values"

SwiftStorage works by directly examining type metadata. It has very little information about protocol conformance or requirements. When it returns values back to you via fetching, it does so by manually allocating memory, populating the stored fields with values, and return the value back to you.

This means that SwiftStorage completely bypasses any custom initializer or validation logic you might have defined on your stored types. When defining types, avoid custom initializers or other logic, and instead prefer "plain old Swift values" that simply group related information together.

Methods and computed properties on a type are also ignored. The one exception to this is that SwiftStorage will allow a _computed_ `id` field for `Identifiable`-conforming types.

## Avoid Reserved Names

SwiftStorage names its own tables, indexes, and triggers with the prefixes `Q_` and `QSS_`. A stored type or stored property whose name begins with either prefix is rejected with ``SchemaError/reservedTypeName(_:)`` or ``SchemaError/reservedFieldName(_:_:)`` when the store is created. SQLite ignores case in names, so lowercase versions like `q_` and `qss_` are reserved too.

Only a type's own name counts: a type nested inside an enum named `Q_Models` is fine, as long as its own name doesn't begin with a reserved prefix.

## Prefer Shallow Hierarchies

SwiftStorage fetches full and complete structs. Deep or recursive hierarchies can cause unnecessary fetches. For example, consider a recursive structure like this:

```swift
struct Folder: Identifiable {
    let id: UUID
    let name: String
    let children: Array<Folder>
}
```

Fetching a root `Folder` fetches that folder, and all its children and grandchildren and great-grandchildren and …

One way to simplify this is to create an intermediate type to hold the relationship, so that a `Folder` can be fetched separately from its children:

```swift
struct Folder: Identifiable {
    let id: UUID
    let name: String
}
    
struct FolderContents {
    let owner: Folder
    let children: Array<Folder>
}
```

Now, fetching `Folders` will only fetch the folder information itself, and not all of its recursively-contained children.

## Use `Tagged`

Another option is to specify the `Tagged` trait and use the `Tagged` library to define relationships:

```swift
struct Folder: Identifiable {
    typealias ID = Tagged<Folder, UUID>
    
    let id: ID
    let name: String
    let children: Array<Folder.ID>
}
```

When the `Tagged` trait is enabled, SwiftStorage will automatically recognize the use of a `Tagged<Root, Value>` type and translate it into a foreign key relationship. This allows you to still fetch a `Folder` value with the *ids* of its children, but leaves the children un-fetched.

## Manually Combine Related Values

SwiftStorage provides APIs to execute multiple queries as part of a single transaction. When combined with a shallow hierarchy, this can be a powerful way to efficiently extract the exact values you need from the underlying database.

```swift
let allAuthors = Query(Author.self)
let availableBooks = Query(Book.self) { $0.isAvailable }

let shelf = try await store.fetch(allAuthors, availableBooks) { authors, books in
    Shelf(authors: authors, books: books)
}
```
