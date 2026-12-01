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
        CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(), components: [red, green, blue, alpha]) ?? CGColor(red: red, green: green, blue: blue, alpha: alpha)
    }
}

public struct Frame: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var png: Data
    public var name: String
    public var milliseconds: Int
    public var placeholder: Bool?
    public var drawingCanvas: Bool?
    public var drawingObjects: [DrawingObject]?

    public var objects: [DrawingObject] { drawingObjects ?? [] }
    public var isDrawingCanvas: Bool { drawingCanvas == true }
    public var hasDrawingContent: Bool { isDrawingCanvas || !objects.isEmpty }

    public var isBlank: Bool { placeholder == true }
    public var canRedraw: Bool { !isBlank && (!png.isEmpty || !objects.isEmpty) }

    public init(id: UUID = UUID(), png: Data, name: String, milliseconds: Int = 100, placeholder: Bool? = nil, drawingCanvas: Bool? = nil, drawingObjects: [DrawingObject]? = nil) {
        self.id = id
        self.png = png
        self.name = name
        self.milliseconds = milliseconds
        self.placeholder = placeholder
        self.drawingCanvas = drawingCanvas
        self.drawingObjects = drawingObjects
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

    public var blankCount: Int { frames.filter(\.isBlank).count }

    @discardableResult
    public mutating func insertBlank(after id: UUID?) -> UUID {
        let index = id.flatMap { id in frames.firstIndex { $0.id == id } }.map { $0 + 1 } ?? frames.count
        let duration = index > 0 ? frames[index - 1].milliseconds : 100
        let frame = Frame(png: Data(), name: L10n.text("空白幀"), milliseconds: duration, placeholder: true)
        frames.insert(frame, at: index)
        return frame.id
    }

    @discardableResult
    public mutating func insertCanvas(after id: UUID?) -> UUID {
        let index = id.flatMap { id in frames.firstIndex { $0.id == id } }.map { $0 + 1 } ?? frames.count
        let duration = index > 0 ? frames[index - 1].milliseconds : 100
        let frame = Frame(png: Data(), name: L10n.text("繪圖幀"), milliseconds: duration, drawingCanvas: true)
        frames.insert(frame, at: index)
        return frame.id
    }

    public mutating func fillBlankWithCanvas(id: UUID) throws {
        guard let index = frames.firstIndex(where: { $0.id == id && $0.isBlank }) else { throw CodecError.invalidProject }
        frames[index].placeholder = nil
        frames[index].drawingCanvas = true
        frames[index].name = L10n.text("繪圖幀")
    }

    public mutating func setObjects(_ objects: [DrawingObject], for id: UUID) throws {
        guard let index = frames.firstIndex(where: { $0.id == id && !$0.isBlank }),
              objects.allSatisfy(\.isValid), Set(objects.map(\.id)).count == objects.count else { throw CodecError.invalidProject }
        frames[index].drawingObjects = objects.isEmpty ? nil : objects
    }

    public func redrawReferences(for id: UUID) -> RedrawReferences? {
        guard let index = frames.firstIndex(where: { $0.id == id && $0.canRedraw }) else { return nil }
        let previous = index > 0 && frames[index - 1].canRedraw ? frames[index - 1] : nil
        return RedrawReferences(source: frames[index], previous: previous)
    }

    public mutating func replaceWithRedraw(id: UUID, image: Data, name: String) throws {
        guard let index = frames.firstIndex(where: { $0.id == id && $0.canRedraw }) else { throw CodecError.invalidProject }
        let decoded = try ImageCodec.image(image)
        guard (1...Self.maximumDimension).contains(decoded.width), (1...Self.maximumDimension).contains(decoded.height) else { throw CodecError.invalidCanvas }
        let png = try ImageCodec.png(decoded)
        frames[index].png = png
        frames[index].name = name
        frames[index].drawingCanvas = nil
        frames[index].drawingObjects = nil
    }

    public func references(for id: UUID) -> InbetweenReferences? {
        guard let index = frames.firstIndex(where: { $0.id == id && $0.isBlank }),
              index > 0, index + 1 < frames.count,
              !frames[index - 1].isBlank, !frames[index + 1].isBlank else { return nil }
        return InbetweenReferences(previous: frames[index - 1], next: frames[index + 1])
    }

    public mutating func fillBlank(id: UUID, image: Data, name: String) throws {
        guard let index = frames.firstIndex(where: { $0.id == id && $0.isBlank }) else { throw CodecError.invalidProject }
        let decoded = try ImageCodec.image(image)
        guard (1...Self.maximumDimension).contains(decoded.width), (1...Self.maximumDimension).contains(decoded.height) else { throw CodecError.invalidCanvas }
        frames[index].png = try ImageCodec.png(decoded)
        frames[index].name = name
        frames[index].placeholder = nil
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

public struct InbetweenReferences: Equatable, Sendable {
    public let previous: Frame
    public let next: Frame
}
