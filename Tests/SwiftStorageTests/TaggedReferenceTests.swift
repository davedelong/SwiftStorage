//
//  TaggedReferenceTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/9/26.
//

import Foundation
import Testing
@testable import SwiftStorage

/// Shaped like a `Tagged`, but not one: it's stored as its raw value, with or without the trait.
private struct Lookalike<Tag, RawValue: Hashable & Sendable>: RawRepresentable, Hashable, Sendable {
    var rawValue: RawValue
}

private enum Plain {
    struct Shop: Identifiable, Hashable { var id: Lookalike<Shop, String>; var name: String }
    struct Order: Identifiable, Hashable { var id: Int; var shopID: Lookalike<Shop, String> }
}

struct UntaggedIDTests {

    @Test
    func lookalikesAreValues() async throws {
        let store = try Store(storing: Plain.Order.self, location: .memory)
        // nothing refers to a shop, so it's not stored
        #expect(try Schema(Plain.Order.self).coreTypes.count == 1)
        let order = Plain.Order(id: 1, shopID: .init(rawValue: "x"))
        try await store.save(order)
        #expect(try await store.fetchAll(Plain.Order.self) == [order])
    }

    #if !Tagged
    @Test
    func withoutTheTrait() {
        #expect(supportsTaggedIDs == false)
    }
    #endif
}

#if Tagged
import Tagged

private enum Shops {
    struct Shop: Identifiable, Hashable { var id: Tagged<Shop, String>; var name: String }
    struct Order: Identifiable, Hashable {
        var id: Int
        var shopID: Shop.ID
        var maybeShopID: Shop.ID?
        var shopIDs: Array<Shop.ID>
        var uniqueShopIDs: Set<Shop.ID>
        var ratings: Dictionary<Shop.ID, Int>
        var named: Dictionary<String, Shop.ID>
    }
    /// Not a reference: the tag isn't Identifiable, or the id isn't this type.
    enum Kind {}
    struct Other: Identifiable, Hashable { var id: String }
    struct Unrelated: Identifiable, Hashable { var id: Int; var kind: Tagged<Kind, String>; var other: Tagged<Other, String> }
}

private enum Computed {
    struct Shop: Identifiable, Hashable {
        var name: String
        var id: Tagged<Shop, String> { .init(rawValue: name.lowercased()) }
    }
    struct Order: Identifiable, Hashable { var id: Int; var shopID: Shop.ID }
}

private enum Integers {
    struct User: Identifiable, Hashable { var id: Tagged<User, Int>; var name: String }
    struct Post: Identifiable, Hashable { var id: Int; var authorID: User.ID; var editorID: User.ID? }
}

private enum Nested {
    struct Shop: Identifiable, Hashable { var id: Tagged<Shop, String> }
    struct Line: Hashable { var shopID: Shop.ID; var count: Int }
    struct Order: Identifiable, Hashable { var id: Int; var lines: Array<Line> }
}

private enum Before {
    struct Shop: Identifiable, Hashable { var id: String; var name: String }
    struct Order: Identifiable, Hashable { var id: Int; var shopID: String; var maybeShopID: String? }
}
private enum After {
    struct Shop: Identifiable, Hashable { var id: Tagged<Shop, String>; var name: String }
    struct Order: Identifiable, Hashable { var id: Int; var shopID: Shop.ID; var maybeShopID: Shop.ID? }
}

struct TaggedReferenceTests {

    private let shop = Shops.Shop(id: "a", name: "A")
    private let other = Shops.Shop(id: "b", name: "B")

    private var order: Shops.Order {
        Shops.Order(id: 1, shopID: shop.id, maybeShopID: other.id, shopIDs: [shop.id, other.id, shop.id], uniqueShopIDs: [other.id],
                    ratings: [shop.id: 5, other.id: 3], named: ["first": shop.id, "second": other.id])
    }

    private func makeStore() throws -> Store {
        try Store(storing: Shops.Order.self, location: .memory)
    }

    private func sql(_ store: Store, _ table: String) async throws -> String {
        let rows = try await store.rows("SELECT sql FROM sqlite_schema WHERE name = ?", [.text(table)])
        guard case .text(let sql)? = rows.first?.first else { return "" }
        return sql
    }

    // MARK: - Schema

    @Test
    func theReferencedTypeIsStoredToo() throws {
        #expect(try Schema(Shops.Order.self).coreTypes.contains { $0 == Shops.Shop.self })
    }

