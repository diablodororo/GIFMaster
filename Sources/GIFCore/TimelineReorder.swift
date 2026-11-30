import Foundation

public struct TimelineReorder: Equatable, Sendable {
    public let moving: [UUID]
    public let remaining: [UUID]
    public private(set) var insertion: Int

    public init?(order: [UUID], selected: Set<UUID>, source: UUID) {
        guard order.contains(source) else { return nil }
        let ids = selected.contains(source) ? selected : [source]
        moving = order.filter { ids.contains($0) }
        remaining = order.filter { !ids.contains($0) }
        insertion = order.prefix(while: { $0 != source }).filter { !ids.contains($0) }.count
    }

    public var previewOrder: [UUID] {
        Array(remaining.prefix(insertion)) + moving + Array(remaining.dropFirst(insertion))
    }

    public var target: UUID? {
        remaining.indices.contains(insertion) ? remaining[insertion] : nil
    }

    public mutating func hover(slot: Int, afterMidpoint: Bool) {
        let total = remaining.count + moving.count
        guard slot >= 0 else { insertion = 0; return }
        guard slot < total else { insertion = remaining.count; return }
        guard !(insertion..<(insertion + moving.count)).contains(slot) else { return }
        let remainingIndex = slot < insertion ? slot : slot - moving.count
        insertion = min(remaining.count, max(0, remainingIndex + (afterMidpoint ? 1 : 0)))
    }
}
