//
//  DocumentationExamplesTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import SwiftUI
import Synchronization
import Testing
@testable import SwiftStorage

// The documentation's examples (the README and the articles in SwiftStorage.docc), so that they're known to compile
// and do what it says. Every line of their Swift code has to be somewhere in this file; see `everyExampleIsHere`.

/// Runs `body` with a temporary folder in place of Application Support, so the default location can be used.
private func withDefaultLocation(_ body: (URL) async throws -> Void) async throws {
    try await withTemporaryFolder { folder in
        try await Store.Location.$applicationSupport.withValue(folder) { try await body(folder) }
    }
}

// MARK: - Quick Start

enum DocsQuickStart {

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

    @Suite
    struct Tests {
        @Test
        func quickStart() async throws {
            let ada = Person(id: "ada", name: "Ada")
            let book1 = Book(id: 1, title: "One", author: ada, tags: ["a"], ratings: ["x": 1])
            let book2 = Book(id: 2, title: "Two", author: ada, editor: Person(id: "grace", name: "Grace"), tags: [], ratings: [:])
            try await withDefaultLocation { _ in
                let store = try Store(storing: Book.self)
                try await store.save(book1, book2)
                let books = try await store.fetchAll(Book.self)
                let people = try await store.fetchAll(Person.self)
                let ada = try await store.fetch(Person.self, id: "ada")
                try await store.delete(book1)

                #expect(books.map(\.title) == ["One", "Two"])
                #expect(people.map(\.name) == ["Ada", "Grace"])
                #expect(ada?.name == "Ada")
                #expect(try await store.fetchAll(Book.self).map(\.id) == [2])
            }
        }
    }
}

// MARK: - Usage

enum DocsExamples {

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

    struct Shelf {
        var authors: Array<Author>
        var books: Array<Book>
    }

    static let ada = Author(id: "ada", name: "Ada")
    static let grace = Author(id: "grace", name: "Grace")
    static let cutoff = Date(timeIntervalSince1970: 1_000_000_000)

    static let books = [
        Book(id: 1, title: "The Swift Book", author: ada, editor: grace, format: .ebook, published: cutoff + 10, isAvailable: true,
             tags: ["swift"], reviews: [.init(stars: 5, text: "!"), .init(stars: 4, text: "")]),
        Book(id: 2, title: "Engines", author: ada, editor: nil, format: .hardcover, published: cutoff - 10, isAvailable: true,
             tags: [], reviews: [.init(stars: 5, text: "")]),
        Book(id: 3, title: "Compilers", author: grace, editor: nil, format: .paperback, published: cutoff - 20, isAvailable: false,
             tags: ["swift", "old"], reviews: [.init(stars: 2, text: "meh")]),
    ]

    @Suite(.temporaryFolder)
    struct Usage {

        private let url: URL
        private let store: Store

        init() throws {
            url = try #require(TemporaryFolder.current).appending(path: "books.sqlite")
            store = try Store(storing: Book.self, location: .memory)
        }

        private func saveAll() async throws {
            try await store.save(books[0], books[1], books[2])
        }

        @Test
        func openingAStore() async throws {
            try await withDefaultLocation { folder in
                do {
                    let store = try Store(storing: Book.self)
                    #expect(try await store.count(of: Author.self) == 0)
                }
                do {
                    let store = try Store(storing: Book.self, location: .default(protection: .complete))
                    let other = try Store(storing: Book.self, location: .file(url, protection: .completeUnlessOpen))
                    #expect(try await store.count(of: Book.Review.self) == 0)
                    #expect(try await other.count(of: Book.self) == 0)
                }
                #expect(FileManager.default.fileExists(atPath: Store.Location.defaultURL.path(percentEncoded: false)))
                #expect(Store.Location.defaultURL.path().hasPrefix(folder.path()))
            }
            do {
                let store = try Store(storing: Book.self, location: .file(url))
                let temporary = try Store(storing: Book.self, location: .memory)
                try await store.save(books[0])
                #expect(try await temporary.count(of: Book.self) == 0)
            }
            #expect(FileManager.default.fileExists(atPath: url.path(percentEncoded: false)))
        }

        @Test
        func saving() async throws {
            let book = books[0]
            let otherBook = books[1]
            try await store.save(book)
            try await store.save(book, otherBook, ada)
            #expect(try await store.fetchAll(Author.self).map(\.id) == ["ada", "grace"])
            // the second time, only otherBook was new
            #expect(try await store.changes { try $0.save(book) } == ([], 0))
            try await store.save(contentsOf: books)
            #expect(try await store.count(of: Book.self) == books.count)
        }