    @Test
    func idsAreForeignKeys() async throws {
        let store = try makeStore()
        let order = try await sql(store, "Q_Order")
        #expect(order.contains("FOREIGN KEY ( shopID ) REFERENCES Q_Shop ( id ) ON DELETE NO ACTION DEFERRABLE INITIALLY DEFERRED"))
        #expect(order.contains("FOREIGN KEY ( maybeShopID ) REFERENCES Q_Shop ( id ) ON DELETE SET NULL DEFERRABLE INITIALLY DEFERRED"))
        // still a column of the base table, the way it's stored without the trait
        #expect(order.contains("shopID TEXT NOT NULL"))
        #expect(try await sql(store, "Q_Order_shopIDs").contains("FOREIGN KEY ( value ) REFERENCES Q_Shop ( id ) ON DELETE CASCADE DEFERRABLE INITIALLY DEFERRED"))
        #expect(try await sql(store, "Q_Order_ratings").contains("FOREIGN KEY ( \"key\" ) REFERENCES Q_Shop ( id ) ON DELETE CASCADE"))
        #expect(try await sql(store, "Q_Order_named").contains("FOREIGN KEY ( value ) REFERENCES Q_Shop ( id ) ON DELETE CASCADE"))
    }

    @Test
    func otherTaggedValuesAreValues() async throws {
        let store = try Store(storing: Shops.Unrelated.self, location: .memory)
        #expect(try Schema(Shops.Unrelated.self).coreTypes.count == 1)
        #expect(try await sql(store, "Q_Unrelated").contains("FOREIGN KEY") == false)
        let value = Shops.Unrelated(id: 1, kind: "k", other: "o")
        try await store.save(value)
        #expect(try await store.fetchAll(Shops.Unrelated.self) == [value])
    }

    // MARK: - Saving and fetching

    @Test
    func savingAndFetching() async throws {
        let store = try makeStore()
        try await store.save(shop, other)
        try await store.save(order)
        #expect(try await store.fetchAll(Shops.Order.self) == [order])
        // the shops aren't changed by saving what refers to them
        #expect(try await store.fetchAll(Shops.Shop.self) == [shop, other])
    }

    @Test
    func fetchingDoesntReadWhatsReferenced() throws {
        let tables = try Schema(Shops.Order.self).tables(holding: TypeDescriptor.for(Shops.Order.self))
        #expect(tables.contains("Q_Shop") == false)
        #expect(tables.contains("Q_Order_shopIDs"))
    }

    @Test
    func theReferencedValueHasToBeStored() async throws {
        let store = try makeStore()
        try await store.save(shop)
        await #expect(throws: StoreError.self) { try await store.save(order) }
        #expect(try await store.fetchAll(Shops.Order.self).isEmpty)
    }

    @Test
    func theReferencedValueCanBeSavedLater() async throws {
        let store = try makeStore()
        let (order, shop, other) = (self.order, self.shop, self.other)
        try await store.transaction { tx in
            try tx.save(order)
            try tx.save(shop)
            try tx.save(other)
        }
        try await store.save(Shops.Order(id: 2, shopID: shop.id, shopIDs: [], uniqueShopIDs: [], ratings: [:], named: [:]), Shops.Shop(id: "c", name: "C"))
        #expect(try await store.fetchAll(Shops.Order.self).count == 2)
    }

    @Test
    func unchangedIDsArentWritten() async throws {
        let store = try makeStore()
        try await store.save(shop, other)
        try await store.save(order)
        #expect(try await store.changes { try $0.save(order) } == ([], 0))
        var moved = order
        moved.maybeShopID = nil
        let changed = moved
        #expect(try await store.changes { try $0.save(changed) }.tables == ["Q_Order"])
    }

    // MARK: - Filters

    @Test
    func filteringByID() async throws {
        let store = try makeStore()
        try await store.save(shop, other)
        let second = Shops.Order(id: 2, shopID: other.id, shopIDs: [other.id], uniqueShopIDs: [], ratings: [:], named: [:])
        try await store.save(order, second)
        let id = shop.id
        #expect(try await store.fetch(Shops.Order.self) { $0.shopID == id }.map(\.id) == [1])
        #expect(try await store.fetch(Shops.Order.self) { $0.maybeShopID == nil }.map(\.id) == [2])
        #expect(try await store.fetch(Shops.Order.self) { $0.shopIDs.contains(id) }.map(\.id) == [1])
        #expect(try await store.fetch(Shops.Order.self) { $0.ratings[id] == 5 }.map(\.id) == [1])
    }

    // MARK: - Deleting

