import Foundation
import os

/// Verrou léger utilisable depuis un contexte asynchrone.
///
/// `NSLock.lock()` est marqué indisponible en contexte `async` : le compilateur
/// refuse qu'un verrou traverse un point de suspension. Encapsuler la section
/// critique dans une fonction **synchrone** résout le problème — il devient
/// impossible d'attendre en le tenant.
///
/// Le verrou est alloué sur le tas : `os_unfair_lock` doit conserver une
/// adresse stable, ce qu'une propriété stockée manipulée par
/// `withUnsafeMutablePointer` ne garantit pas.
final class UnfairLock: @unchecked Sendable {
    private let pointer: UnsafeMutablePointer<os_unfair_lock_s>

    init() {
        pointer = .allocate(capacity: 1)
        pointer.initialize(to: os_unfair_lock_s())
    }

    deinit {
        pointer.deinitialize(count: 1)
        pointer.deallocate()
    }

    /// Exécute `body` sous verrou. `body` ne doit pas suspendre.
    @inline(__always)
    func withLock<T>(_ body: () throws -> T) rethrows -> T {
        os_unfair_lock_lock(pointer)
        defer { os_unfair_lock_unlock(pointer) }
        return try body()
    }
}

/// Boîte protégée par verrou, pour une valeur partagée entre files.
final class Protected<Value>: @unchecked Sendable {
    private var value: Value
    private let lock = UnfairLock()

    init(_ value: Value) { self.value = value }

    @inline(__always)
    func read<T>(_ body: (Value) throws -> T) rethrows -> T {
        try lock.withLock { try body(value) }
    }

    @inline(__always)
    func write<T>(_ body: (inout Value) throws -> T) rethrows -> T {
        try lock.withLock { try body(&value) }
    }
}
