//
//  CommonPrefixTests.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Testing
@testable import SwiftStorage

struct PrefixedWithALongName { var x: Int }
enum Prefix {
    struct Short { var x: Int }
}

struct CommonPrefixTests {

    @Test
    func commonPrefixes() {
        #expect(["abc", "abd"].longestCommonPrefix() == "ab")
        #expect(["abc", "abc"].longestCommonPrefix() == "abc")
        #expect(["abc", "ab", "abcd"].longestCommonPrefix() == "ab")
        #expect(["abc"].longestCommonPrefix() == "abc")
    }

    @Test
    func nothingInCommon() {
        #expect(Array<String>().longestCommonPrefix() == nil)
        #expect(["abc", "xyz"].longestCommonPrefix() == nil)
        #expect(["abc", "xyz", "abc"].longestCommonPrefix() == nil)
        #expect(["abc", ""].longestCommonPrefix() == nil)
    }

    @Test
    func shorterStringsThatDiffer() {
        #expect(["abcdef", "xyz"].longestCommonPrefix() == nil)
        #expect(["abcdef", "abx"].longestCommonPrefix() == "ab")
        #expect(["M.Library", "M.X.Y"].longestCommonPrefix() == "M.")
    }

    @Test
    func tableNamesKeepEverythingAfterTheModule() throws {
        // the second name is shorter, with its own period
        for schema in [try Schema(PrefixedWithALongName.self, Prefix.Short.self), try Schema(Prefix.Short.self, PrefixedWithALongName.self)] {
            #expect(try schema.baseTable(for: PrefixedWithALongName.self).tableName.value == "Q_PrefixedWithALongName")
            #expect(try schema.baseTable(for: Prefix.Short.self).tableName.value == "Q_Prefix.Short")
        }
    }
}