    @Test
    func deletingWhatARequiredIDRefersTo() async throws {
        let store = try makeStore()
        try await store.save(shop, other)
        try await store.save(order)
        await #expect {
            try await store.delete(shop)
        } throws: { error in
            guard case .cannotDelete(let type, let reason) = error as? StoreError else { return false }
            return type == Shops.Shop.self && reason.contains("requires it as its shopID")
        }
        #expect(try await store.fetchAll(Shops.Shop.self) == [shop, other])
        #expect(try await store.fetchAll(Shops.Order.self) == [order])
    }

    @Test
    func deletingWhatOtherIDsReferTo() async throws {
        let store = try makeStore()
        try await store.save(shop, other)
        try await store.save(order)
        try await store.delete(other)
        let expected = Shops.Order(id: 1, shopID: shop.id, maybeShopID: nil, shopIDs: [shop.id, shop.id], uniqueShopIDs: [],
                                   ratings: [shop.id: 5], named: ["first": shop.id])
        #expect(try await store.fetchAll(Shops.Order.self) == [expected])
    }

    @Test
    func deletingBoth() async throws {
        let store = try makeStore()
        try await store.save(shop, other)
        try await store.save(order)
        try await store.delete(shop, order)
        #expect(try await store.fetchAll(Shops.Order.self).isEmpty)
        #expect(try await store.fetchAll(Shops.Shop.self) == [other])
    }

    @Test
    func deletingNotifiesWhatChanged() async throws {
        let store = try makeStore()
        try await store.save(shop, other)
        try await store.save(order)
        let changed = try await store.changes { try $0.delete(other) }.tables
        #expect(changed.isSuperset(of: ["Q_Shop", "Q_Order", "Q_Order_shopIDs", "Q_Order_ratings"]))
    }

    // MARK: - Kinds of ids

    @Test
    func computedIDs() async throws {
        let store = try Store(storing: Computed.Order.self, location: .memory)
        let shop = Computed.Shop(name: "Corner")
        try await store.save(shop)
        try await store.save(Computed.Order(id: 1, shopID: shop.id))
        #expect(try await store.fetchAll(Computed.Order.self) == [.init(id: 1, shopID: "corner")])
        await #expect(throws: StoreError.self) { try await store.save(Computed.Order(id: 2, shopID: "elsewhere")) }
    }

    @Test
    func integerIDs() async throws {
        let store = try Store(storing: Integers.Post.self, location: .memory)
        #expect(try await sql(store, "Q_Post").contains("authorID INTEGER NOT NULL CONSTRAINT Int"))
        try await store.save(Integers.User(id: 7, name: "Ann"))
        let post = Integers.Post(id: 1, authorID: 7, editorID: 7)
        try await store.save(post)
        #expect(try await store.fetchAll(Integers.Post.self) == [post])
        await #expect(throws: StoreError.self) { try await store.delete(Integers.User(id: 7, name: "Ann")) }
    }

    @Test
    func idsInValuesThatArentIdentifiable() async throws {
        let store = try Store(storing: Nested.Order.self, location: .memory)
        let shop = Nested.Shop(id: "s")
        try await store.save(shop)
        let order = Nested.Order(id: 1, lines: [.init(shopID: "s", count: 2)])
        try await store.save(order)
        #expect(try await store.fetchAll(Nested.Order.self) == [order])
        await #expect(throws: StoreError.self) { try await store.delete(shop) }
        await #expect(throws: StoreError.self) { try await store.save(Nested.Order(id: 2, lines: [.init(shopID: "nope", count: 1)])) }
    }
}

// MARK: - Migration

@Suite(.temporaryFolder)
struct TaggedReferenceMigrationTests {

    private let file: URL

    init() throws {
        file = try #require(TemporaryFolder.current).appending(path: "store.db")
    }

    private func open(_ types: any Any.Type...) throws -> Store {
        try Store(schema: Schema(types: types), location: .file(file))
    }

    @Test
    func valuesBecomeReferences() async throws {
        do {
            let store = try open(Before.Order.self, Before.Shop.self)
            try await store.save(Before.Shop(id: "a", name: "A"))
            try await store.save(Before.Order(id: 1, shopID: "a", maybeShopID: nil))
        }
        let store = try open(After.Order.self)
        #expect(try await store.fetchAll(After.Order.self) == [.init(id: 1, shopID: "a", maybeShopID: nil)])
        #expect(try await store.rows("PRAGMA foreign_key_check").isEmpty)
        await #expect(throws: StoreError.self) { try await store.save(After.Order(id: 2, shopID: "nope", maybeShopID: nil)) }
    }

    @Test
    func valuesThatDontReferToAnything() async throws {
        do {
            let store = try open(Before.Order.self, Before.Shop.self)
            try await store.save(Before.Shop(id: "a", name: "A"))
            try await store.save(Before.Order(id: 1, shopID: "a", maybeShopID: "nope"))
        }
        do {
            _ = try open(After.Order.self)
            Issue.record("It should be incompatible")
        } catch StoreError.incompatibleTable(let name, let problems) {
            #expect(name == "Q_Order")
            #expect(problems.count == 1)
        }
        // nothing changed
        #expect(try await open(Before.Order.self).fetchAll(Before.Order.self) == [.init(id: 1, shopID: "a", maybeShopID: "nope")])
    }

    @Test
    func referencesBecomeValues() async throws {
        do {
            let store = try open(After.Order.self)
            try await store.save(After.Shop(id: "a", name: "A"))
            try await store.save(After.Order(id: 1, shopID: "a", maybeShopID: "a"))
        }
        let store = try open(Before.Order.self, Before.Shop.self)
        try await store.save(Before.Order(id: 2, shopID: "nope", maybeShopID: nil))
        #expect(try await store.fetchAll(Before.Order.self).map(\.shopID) == ["a", "nope"])
    }
}
#endif
