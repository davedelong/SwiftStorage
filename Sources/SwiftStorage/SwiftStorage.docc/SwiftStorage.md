# ``SwiftStorage``

Persist plain Swift structs in an automatically created SQLite database.

## Overview

SwiftStorage asks as little of you as possible. Your types stay plain structs and enums, with no annotations, base classes, required protocols, or property wrappers. Where it can, SwiftStorage works things out for itself instead of asking you to configure it:

- The schema comes from your types, along with every type they refer to.
- Identity comes from `Identifiable`, and an `Identifiable` value is stored once and shared.
- Relationships are indexed and filters become SQL, without any setup.
- A store opens on disk in Application Support unless you choose another location.
- When your types change, the tables are migrated to match where that can be done safely.

## Topics

### Essentials

- <doc:Usage>
- <doc:SchemaDesign>
- ``Store``

### Working with Stores

- <doc:ReadingStores>
- <doc:WritingStores>
- <doc:ObservingStores>
- <doc:MigratingStores>
