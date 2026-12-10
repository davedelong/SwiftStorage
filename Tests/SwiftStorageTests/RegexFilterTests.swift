//
//  RegexFilterTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

import Foundation
import RegexBuilder
import Testing
import SQLiteSyntax
@testable import SwiftStorage

// Declared at file scope so their table names are stable (see RelationshipTableTests).

struct RegexNote: Identifiable, Equatable {
    let id: Int
    let text: String
    let nickname: String?
}

struct RegexChild: Identifiable, Equatable {
    let id: Int
    let name: String
}

struct RegexParent: Identifiable, Equatable {
    let id: Int
    let child: RegexChild
    let maybe: RegexChild?
    let children: Array<RegexChild>
    let tags: Array<String>
    let labels: Set<String>
    let rooms: Dictionary<String, String>
}

private let notes = [
    RegexNote(id: 1, text: "Ada", nickname: nil),
    RegexNote(id: 2, text: "ada lovelace", nickname: "Countess"),
    RegexNote(id: 3, text: "", nickname: ""),
    RegexNote(id: 4, text: "97201-1234", nickname: "zip"),
    RegexNote(id: 5, text: "97201", nickname: nil),
    RegexNote(id: 6, text: "first\nsecond", nickname: "lines"),
    RegexNote(id: 7, text: "nul\0after", nickname: nil),
    RegexNote(id: 8, text: "caf\u{E9}", nickname: "composed"),
    RegexNote(id: 9, text: "cafe\u{301}", nickname: "decomposed"),
    RegexNote(id: 10, text: "👩‍👩‍👧", nickname: "family"),
    RegexNote(id: 11, text: "100% a_b", nickname: "wildcards"),
]

private let kid = RegexChild(id: 1, name: "Kit")
private let sam = RegexChild(id: 2, name: "Sam")
private let parents = [
    RegexParent(id: 1, child: kid, maybe: sam, children: [kid, sam], tags: ["swift", "sql"], labels: ["red"], rooms: ["den": "blue"]),
    RegexParent(id: 2, child: sam, maybe: nil, children: [], tags: [], labels: [], rooms: [:]),
    RegexParent(id: 3, child: sam, maybe: kid, children: [sam], tags: ["rust"], labels: ["green", "grey"], rooms: ["yard": "brown", "den": "black"]),
]

private struct RegexFailure: Error {}

struct RegexFilterTests {

    private func noteStore() async throws -> Store {
        let store = try Store(schema: try Schema(RegexNote.self), location: .memory)
        for note in notes { try await store.save(note) }
        return store
    }

    /// Checks that a fetch finds what `swift` picks out of the same values, and that it's the ids expected:
    /// the database is held to Swift's semantics, and the ids keep both from being wrong together.
    private func check(_ expected: Array<Int>, _ filter: (Projection<RegexNote, RegexNote>) -> SwiftStorage.Filter<RegexNote>,
                       swift: (RegexNote) -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let fetched = try await noteStore().fetch(RegexNote.self, where: filter)
        #expect(fetched.map(\.id) == expected, sourceLocation: sourceLocation)
        #expect(fetched == notes.filter(swift), sourceLocation: sourceLocation)
    }

    private func checkParents(_ expected: Array<Int>, _ filter: (Projection<RegexParent, RegexParent>) -> SwiftStorage.Filter<RegexParent>,
                              swift: (RegexParent) -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let store = try Store(schema: try Schema(RegexParent.self), location: .memory)
        for parent in parents { try await store.save(parent) }
        let fetched = try await store.fetch(RegexParent.self, where: filter)
        #expect(fetched.map(\.id) == expected, sourceLocation: sourceLocation)
        #expect(parents.filter(swift).map(\.id) == expected, sourceLocation: sourceLocation)
    }

    private func sql(_ filter: (Projection<RegexNote, RegexNote>) -> SwiftStorage.Filter<RegexNote>) throws -> (String, Array<SQLiteValue>) {
        let compiled = try FilterCompiler.compile(filter(Projection()), schema: try Schema(RegexNote.self))
        return (try compiled.condition.sql(), compiled.bindings)
    }

    // MARK: - Capturing and SQL

    @Test
    func eachMethodCapturesItsKindOfMatch() {
        let text = Projection<RegexNote, RegexNote>().text
        let expected: Array<(SwiftStorage.Filter<RegexNote>, FilterRegex.Match)> = [
            (text.contains(/a/), .anywhere), (text.starts(with: /a/), .prefix), (text.wholeMatch(of: /a/), .whole),
        ]
        for (filter, match) in expected {
            guard case .matches(.path(let path), let regex) = filter.node else { Issue.record("got \(filter.node)"); continue }
            #expect(path.keyPaths == [\RegexNote.text])
            #expect(regex.match == match)
        }
    }

