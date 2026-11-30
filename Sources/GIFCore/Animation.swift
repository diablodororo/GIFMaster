import Foundation
import CoreGraphics

public enum TimingMode: String, Codable, CaseIterable, Sendable {
    case individual, fixed
}

public enum FitMode: String, Codable, CaseIterable, Sendable {
    case contain, cover, stretch
}

public enum Resampling: String, Codable, CaseIterable, Sendable {
    case smooth, pixel
}

public struct RGBA: Codable, Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public var color: CGColor {
        CGColor(red: red, green: green, blue: blue, alpha: alpha)
    }
}

public struct Frame: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var png: Data
    public var name: String
    public var milliseconds: Int

    public init(id: UUID = UUID(), png: Data, name: String, milliseconds: Int = 100) {
        self.id = id
        self.png = png
        self.name = name
        self.milliseconds = milliseconds
    }
}

public struct Animation: Codable, Equatable, Sendable {
    public var frames: [Frame] = []
    public var originalWidth = 512
    public var originalHeight = 512
    public var width = 512
    public var height = 512
    public var timing: TimingMode = .individual
    public var fps: Double = 10
    public var plays = 0
    public var fit: FitMode = .contain
    public var resampling: Resampling = .smooth
    public var background: RGBA? = nil

    public init() {}

    public static let maximumDimension = 8192

    public func delay(for frame: Frame) -> Int {
        let ms = timing == .fixed ? 1000 / min(100, max(0.002, fps)) : Double(frame.milliseconds)
        return min(655350, max(10, Int((ms / 10).rounded()) * 10))
    }

    public var duration: Double {
        frames.reduce(0) { $0 + Double(delay(for: $1)) } / 1000
    }

    public mutating func move(ids: Set<UUID>, before target: UUID?) {
        guard target.map({ !ids.contains($0) }) ?? true else { return }
        let moving = frames.filter { ids.contains($0.id) }
        frames.removeAll { ids.contains($0.id) }
        let index = target.flatMap { id in frames.firstIndex { $0.id == id } } ?? frames.count
        frames.insert(contentsOf: moving, at: index)
    }

    public mutating func duplicate(ids: Set<UUID>) -> Set<UUID> {
        var newIDs = Set<UUID>()
        frames = frames.flatMap { frame in
            guard ids.contains(frame.id) else { return [frame] }
            var copy = frame
            copy.id = UUID()
            newIDs.insert(copy.id)
            return [frame, copy]
        }
        return newIDs
    }

    public mutating func reverse(ids: Set<UUID>) {
        let indices = frames.indices.filter { ids.contains(frames[$0].id) }
        let positions = indices.isEmpty ? Array(frames.indices) : indices
        let reordered = positions.map { frames[$0] }.reversed()
        for (position, frame) in zip(positions, reordered) { frames[position] = frame }
    }

    public mutating func setDuration(_ ms: Int, ids: Set<UUID>) {
        timing = .individual
        for index in frames.indices where ids.contains(frames[index].id) {
            frames[index].milliseconds = min(655350, max(10, ms))
        }
    }

    public mutating func resize(width: Int, height: Int) {
        self.width = min(Self.maximumDimension, max(1, width))
        self.height = min(Self.maximumDimension, max(1, height))
    }
}
