# Migrating Stores

Open a file made for an older version of your types.

## Automatic Changes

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