        @Test
        func fetching() async throws {
            try await saveAll()
            let books = try await store.fetchAll(Book.self)
            let book = try await store.fetch(Book.self, id: 1)              // nil if it's not stored
            let some = try await store.fetch(Book.self, ids: [3, 1, 2])     // in that order, without any that aren't stored
            let authors = try await store.fetchAll(Author.self)
            #expect(books.map(\.id) == [1, 2, 3])
            #expect(book?.reviews.map(\.stars) == [5, 4])
            #expect(book?.editor?.name == "Grace")
            #expect(some.map(\.id) == [3, 1, 2])
            #expect(authors.count == 2)
            #expect(try await store.fetch(Book.self, id: 4) == nil)
        }

        @Test
        func filtering() async throws {
            try await saveAll()
            let classics = try await store.fetch(Book.self) { $0.published < cutoff && $0.format != .ebook }
            let titled = try await store.fetch(Book.self) { $0.title.hasPrefix("The ") || $0.title.contains("Swift") }
            let byAda = try await store.fetch(Book.self) { $0.author.name == "Ada" }
            let unedited = try await store.fetch(Book.self) { $0.editor == nil }
            let tagged = try await store.fetch(Book.self) { $0.tags.contains("swift") }
            let liked = try await store.fetch(Book.self) { $0.reviews.contains { $0.stars >= 4 } }
            let loved = try await store.fetch(Book.self) { $0.reviews.allSatisfy { $0.stars == 5 } }
            let available = try await store.fetch(Book.self) { $0.isAvailable }
            let unavailable = try await store.fetch(Book.self) { !$0.isAvailable }
            #expect(classics.map(\.id) == [2, 3])
            #expect(titled.map(\.id) == [1])
            #expect(byAda.map(\.id) == [1, 2])
            #expect(unedited.map(\.id) == [2, 3])
            #expect(tagged.map(\.id) == [1, 3])
            #expect(liked.map(\.id) == [1, 2])
            #expect(loved.map(\.id) == [2])
            #expect(available.map(\.id) == [1, 2])
            #expect(unavailable.map(\.id) == [3])

            #expect(try await store.fetch(Book.self) { $0.title.contains(/[0-9]+/) }.isEmpty)
            await #expect(throws: StoreError.self) { try await store.fetch(Book.self) { $0.reviews.count > 1 && $0.summary == "" } }
            do {
                _ = try await store.fetch(Book.self) { $0.summary == "" }
                Issue.record("It isn't stored")
            } catch .unknownKeyPath { }
        }

        @Test
        func sorting() async throws {
            try await saveAll()
            let newest = try await store.fetch(Book.self, sort: { $0.published.descending() }, limit: 10) { $0.isAvailable }
            let page = try await store.fetch(Book.self, sort: { $0.author.name.ascending(); $0.title.ascending() }, limit: 20, offset: 40)
            let first = try await store.first(Book.self, sort: { $0.title.ascending() })
            let ebooks = try await store.count(of: Book.self) { $0.format == .ebook }
            let anyUntagged = try await store.exists(Book.self) { $0.tags.isEmpty }
            #expect(newest.map(\.id) == [1, 2])
            #expect(page.isEmpty)
            #expect(try await store.fetch(Book.self, sort: { $0.author.name.ascending(); $0.title.ascending() }, limit: 2, offset: 1).map(\.id) == [1, 3])
            #expect(first?.id == 3)
            #expect(ebooks == 1)
            #expect(anyUntagged)

            let recent = Query(Book.self, sort: { $0.published.descending() }, limit: 10) { $0.isAvailable }
            let recentBooks = try await store.fetch(recent)
            let howMany = try await store.count(recent)
            #expect(recentBooks.map(\.id) == [1, 2])
            #expect(howMany == 2)
        }

        @Test
        func goingThroughManyValues() async throws {
            try await saveAll()
            var titles = Array<String>()
            func print(_ title: String) { titles.append(title) }
            for try await book in store.values(Book.self, where: { $0.tags.contains("swift") }) {
                print(book.title)
            }
            #expect(titles == ["The Swift Book", "Compilers"])
        }

        @Test @MainActor
        func observing() async throws {
            try await saveAll()
            let query = store.observe(Book.self, sort: { $0.title.ascending() }) { $0.isAvailable }
            query.values      // empty until query.isLoaded
            query.error       // why the latest update failed, if it did
            query.limit = 50  // fetches again
            try await until { query.isLoaded && query.values.map(\.id) == [2, 1] }
            #expect(query.error == nil)
            try await store.update(Book.self, where: { $0.id == 3 }) { $0.isAvailable = true }
            try await until { query.values.map(\.id) == [3, 2, 1] }

            _ = BookList(store: store).body
        }