    // RegexBuilder, imported here, makes String a RegexComponent
    @Test
    func stringsStillUseTheStringOverload() throws {
        let (sql, bindings) = try sql { $0.text.contains("a.c") }
        #expect(sql == "instr ( Q_RegexNote.text , ?1 ) > 0")
        #expect(bindings == [.text("a.c")])
    }

    @Test
    func compilesToRegexp() throws {
        let (sql, bindings) = try sql { $0.text.contains(/a/) }
        #expect(sql == "Q_RegexNote.text REGEXP ?1")
        guard case .regex? = bindings.first, bindings.count == 1 else { Issue.record("got \(bindings)"); return }
    }

    @Test
    func negationWrapsRegexp() throws {
        #expect(try sql { !$0.text.contains(/a/) }.0 == "NOT Q_RegexNote.text REGEXP ?1")
    }

    @Test
    func regexesAreNumberedWithOtherParameters() throws {
        let (sql, bindings) = try sql { $0.id > 1 && $0.text.contains(/a/) && $0.id < 9 }
        #expect(sql == "Q_RegexNote.id > ?1 AND Q_RegexNote.text REGEXP ?2 AND Q_RegexNote.id < ?3")
        guard case .regex = bindings[1] else { Issue.record("got \(bindings)"); return }
        #expect(bindings[0] == .integer(1))
        #expect(bindings[2] == .integer(9))
    }

    // MARK: - Kinds of match

    @Test
    func contains() async throws {
        try await check([1, 2], { $0.text.contains(/d[aeiou]/) }, swift: { $0.text.contains(/d[aeiou]/) })
        try await check([], { $0.text.contains(/xyz+/) }, swift: { $0.text.contains(/xyz+/) })
    }

    @Test
    func startsWith() async throws {
        try await check([4, 5], { $0.text.starts(with: /\d{5}/) }, swift: { $0.text.starts(with: /\d{5}/) })
        try await check([], { $0.text.starts(with: /lovelace/) }, swift: { $0.text.starts(with: /lovelace/) })
    }

    @Test
    func wholeMatch() async throws {
        try await check([5], { $0.text.wholeMatch(of: /\d{5}/) }, swift: { $0.text.wholeMatch(of: /\d{5}/) != nil })
        try await check([4, 5], { $0.text.wholeMatch(of: /\d{5}(-\d{4})?/) }, swift: { $0.text.wholeMatch(of: /\d{5}(-\d{4})?/) != nil })
    }

    @Test
    func emptyText() async throws {
        try await check([3], { $0.text.wholeMatch(of: /a*/) }, swift: { $0.text.wholeMatch(of: /a*/) != nil })
        try await check([3], { $0.text.contains(/^$/) }, swift: { $0.text.contains(/^$/) })
    }

    @Test
    func aRegexThatMatchesNothingMatchesEverything() async throws {
        let all = notes.map(\.id)
        try await check(all, { $0.text.contains(/x*/) }, swift: { $0.text.contains(/x*/) })
        try await check(all, { $0.text.starts(with: /x*/) }, swift: { $0.text.starts(with: /x*/) })
    }

    @Test
    func anchors() async throws {
        try await check([5], { $0.text.contains(/^\d+$/) }, swift: { $0.text.contains(/^\d+$/) })
        try await check([2], { $0.text.contains(/lace$/) }, swift: { $0.text.contains(/lace$/) })
        // lines only count when asked for
        try await check([], { $0.text.contains(/^second/) }, swift: { $0.text.contains(/^second/) })
        try await check([6], { $0.text.contains(/^second/.anchorsMatchLineEndings()) }, swift: { $0.text.contains(/^second/.anchorsMatchLineEndings()) })
    }

    @Test
    func dotsAndNewlines() async throws {
        try await check([], { $0.text.contains(/first.second/) }, swift: { $0.text.contains(/first.second/) })
        try await check([6], { $0.text.contains(/first.second/.dotMatchesNewlines()) }, swift: { $0.text.contains(/first.second/.dotMatchesNewlines()) })
    }

    @Test
    func caseSensitivity() async throws {
        try await check([1], { $0.text.contains(/Ada/) }, swift: { $0.text.contains(/Ada/) })
        try await check([1, 2], { $0.text.contains(/ADA/.ignoresCase()) }, swift: { $0.text.contains(/ADA/.ignoresCase()) })
        try await check([1, 2], { $0.text.contains(/(?i)ADA/) }, swift: { $0.text.contains(/(?i)ADA/) })
    }

