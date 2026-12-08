//
//  BimapTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Testing
@testable import SwiftStorage

struct BimapTests {

    @Test
    func looksUpBothWays() {
        let map = Bimap([(1, "one"), (2, "two")])
        #expect(map[1] == "one")
        #expect(map["two"] == 2)
        #expect(map[3] == nil)
        #expect(map["three"] == nil)
    }

    @Test
    func settingEitherSideSetsTheOther() {
        var map = Bimap<Int, String>()
        map[1] = "one"
        #expect(map["one"] == 1)
        map["two"] = 2
        #expect(map[2] == "two")
    }

    @Test
    func replacingForgetsTheOldPair() {
        var map = Bimap([(1, "one"), (2, "two")])
        map[1] = "uno"
        #expect(map["one"] == nil)
        map["uno"] = 3
        #expect(map[1] == nil)
        // taking another pair's value
        map[3] = "two"
        #expect(map[2] == nil)
        #expect(map["two"] == 3)
        #expect(map["uno"] == nil)
    }

    @Test
    func settingNilRemovesThePair() {
        var map = Bimap([(1, "one"), (2, "two")])
        map[1] = nil
        #expect(map["one"] == nil)
        map["two"] = nil
        #expect(map[2] == nil)
    }

    @Test
    func descriptions() {
        #expect(Bimap([(1, "one")]).description == "Bimap<Int, String>(1: 1 <-> one)")
    }
}