        func catalog(of author: Author.ID, _ reader: borrowing some StoreReader & ~Copyable) throws(StoreError) -> Array<Book> {
            try reader.fetch(Book.self) { $0.author.id == author }
        }

        @Test
        func combiningRelatedValues() async throws {
            try await saveAll()
            let allAuthors = Query(Author.self)
            let availableBooks = Query(Book.self) { $0.isAvailable }

            let shelf = try await store.fetch(allAuthors, availableBooks) { authors, books in
                Shelf(authors: authors, books: books)
            }
            #expect(shelf.authors.count == 2)
            #expect(shelf.books.map(\.id) == [1, 2])
        }

        @Test
        func readingSeveralThingsAtOnce() async throws {
            try await saveAll()
            let (ada, adasBooks) = try await store.read { reader in
                (try reader.fetch(Author.self, id: "ada"), try reader.fetch(Book.self) { $0.author.id == "ada" })
            }
            #expect(ada?.name == "Ada")
            #expect(adasBooks.map(\.id) == [1, 2])

            let shelf = try await store.fetch(Query(Author.self), Query(Book.self) { $0.isAvailable }) { authors, books in
                Shelf(authors: authors, books: books)
            }
            #expect(shelf.authors.count == 2)
            #expect(shelf.books.map(\.id) == [1, 2])

            #expect(try await store.read { try catalog(of: "grace", $0) }.map(\.id) == [3])
            let saved = try await store.transaction { transaction in
                try transaction.save(Book(id: 6, title: "New", author: grace, format: .ebook, published: cutoff, isAvailable: true, tags: [], reviews: []))
                return try catalog(of: "grace", transaction)
            }
            #expect(saved.map(\.id) == [3, 6])
        }

        @Test @MainActor
        func observingRequests() async throws {
            try await saveAll()
            let request = store.observe { reader in
                Shelf(authors: try reader.fetchAll(Author.self), books: try reader.fetch(Book.self) { $0.isAvailable })
            }
            request.value     // nil until request.isLoaded
            let counts = store.observe(Query(Author.self), Query(Book.self)) { authors, books in "\(authors.count) authors, \(books.count) books" }
            try await until { request.isLoaded && counts.isLoaded }
            #expect(request.value?.books.map(\.id) == [1, 2])
            #expect(counts.value == "2 authors, 3 books")

            try await store.update(Book.self, where: { $0.id == 3 }) { $0.isAvailable = true }
            try await until { request.value?.books.map(\.id) == [1, 2, 3] }
        }

        @Test
        func changingManyValues() async throws {
            try await saveAll()
            let count = try await store.update(Book.self, where: { $0.author.id == "ada" }) { $0.tags.insert("classic") }
            try await store.update(Book.self, where: { $0.author.id == "ada" }) { $0.tags.insert("classic") }
            #expect(count == 2)
            #expect(try await store.fetch(Book.self) { $0.tags.contains("classic") }.map(\.id) == [1, 2])
        }

        @Test
        func deleting() async throws {
            try await saveAll()
            let book = books[1]
            try await store.save(Book(id: 4, title: "", author: grace, format: .ebook, published: cutoff, isAvailable: true, tags: [], reviews: []))
            try await store.delete(book)
            #expect(try await store.delete(Book.self) { $0.title.isEmpty } == 1)
            try await store.delete(Book.self) { $0.title.isEmpty }
            #expect(try await store.fetchAll(Book.self).map(\.id) == [1, 3])
            // its reviews went with it, but not its author
            #expect(try await store.count(of: Book.Review.self) == 3)
            #expect(try await store.count(of: Author.self) == 2)
            await #expect(throws: StoreError.self) { try await store.delete(ada) }
            try await store.deleteAll(Book.self)
            #expect(try await store.count(of: Book.Review.self) == 0)
            #expect(try await store.count(of: Author.self) == 2)
        }

        @Test
        func destroying() async throws {
            do {
                let store = try Store(storing: Book.self, location: .file(url))
                try await store.save(books[0])
                try await store.destroy()
                await #expect(throws: StoreError.self) { try await store.save(books[0]) }
            }
            #expect(FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) == false)
            do {
                let store = try Store(storing: Book.self, location: .file(url))
                try await store.save(books[0])
                try await Store.destroy(at: .file(url))
                // it destroyed the store that had it open
                await #expect(throws: StoreError.self) { try await store.save(books[0]) }
            }
            #expect(FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) == false)
            // the store in memory
            try await store.destroy()
        }