    @Test
    func sqlWildcardsAreLiteral() async throws {
        try await check([11], { $0.text.contains(/%/) }, swift: { $0.text.contains(/%/) })
        try await check([11], { $0.text.contains(/a_b/) }, swift: { $0.text.contains(/a_b/) })
    }

    // MARK: - Ways to write a regex

    @Test
    func regexBuilder() async throws {
        let zip = Regex {
            Repeat(.digit, count: 5)
            Optionally {
                "-"
                Repeat(.digit, count: 4)
            }
        }
        try await check([4, 5], { $0.text.wholeMatch(of: zip) }, swift: { $0.text.wholeMatch(of: zip) != nil })
    }

    @Test
    func runtimePatterns() async throws {
        let regex = try Regex("^9.*[2-4]$")
        try await check([4], { $0.text.contains(regex) }, swift: { $0.text.contains(regex) })
        #expect(throws: (any Error).self) { try Regex("(unclosed") }
    }

    @Test
    func capturesAndBackreferences() async throws {
        try await check([6], { $0.text.contains(/(?<first>first)\s(second)/) }, swift: { $0.text.contains(/(?<first>first)\s(second)/) })
        // only "100%" has a doubled character
        try await check([11], { $0.text.contains(/(.)\1/) }, swift: { $0.text.contains(/(.)\1/) })
    }

    // MARK: - Unicode

    @Test
    func accentsMatchHoweverTheyAreComposed() async throws {
        try await check([8, 9], { $0.text.wholeMatch(of: /caf\u{E9}/) }, swift: { $0.text.wholeMatch(of: /caf\u{E9}/) != nil })
        try await check([8, 9], { $0.text.wholeMatch(of: /caf./) }, swift: { $0.text.wholeMatch(of: /caf./) != nil })
    }

    @Test
    func dotMatchesAWholeCharacter() async throws {
        try await check([10], { $0.text.wholeMatch(of: /./) }, swift: { $0.text.wholeMatch(of: /./) != nil })
        let scalars = /.{5}/.matchingSemantics(.unicodeScalar)
        // the family is five scalars, as are the zip code and the decomposed café
        try await check([5, 9, 10], { $0.text.wholeMatch(of: scalars) }, swift: { $0.text.wholeMatch(of: scalars) != nil })
    }

    @Test
    func textAfterNULIsSearched() async throws {
        try await check([7], { $0.text.contains(/after$/) }, swift: { $0.text.contains(/after$/) })
    }

    // MARK: - Combining

    @Test
    func negation() async throws {
        try await check([1, 2, 3, 6, 7, 8, 9, 10], { !$0.text.contains(/\d/) }, swift: { !$0.text.contains(/\d/) })
    }

    @Test
    func andOr() async throws {
        try await check([4], { $0.text.contains(/^9/) && $0.text.contains(/4$/) }, swift: { $0.text.contains(/^9/) && $0.text.contains(/4$/) })
        try await check([1, 4], { $0.text.contains(/^A/) || $0.text.contains(/4$/) }, swift: { $0.text.contains(/^A/) || $0.text.contains(/4$/) })
        try await check([5], { $0.text.contains(/^9/) && $0.id > 4 }, swift: { $0.text.contains(/^9/) && $0.id > 4 })
    }

    @Test
    func filterArrays() async throws {
        try await check([4], { Filter(and: [$0.text.contains(/^9/), $0.text.contains(/4$/)]) }, swift: { $0.text.contains(/^9/) && $0.text.contains(/4$/) })
    }

    @Test
    func optionalsWithAFallback() async throws {
        try await check([2], { ($0.nickname ?? "").contains(/^C/) }, swift: { ($0.nickname ?? "").contains(/^C/) })
        // nil and "" both count as empty
        try await check([1, 3, 5, 7], { ($0.nickname ?? "").wholeMatch(of: /x*/) }, swift: { ($0.nickname ?? "").wholeMatch(of: /x*/) != nil })
        try await check([1, 3, 5, 7], { !($0.nickname ?? "").contains(/./) }, swift: { !($0.nickname ?? "").contains(/./) })
    }

    // MARK: - Reuse

    @Test
    func aFilterCanBeUsedAgain() async throws {
        let filter = Projection<RegexNote, RegexNote>().text.contains(/^\d/)
        let first = try await noteStore()
        let second = try await noteStore()
        for store in [first, second, first] {
            #expect(try await store.fetch(RegexNote.self, matching: filter).map(\.id) == [4, 5, 11])
        }
    }

