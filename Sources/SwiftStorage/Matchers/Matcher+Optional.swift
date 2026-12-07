//
//  Matcher+Optional.swift
//  ORM
//
//  Created by Dave DeLong on 12/7/26.
//

// Every optional gets equality, since nil is always storable. The wrapped type isn't constrained, so an optional
// relationship gets it too, compared the same way as a non-optional one.
extension Matcher {
    public static func == <W>(lhs: Self, rhs: W?) -> Filter<T> where V == W? { filter(lhs, .equal, rhs) }
    public static func == <W>(lhs: W?, rhs: Self) -> Filter<T> where V == W? { filter(lhs, .equal, rhs) }
    public static func == <W>(lhs: Self, rhs: Self) -> Filter<T> where V == W? { filter(lhs, .equal, rhs) }
    public static func != <W>(lhs: Self, rhs: W?) -> Filter<T> where V == W? { filter(lhs, .notEqual, rhs) }
    public static func != <W>(lhs: W?, rhs: Self) -> Filter<T> where V == W? { filter(lhs, .notEqual, rhs) }
    public static func != <W>(lhs: Self, rhs: Self) -> Filter<T> where V == W? { filter(lhs, .notEqual, rhs) }
}

extension Matcher {

    /// The property's value, or `defaultValue` where it's nil, like Swift's `??`.
    ///
    /// ```swift
    /// try await store.fetch(Person.self) { ($0.pet.age ?? 0) > 3 }
    /// ```
    public static func ?? <W>(lhs: Self, rhs: W) -> Matcher<T, W> where V == W? {
        Matcher<T, W>(operand: .coalesce(lhs.operand, FilterOperand(rhs)))
    }

}