        @Test
        func tracingAndProfiling() async throws {
            final class Lines: Sendable { let lines = Mutex(Array<String>()) }
            let printed = Lines()
            @Sendable func print(_ items: Any...) { printed.lines.withLock { $0.append(items.map { "\($0)" }.joined(separator: " ")) } }
            let tracer = store.trace { sql in print(sql) }
            let profiler = store.profile { sql, duration in print(duration, sql) }
            try await store.save(books[0])
            store.unregister(tracer)
            store.unregister(profiler)
            let count = printed.lines.withLock { $0.count }
            #expect(count > 2)
            #expect(printed.lines.withLock { $0 }.contains { $0.hasSuffix("COMMIT TRANSACTION") && $0.contains("seconds") })
            _ = try await store.fetchAll(Book.self)
            #expect(printed.lines.withLock { $0.count } == count)
        }

        @Test
        func transactions() async throws {
            try await saveAll()
            try await store.save(Book(id: 5, title: "First Edition", author: ada, format: .ebook, published: cutoff, isAvailable: true, tags: [], reviews: []))
            try await store.transaction { transaction in
                guard var book = try transaction.fetch(Book.self, id: 1) else { return }
                book.title = "Second Edition"
                try transaction.save(book)
                try transaction.delete(Book.self) { $0.title == "First Edition" }
            }
            #expect(try await store.fetch(Book.self, id: 1)?.title == "Second Edition")
            #expect(try await store.fetch(Book.self, id: 5) == nil)
        }
    }
}

extension DocsExamples.Book {
    /// Isn't stored, so it can't be filtered on.
    var summary: String { title }
}
extension DocsExamples.Author: Equatable { }
extension DocsExamples.Book: Equatable { }
extension DocsExamples.Book.Review: Equatable { }

// MARK: - Identity

enum DocsIdentity {

    struct Seat: Identifiable {
        struct ID: Hashable {
            var section: String
            var number: Int
        }
        let id: ID
        var price: Decimal
    }

    @Suite
    struct Tests {
        @Test
        func identity() async throws {
            let store = try Store(storing: Seat.self, location: .memory)
            try await store.save(Seat(id: .init(section: "A", number: 12), price: 10), Seat(id: .init(section: "A", number: 3), price: 20),
                                 Seat(id: .init(section: "B", number: 1), price: 30))
            let seat = try await store.fetch(Seat.self, id: Seat.ID(section: "A", number: 12))
            let front = try await store.fetch(Seat.self) { $0.id.section == "A" && $0.id.number < 10 }
            #expect(seat?.price == 10)
            #expect(front.map(\.price) == [20])
        }
    }
}

enum DocsComputedIdentity {

    struct Score: Identifiable {
        var game: String
        var player: String
        var points: Int
        var id: String { "\(game)/\(player)" }
    }

    @Suite
    struct Tests {
        @Test
        func computedIdentity() async throws {
            let store = try Store(storing: Score.self, location: .memory)
            try await store.save(Score(game: "chess", player: "ada", points: 3), Score(game: "go", player: "ada", points: 1),
                                 Score(game: "go", player: "bob", points: 2))
            let score = try await store.fetch(Score.self, id: "chess/ada")
            let ada = try await store.fetch(Score.self) { $0.id.hasSuffix("/ada") }
            #expect(score?.points == 3)
            #expect(ada.map(\.game) == ["chess", "go"])
        }
    }
}

// MARK: - IDs That Refer to Stored Values

#if Tagged
import Tagged

enum DocsTaggedIDs {

    struct Shop: Identifiable {
        var id: Tagged<Shop, String>
        var name: String
    }

    struct Order: Identifiable {
        var id: Int
        var shopID: Shop.ID
        var giftShopID: Shop.ID?
    }

    @Suite(.temporaryFolder)
    struct Examples {
        @Test
        func ordersReferToShops() async throws {
            try await withDefaultLocation { _ in
                let store = try Store(storing: Order.self)   // stores shops too
                try await store.save(Shop(id: "corner", name: "Corner Shop"))
                try await store.save(Order(id: 1, shopID: "corner"))
                let corner = try await store.fetch(Order.self) { $0.shopID == "corner" }
                #expect(corner.map(\.id) == [1])
                await #expect(throws: StoreError.self) { try await store.save(Order(id: 2, shopID: "elsewhere")) }
            }
        }
    }
}
#endif

// MARK: - Schema Design

enum DocsSchemaDesign {

