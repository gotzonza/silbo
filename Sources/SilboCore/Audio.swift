import Darwin

/// Audio samples (16 kHz mono) in pages of their own, given back to macOS as soon as nobody uses them.
///
/// It works like `[Float]` (a value, copied on write), but `malloc` keeps the large blocks it frees for later: with
/// arrays, the menu bar app stayed tens of MB bigger after a few dictations of a minute or two.
public struct Audio: RandomAccessCollection, ExpressibleByArrayLiteral, Sendable {
    /// Mapped pages. Only written while a single `Audio` refers to them, hence `@unchecked`.
    private final class Pages: @unchecked Sendable {
        let base: UnsafeMutablePointer<Float>
        let bytes: Int
        var capacity: Int { bytes / MemoryLayout<Float>.stride }

        init(capacity: Int) {
            let page = Int(getpagesize())
            bytes = (Swift.max(capacity, 1) * MemoryLayout<Float>.stride + page - 1) / page * page
            guard let p = mmap(nil, bytes, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0), p != MAP_FAILED else {
                fatalError("Out of memory for \(bytes) bytes of audio")
            }
            base = p.bindMemory(to: Float.self, capacity: bytes / MemoryLayout<Float>.stride)
        }

        deinit { munmap(base, bytes) }
    }

    private var pages: Pages?
    public private(set) var count = 0

    public var startIndex: Int { 0 }
    public var endIndex: Int { count }

    public init() {}
    public init(arrayLiteral elements: Float...) { append(contentsOf: elements) }
    public init(_ samples: some Collection<Float>) { append(contentsOf: samples) }

    public subscript(i: Int) -> Float {
        precondition(i >= 0 && i < count, "Audio index out of range")
        return pages!.base[i]
    }

    public func withUnsafeBufferPointer<R>(_ body: (UnsafeBufferPointer<Float>) throws -> R) rethrows -> R {
        try withExtendedLifetime(pages) { try body(UnsafeBufferPointer(start: pages?.base, count: count)) }
    }

    public func withContiguousStorageIfAvailable<R>(_ body: (UnsafeBufferPointer<Float>) throws -> R) rethrows -> R? {
        try withUnsafeBufferPointer(body)
    }

    public mutating func append(contentsOf samples: some Collection<Float>) {
        let copied: Void? = samples.withContiguousStorageIfAvailable { append($0) }
        if copied == nil { Array(samples).withUnsafeBufferPointer { append($0) } }
    }

    private mutating func append(_ new: UnsafeBufferPointer<Float>) {
        guard let source = new.baseAddress, !new.isEmpty else { return }
        let total = count + new.count
        // `new` may be this same audio: then the caller holds another reference and new pages are used.
        if !isKnownUniquelyReferenced(&pages) || total > pages!.capacity {
            // Doubles, so that adding little by little doesn't copy everything each time.
            let fresh = Pages(capacity: count == 0 ? total : Swift.max(total, count * 2))
            if let pages { fresh.base.update(from: pages.base, count: count) }
            fresh.base.advanced(by: count).update(from: source, count: new.count)
            pages = fresh
        } else {
            pages!.base.advanced(by: count).update(from: source, count: new.count)
        }
        count = total
    }

    public mutating func removeFirst(_ n: Int) {
        precondition(n >= 0 && n <= count, "Can't remove more audio than there is")
        guard n > 0 else { return }
        let left = count - n
        guard left > 0 else { self = Audio(); return }
        // New pages of the right size: the old ones go back to macOS.
        let fresh = Pages(capacity: left)
        fresh.base.update(from: pages!.base.advanced(by: n), count: left)
        pages = fresh
        count = left
    }

    public static func + (a: Audio, b: Audio) -> Audio {
        var sum = a
        sum.append(contentsOf: b)
        return sum
    }

    public static func += (a: inout Audio, b: some Collection<Float>) { a.append(contentsOf: b) }
}
