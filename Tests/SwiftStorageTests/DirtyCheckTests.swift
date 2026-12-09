//
//  DirtyCheckTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import Testing
@testable import SwiftStorage
import SQLiteSyntax

struct DirtyPerson: Identifiable, Hashable { var id: String; var name = "" }

struct DirtyNote: Hashable {
    var text: String
    var tags: Set<String> = []
    var author: DirtyPerson?
    var replies: Array<DirtyReply> = []
}
struct DirtyReply: Hashable { var text: String }

struct DirtyPage: Identifiable, Equatable {
    var id = 1
    var title = "title"
    var score: Double? = 1.5
    var cover: DirtyNote? = DirtyNote(text: "cover", tags: ["x", "y"])
    var body = DirtyNote(text: "body", author: DirtyPerson(id: "ann"))
    var notes = [DirtyNote(text: "a", tags: ["1", "2"], replies: [DirtyReply(text: "r1"), DirtyReply(text: "r2")]), DirtyNote(text: "b")]
    var pinned: Set<DirtyNote> = [DirtyNote(text: "p1", tags: ["t"]), DirtyNote(text: "p2", replies: [DirtyReply(text: "r")])]
    var named = ["one": DirtyNote(text: "1"), "two": DirtyNote(text: "2")]
    var author = DirtyPerson(id: "ann")
    var editor: DirtyPerson?
    var readers: Set<DirtyPerson> = [DirtyPerson(id: "ann"), DirtyPerson(id: "bob")]
    var order = [3, 1, 2, 1]
    var words: Set = ["a", "b", "c", "d"]
    var ratings = ["x": 1, "y": 2]
}

struct DirtyOther: Identifiable { var id: Int; var page: DirtyPage }
struct DirtyNumber: Identifiable { var id: Int; var value: Double?; var text = "" }

struct DirtyCheckTests {

    private func store(_ page: DirtyPage = DirtyPage()) async throws -> Store {
        let store = try Store(storing: DirtyPage.self, DirtyOther.self, location: .memory)
        try await store.save(page)
        return store
    }

    /// The tables changed by editing the page.
    private func tables(changedBy edit: (inout DirtyPage) -> Void, sourceLocation: SourceLocation = #_sourceLocation) async throws -> Set<Name<Table>> {
        let store = try await store()
        var page = DirtyPage()
        edit(&page)
        let edited = page
        let changes = try await store.changes { try $0.save(edited) }
        #expect(try await store.fetchAll(DirtyPage.self) == [edited], sourceLocation: sourceLocation)
        #expect(changes.commits == (changes.tables.isEmpty ? 0 : 1), sourceLocation: sourceLocation)
        return changes.tables
    }

    private func totalChanges(_ store: Store) async throws -> Int64 {
        guard case .integer(let total)? = try await store.rows("SELECT total_changes()").first?.first else { return -1 }
        return total
    }

    // MARK: - Nothing changed

    @Test
    func savingTheSameValueWritesNothing() async throws {
        let store = try await store()
        let before = try await totalChanges(store)
        let changes = try await store.changes { try $0.save(DirtyPage()) }
        #expect(changes == ([], 0))
        #expect(try await totalChanges(store) == before)
        #expect(try await store.fetchAll(DirtyPage.self) == [DirtyPage()])
    }

    @Test
    func savingAFetchedValueWritesNothing() async throws {
        let store = try await store()
        let page = try #require(try await store.fetch(DirtyPage.self, id: 1))
        #expect(try await store.changes { try $0.save(page) } == ([], 0))
    }

    @Test
    func referringToTheSameValueDoesNotWriteIt() async throws {
        let store = try await store()
        #expect(try await store.changes { try $0.save(DirtyOther(id: 1, page: DirtyPage())) } == (["Q_DirtyOther", "Q_DirtyOther_page"], 1))
    }

    @Test
    func onlyTheDifferentValuesAreWritten() async throws {
        let store = try Store(storing: DirtyPerson.self, location: .memory)
        try await store.save(DirtyPerson(id: "a"), DirtyPerson(id: "b"), DirtyPerson(id: "c"))
        let before = try await totalChanges(store)
        try await store.save(DirtyPerson(id: "a"), DirtyPerson(id: "b", name: "Bob"), DirtyPerson(id: "c"), DirtyPerson(id: "d"))
        #expect(try await totalChanges(store) == before + 2)
        #expect(try await store.fetchAll(DirtyPerson.self).map(\.name) == ["", "Bob", "", ""])
    }