    /// A folder that holds its children, so fetching it fetches all of them.
    enum Deep {
        struct Folder: Identifiable {
            let id: UUID
            let name: String
            let children: Array<Folder>
        }
    }

    /// A folder that's fetched without its children.
    enum Shallow {
        struct Folder: Identifiable {
            let id: UUID
            let name: String
        }

        struct FolderContents {
            let owner: Folder
            let children: Array<Folder>
        }
    }

    @Suite
    struct Examples {
        @Test
        func deepFoldersFetchEverythingInThem() async throws {
            let grandchild = Deep.Folder(id: UUID(), name: "c", children: [])
            let child = Deep.Folder(id: UUID(), name: "b", children: [grandchild])
            let root = Deep.Folder(id: UUID(), name: "a", children: [child])
            let store = try Store(storing: Deep.Folder.self, location: .memory)
            try await store.save(root)
            let fetched = try await store.fetch(Deep.Folder.self, id: root.id)
            #expect(fetched?.children.first?.children.first?.name == "c")
        }

        @Test
        func shallowFoldersAreFetchedOnTheirOwn() async throws {
            let (root, child) = (Shallow.Folder(id: UUID(), name: "a"), Shallow.Folder(id: UUID(), name: "b"))
            let store = try Store(storing: Shallow.FolderContents.self, location: .memory)
            try await store.save(contentsOf: [Shallow.FolderContents(owner: root, children: [child])])
            #expect(try await store.fetchAll(Shallow.Folder.self).count == 2)
            let contents = try await store.fetch(Shallow.FolderContents.self) { $0.owner.id == root.id }
            #expect(contents.first?.children.map(\.name) == ["b"])
        }
    }
}

#if Tagged
enum DocsTaggedFolders {

    struct Folder: Identifiable {
        typealias ID = Tagged<Folder, UUID>

        let id: ID
        let name: String
        let children: Array<Folder.ID>
    }

    @Suite
    struct Examples {
        @Test
        func foldersHoldTheirChildrensIDs() async throws {
            let child = Folder(id: Folder.ID(UUID()), name: "b", children: [])
            let root = Folder(id: Folder.ID(UUID()), name: "a", children: [child.id])
            let store = try Store(storing: Folder.self, location: .memory)
            try await store.save(child, root)
            let fetched = try await store.fetch(Folder.self, id: root.id)
            #expect(fetched?.children == [child.id])
        }
    }
}
#endif

// MARK: - Starting over

enum DocsReset {

    struct Book: Identifiable { let id: Int; var title: String }

    /// An older `Book`, whose id was text.
    enum Old { struct Book: Identifiable { let id: String } }

    @Suite(.temporaryFolder)
    struct Examples {
        @Test
        func startingOver() async throws {
            try await withDefaultLocation { _ in
                do {
                    let old = try Store(storing: Old.Book.self)
                    try await old.save(Old.Book(id: "one"))
                }
                // both are stored in a table named Q_Book
                #expect(throws: StoreError.self) { try Store(storing: Book.self) }
                let store = try Store(storing: Book.self, onIncompatibleSchema: .reset)
                #expect(store.wasReset)
                #expect(try await store.count(of: Book.self) == 0)
            }
        }
    }
}

// MARK: - Keeping up with the documentation

@Test
func everyExampleIsHere() throws {
    let here = URL(filePath: #filePath)
    let root = here.deletingLastPathComponent().appending(path: "../..").standardized
    let catalog = root.appending(path: "Sources/SwiftStorage/SwiftStorage.docc")
    let articles = try FileManager.default.contentsOfDirectory(at: catalog, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "md" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    let documents = [root.appending(path: "README.md")] + articles
    let lines = Set(try String(contentsOf: here, encoding: .utf8).split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) })

    var examples = Dictionary<String, Int>()
    for document in documents {
        let name = document.lastPathComponent
        let text = try String(contentsOf: document, encoding: .utf8)
        examples[name] = 0
        for block in text.components(separatedBy: "```swift\n").dropFirst() {
            examples[name, default: 0] += 1
            let code = block.components(separatedBy: "```")[0]
            for line in code.split(separator: "\n") {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                // this file imports it differently
                #expect(trimmed.isEmpty || trimmed.hasPrefix("import ") || lines.contains(trimmed), "\(name) line isn't tested: \(trimmed)")
            }
        }
    }
    // in case the documentation moves, or its code stops being marked as Swift
    #expect(articles.count >= 6)
    #expect(examples["README.md", default: 0] >= 1)
    #expect(examples.values.reduce(0, +) > 20, "\(examples)")
}
