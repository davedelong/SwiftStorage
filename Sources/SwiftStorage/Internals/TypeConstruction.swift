//
//  File.swift
//  ORM
//
//  Created by Dave DeLong on 11/27/26.
//

import Foundation

enum ConstructionError: Error, CustomStringConvertible {
    case notAStruct(Any.Type)
    case noReflectionMetadata(Any.Type)
    case missingValue(field: String)
    case typeMismatch(field: String, expected: Any.Type, got: Any.Type)
    case unexpectedValues(Set<String>)
    var description: String {
        switch self {
            case .notAStruct(let t): "\(t) is not a struct"
            case .noReflectionMetadata(let t): "\(t) has no reflection metadata"
            case .missingValue(let f): "missing value for \(f)"
            case .typeMismatch(let f, let e, let g): "\(f): expected \(e), got \(g)"
            case .unexpectedValues(let s): "no stored fields named \(s.sorted())"
        }
    }
}

/// Writes `value` into uninitialized memory at `p` as `fieldType`, using `as?` so that
/// e.g. an `Int` can fill an `Int?` field. Returns a closure that deinitializes it.
func initializeField(_ p: UnsafeMutableRawPointer, as fieldType: Any.Type, with value: Any, name: String) throws -> () -> Void {
    func go<F>(_: F.Type) throws -> () -> Void {
        guard let v = value as? F else {
            throw ConstructionError.typeMismatch(field: name, expected: F.self, got: Swift.type(of: value))
        }
        let typed = p.assumingMemoryBound(to: F.self)
        typed.initialize(to: v)
        return { typed.deinitialize(count: 1) }
    }
    return try _openExistential(fieldType, do: go)
}

func construct(_ type: Any.Type, values: [String: Any]) throws -> Any {
    func go<T>(_: T.Type) throws -> Any {
        let fields = try storedFields(of: T.self)
        let extra = Set(values.keys).subtracting(fields.map(\.name))
        guard extra.isEmpty else { throw ConstructionError.unexpectedValues(extra) }
        
        let storage = UnsafeMutablePointer<T>.allocate(capacity: 1)
        defer { storage.deallocate() }
        let raw = UnsafeMutableRawPointer(storage)
        var cleanups: [() -> Void] = []
        do {
            for field in fields {
                guard let value = values[field.name] else { throw ConstructionError.missingValue(field: field.name) }
                cleanups.append(try initializeField(raw + field.offset, as: field.type, with: value, name: field.name))
            }
        } catch {
            cleanups.forEach { $0() }   // undo partial initialization so nothing leaks
            throw error
        }
        return storage.move()          // every field is initialized: the T is now whole
    }
    guard _isStruct(type) else { throw ConstructionError.notAStruct(type) }
    return try _openExistential(type, do: go)
}

func _isStruct(_ t: Any.Type) -> Bool {
    // MetadataKind for struct is 0x200
    unsafeBitCast(t, to: UnsafePointer<Int>.self).pointee == 0x200
}