    @Test
    func valuesWithoutAnIdentityAreAlwaysNew() async throws {
        let store = try Store(storing: DirtyReply.self, location: .memory)
        try await store.save(DirtyReply(text: "x"))
        try await store.save(DirtyReply(text: "x"))
        #expect(try await store.count(of: DirtyReply.self) == 2)
    }

    @MainActor @Test
    func queriesAreNotNotified() async throws {
        let store = try await store()
        let query = store.observeAll(DirtyPage.self)
        try await store.settle()
        #expect(try await store.wakesQueries(saving: DirtyPage()) == false)
        #expect(try await store.wakesQueries(saving: DirtyPage(title: "new")))
        try await until { query.values.first?.title == "new" }
    }

    @Test
    func updatingWithoutChangingAnything() async throws {
        let store = try await store()
        let before = await store.changeVersion
        #expect(try await store.update(DirtyPage.self, where: { $0.id == 1 }) { $0.title = "title" } == 1)
        #expect(await store.changeVersion == before)
    }

    @Test
    func savingTwiceInATransaction() async throws {
        let store = try await store()
        let before = try await totalChanges(store)
        try await store.transaction { transaction in
            try transaction.save(DirtyPage(title: "new"))
            try transaction.save(DirtyPage(title: "new"))
        }
        #expect(try await totalChanges(store) == before + 1)
        #expect(try await store.fetchAll(DirtyPage.self) == [DirtyPage(title: "new")])
    }

    // MARK: - Columns

    @Test
    func oneField() async throws {
        #expect(try await tables { $0.title = "new" } == ["Q_DirtyPage"])
        #expect(try await tables { $0.score = nil } == ["Q_DirtyPage"])
    }

    @Test
    func onlyChangedColumnsAreWritten() async throws {
        let store = try await store()
        // updating a column fires its trigger even if it's the same
        _ = try await store.rows("CREATE TEMP TRIGGER boom BEFORE UPDATE OF score ON Q_DirtyPage BEGIN SELECT RAISE(ABORT, 'boom'); END")
        try await store.save(DirtyPage(title: "new"))
        await #expect(throws: StoreError.self) { try await store.save(DirtyPage(score: 2)) }
        #expect(try await store.fetchAll(DirtyPage.self) == [DirtyPage(title: "new")])
    }

    @Test
    func differentSetsOfColumns() async throws {
        let store = try Store(storing: DirtyNumber.self, location: .memory)
        try await store.save(DirtyNumber(id: 1), DirtyNumber(id: 2), DirtyNumber(id: 3), DirtyNumber(id: 4))
        try await store.save(DirtyNumber(id: 1, value: 1), DirtyNumber(id: 2, text: "2"), DirtyNumber(id: 3, value: 3, text: "3"), DirtyNumber(id: 4, value: 4))
        let saved = try await store.fetchAll(DirtyNumber.self)
        #expect(saved.map(\.value) == [1, nil, 3, 4])
        #expect(saved.map(\.text) == ["", "2", "3", ""])
    }

    @Test
    func numbersThatAreStoredDifferently() async throws {
        let store = try Store(storing: DirtyNumber.self, location: .memory)
        for value in [Double.nan, 0.0, -0.0, 1, .infinity, 0.1] {
            let number = DirtyNumber(id: 1, value: value)
            try await store.save(number)
            #expect(try await store.changes { try $0.save(number) } == ([], 0), "\(value)")
        }
    }

    @Test
    func textThatIsOnlyEqualInSwift() async throws {
        let (composed, decomposed) = ("\u{e9}", "e\u{301}")
        #expect(composed == decomposed)
        let store = try Store(storing: DirtyNumber.self, location: .memory)
        try await store.save(DirtyNumber(id: 1, text: composed))
        try await store.save(DirtyNumber(id: 1, text: decomposed))
        #expect(try await store.fetch(DirtyNumber.self, id: 1)?.text.utf8.count == decomposed.utf8.count)
    }

    // MARK: - Collections and relationships

