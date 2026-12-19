import Foundation

/// A value shared between threads, read and written only under a lock. Callers must not leak non-Sendable references out of it.
final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func withLock<R>(_ body: (inout Value) throws -> R) rethrows -> R { lock.lock(); defer { lock.unlock() }; return try body(&value) }
    var get: Value { withLock { $0 } }
    func set(_ v: Value) { withLock { $0 = v } }
}