    @Test
    func aFilterCanBeUsedByManyStoresAtOnce() async throws {
        let filter = Projection<RegexNote, RegexNote>().text.contains(/^\d/)
        let results = try await withThrowingTaskGroup(of: Array<Int>.self) { group in
            for _ in 0 ..< 8 {
                group.addTask { try await self.noteStore().fetch(RegexNote.self, matching: filter).map(\.id) }
            }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        #expect(results == Array(repeating: [4, 5, 11], count: 8))
    }

    @Test
    func theStatementReleasesItsRegex() throws {
        let connection = try Connection(location: .memory)
        weak var released: FilterRegex?
        do {
            let regex = FilterRegex(/a/, match: .anywhere)
            released = regex
            #expect(try connection.query("SELECT 'cat' REGEXP ?1", [.regex(regex)]) == [[.integer(1)]])
        }
        #expect(released == nil)
    }

    // MARK: - Relationships and collections

    @Test
    func throughARelationship() async throws {
        try await checkParents([1], { $0.child.name.contains(/^K/) }, swift: { $0.child.name.contains(/^K/) })
        try await checkParents([3], { ($0.maybe.name ?? "").contains(/^K/) }, swift: { ($0.maybe?.name ?? "").contains(/^K/) })
        try await checkParents([1, 2], { !($0.maybe.name ?? "").contains(/^K/) }, swift: { !($0.maybe?.name ?? "").contains(/^K/) })
    }

    @Test
    func storedElements() async throws {
        try await checkParents([1], { $0.children.contains { $0.name.contains(/^K/) } }, swift: { $0.children.contains { $0.name.contains(/^K/) } })
        try await checkParents([2, 3], { $0.children.allSatisfy { $0.name.contains(/^S/) } }, swift: { $0.children.allSatisfy { $0.name.contains(/^S/) } })
    }

    @Test
    func primitiveElements() async throws {
        try await checkParents([1], { $0.tags.contains { $0.contains(/^s.+t$/) } }, swift: { $0.tags.contains { $0.contains(/^s.+t$/) } })
        try await checkParents([1, 2], { $0.tags.allSatisfy { $0.starts(with: /s/) } }, swift: { $0.tags.allSatisfy { $0.starts(with: /s/) } })
        try await checkParents([3], { $0.labels.contains { $0.wholeMatch(of: /gr[ae]y/) } }, swift: { $0.labels.contains { $0.wholeMatch(of: /gr[ae]y/) != nil } })
        try await checkParents([1, 2], { !$0.labels.contains { $0.wholeMatch(of: /gr[ae]y/) } }, swift: { !$0.labels.contains { $0.wholeMatch(of: /gr[ae]y/) != nil } })
    }

    @Test
    func dictionaries() async throws {
        try await checkParents([3], { $0.rooms.keys.contains { $0.contains(/^y/) } }, swift: { $0.rooms.keys.contains { $0.contains(/^y/) } })
        try await checkParents([1, 3], { $0.rooms.values.contains { $0.contains(/^bl/) } }, swift: { $0.rooms.values.contains { $0.contains(/^bl/) } })
        try await checkParents([1, 2], { $0.rooms.values.allSatisfy { $0.contains(/^bl/) } }, swift: { $0.rooms.values.allSatisfy { $0.contains(/^bl/) } })
        try await checkParents([1], { ($0.rooms["den"] ?? "").contains(/ue$/) }, swift: { ($0.rooms["den"] ?? "").contains(/ue$/) })
    }

    // MARK: - Errors and the SQLite function

    @Test
    func aRegexThatThrowsFailsTheFetch() async throws {
        let store = try await noteStore()
        let throwing = Regex {
            TryCapture { OneOrMore(.digit) } transform: { (_: Substring) throws -> Int? in throw RegexFailure() }
        }
        do {
            _ = try await store.fetch(RegexNote.self) { $0.text.contains(throwing) }
            Issue.record("expected an error")
        } catch {
            guard case .sqlite(let sqlite) = error else { Issue.record("got \(error)"); return }
            #expect(sqlite.message.contains("RegexFailure"))
        }
        // the failed transaction doesn't linger
        #expect(try await store.fetch(RegexNote.self) { $0.text.contains(/Ada/) }.map(\.id) == [1])
    }

    @Test
    func unstoredPropertiesAreRejected() throws {
        #expect(throws: StoreError.self) { try sql { $0.text.localizedCapitalized.contains(/a/) } }
    }

    @Test
    func nullGivesNull() throws {
        let connection = try Connection(location: .memory)
        #expect(try connection.query("SELECT NULL REGEXP ?1", [.regex(FilterRegex(/a/, match: .anywhere))]) == [[.null]])
    }

    @Test
    func onlyFiltersCanSupplyARegex() throws {
        let connection = try Connection(location: .memory)
        #expect(throws: SQLiteError.self) { try connection.query("SELECT 'a' REGEXP 'a'") }
    }
}