    @Test
    func reorderingAnArray() async throws {
        #expect(try await tables { $0.order = [1, 3, 2, 1] } == ["Q_DirtyPage_order"])
        #expect(try await tables { $0.order.reverse() } == ["Q_DirtyPage_order"])
        #expect(try await tables { $0.order = [3, 1, 2] } == ["Q_DirtyPage_order"])
    }

    @Test
    func reorderingASetOrDictionary() async throws {
        #expect(try await tables {
            // other orders, as far as a hash table has one
            $0.words = Set(minimumCapacity: 1000)
            for word in ["d", "b", "a", "c"] { $0.words.insert(word) }
            $0.pinned = Set($0.pinned.reversed())
            $0.ratings = Dictionary(minimumCapacity: 1000)
            $0.ratings["y"] = 2
            $0.ratings["x"] = 1
        } == [])
    }

    @Test
    func primitiveCollections() async throws {
        #expect(try await tables { $0.words.insert("e") } == ["Q_DirtyPage_words"])
        #expect(try await tables { $0.words = [] } == ["Q_DirtyPage_words"])
        #expect(try await tables { $0.ratings["x"] = 5 } == ["Q_DirtyPage_ratings"])
        #expect(try await tables { $0.ratings["z"] = 1 } == ["Q_DirtyPage_ratings"])
        #expect(try await tables { $0.ratings = ["z": 1, "y": 2] } == ["Q_DirtyPage_ratings"])
    }

    @Test
    func identifiableValues() async throws {
        #expect(try await tables { $0.author = DirtyPerson(id: "bob") } == ["Q_DirtyPage_author"])
        #expect(try await tables { $0.author = DirtyPerson(id: "cat") } == ["Q_DirtyPage_author", "Q_DirtyPerson"])
        #expect(try await tables { $0.editor = DirtyPerson(id: "bob") } == ["Q_DirtyPage_editor"])
        #expect(try await tables { $0.readers = [DirtyPerson(id: "ann")] } == ["Q_DirtyPage_readers"])

        // a change to the value isn't a change to what refers to it
        let store = try await store()
        var page = DirtyPage()
        page.author.name = "Ann"
        page.body.author?.name = "Ann"
        page.readers = [DirtyPerson(id: "ann", name: "Ann"), DirtyPerson(id: "bob")]
        let edited = page
        #expect(try await store.changes { try $0.save(edited) } == (["Q_DirtyPerson"], 1))
        #expect(try await store.fetchAll(DirtyPage.self) == [edited])
    }

    @Test
    func ownedValues() async throws {
        #expect(try await tables { $0.body.text = "new" } == ["Q_DirtyNote"])
        #expect(try await tables { $0.cover?.text = "new" } == ["Q_DirtyNote"])
        #expect(try await tables { $0.cover?.tags = ["z"] } == ["Q_DirtyNote_tags"])
        #expect(try await tables { $0.notes[0].text = "new" } == ["Q_DirtyNote"])
        #expect(try await tables { $0.notes[0].replies[1].text = "new" } == ["Q_DirtyReply"])
        #expect(try await tables { $0.notes[1].author = DirtyPerson(id: "bob") } == ["Q_DirtyNote_author"])
        #expect(try await tables { $0.named["one"]?.text = "new" } == ["Q_DirtyNote"])
        #expect(try await tables { $0.named["one"]?.replies.append(DirtyReply(text: "r")) } == ["Q_DirtyNote_replies", "Q_DirtyReply"])
    }

    @Test
    func ownedValuesThatStayKeepTheirRows() async throws {
        let store = try await store()
        func rows(_ field: String) async throws -> Dictionary<String, SQLiteValue> {
            let rows = try await store.rows("SELECT n.text, n.id FROM Q_DirtyPage_\(field) f JOIN Q_DirtyNote n ON n.id = f.value")
            return Dictionary(uniqueKeysWithValues: rows.map { ($0[0].string ?? "", $0[1]) })
        }
        let (notes, pinned, named) = (try await rows("notes"), try await rows("pinned"), try await rows("named"))

        var page = DirtyPage()
        page.notes.append(DirtyNote(text: "c"))
        page.pinned.insert(DirtyNote(text: "p3"))
        page.pinned.remove(DirtyNote(text: "p1", tags: ["t"]))
        page.named["three"] = DirtyNote(text: "3")
        page.named["one"] = nil
        try await store.save(page)
        #expect(try await store.fetchAll(DirtyPage.self) == [page])

        let (newNotes, newPinned, newNamed) = (try await rows("notes"), try await rows("pinned"), try await rows("named"))
        #expect(newNotes.count == 3 && newNotes["a"] == notes["a"] && newNotes["b"] == notes["b"])
        #expect(newPinned.count == 2 && newPinned["p2"] == pinned["p2"])
        #expect(newNamed.count == 2 && newNamed["2"] == named["2"])
    }

    @Test
    func optionalOwnedValues() async throws {
        let store = try await store()
        var page = DirtyPage()
        for cover in [nil, DirtyNote(text: "x"), DirtyNote(text: "y", tags: ["z"]), nil, nil] {
            page.cover = cover
            try await store.save(page)
            #expect(try await store.fetchAll(DirtyPage.self) == [page])
        }
        // body, 2 notes, 2 pinned, and 2 named
        #expect(try await store.count(of: DirtyNote.self) == 7)
    }

    @Test
    func relationshipsWithNoRow() async throws {
        // as if the field was added after the value was saved
        let store = try await store()
        try await store.execute("DELETE FROM Q_DirtyPage_editor; DELETE FROM Q_DirtyPage_cover")
        try await store.save(DirtyPage())
        #expect(try await store.fetchAll(DirtyPage.self) == [DirtyPage()])
        #expect(try await store.rows("SELECT count(*) FROM Q_DirtyPage_editor") == [[.integer(1)]])
    }

    @Test
    func arraysWithGaps() async throws {
        // which is what deleting an element does
        let store = try await store()
        try await store.execute(#"DELETE FROM Q_DirtyPage_notes WHERE "order" = 0; DELETE FROM Q_DirtyPage_order WHERE "order" = 1"#)
        try await store.save(DirtyPage())
        #expect(try await store.fetchAll(DirtyPage.self) == [DirtyPage()])
    }

    // MARK: - All at once

    private struct Generator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private func randomPage(_ id: Int, using generator: inout Generator) -> DirtyPage {
        // few enough possibilities that a lot of them will be the same from one page to the next
        func number(_ limit: Int) -> Int { Int.random(in: 0 ..< limit, using: &generator) }
        func array<T>(_ limit: Int, _ make: () -> T) -> Array<T> { (0 ..< number(limit)).map { _ in make() } }
        // the same id always has the same name, so it doesn't matter which is saved
        func person() -> DirtyPerson { DirtyPerson(id: "\(number(3))") }
        func note() -> DirtyNote {
            DirtyNote(text: "\(number(2))", tags: Set(array(3) { "\(number(3))" }), author: number(2) == 0 ? nil : person(),
                      replies: array(3) { DirtyReply(text: "\(number(2))") })
        }
        return DirtyPage(id: id, title: "\(number(2))", score: number(2) == 0 ? nil : 1, cover: number(2) == 0 ? nil : note(), body: note(),
                         notes: array(4, note), pinned: Set(array(4, note)), named: Dictionary(array(4) { ("\(number(4))", note()) }) { $1 },
                         author: person(), editor: number(2) == 0 ? nil : person(), readers: Set(array(3, person)),
                         order: array(4) { number(3) }, words: Set(array(4) { "\(number(4))" }),
                         ratings: Dictionary(array(4) { ("\(number(4))", number(2)) }) { $1 })
    }

    @Test(arguments: 1 ... 8 as ClosedRange<UInt64>)
    func randomChanges(seed: UInt64) async throws {
        var generator = Generator(state: seed)
        let store = try Store(storing: DirtyPage.self, location: .memory)

        for _ in 0 ..< 40 {
            let pages = [randomPage(1, using: &generator), randomPage(2, using: &generator)]
            try await store.save(pages[0], pages[1])
            #expect(try await store.fetchAll(DirtyPage.self) == pages)
            #expect(try await store.changes { try $0.save(pages[0], pages[1]) } == ([], 0))

            // it's left with exactly what a new store would have
            let new = try Store(storing: DirtyPage.self, location: .memory)
            try await new.save(pages[0], pages[1])
            #expect(try await store.count(of: DirtyNote.self) == new.count(of: DirtyNote.self))
            #expect(try await store.count(of: DirtyReply.self) == new.count(of: DirtyReply.self))
        }
    }
}
