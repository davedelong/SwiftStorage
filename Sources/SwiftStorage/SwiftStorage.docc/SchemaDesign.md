# Schema Design

Following simple principles can make your stores more efficient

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
struct Book: Identifiable {
    
    let id: UUID
    let title: String
    let 
}
```
