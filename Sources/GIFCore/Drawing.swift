import Foundation
import CoreGraphics
import CoreText

public struct DrawingPoint: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public func position(in size: CGSize) -> CGPoint {
        CGPoint(x: x * size.width, y: y * size.height)
    }
}

public enum DrawingKind: String, Codable, Sendable {
    case stroke, line, text
}

public struct DrawingStyle: Codable, Equatable, Sendable {
    public var color = RGBA(red: 0.05, green: 0.05, blue: 0.05)
    public var lineWidth: Double = 4
    public var opacity: Double = 1
    public var fontName = "Helvetica"
    public var fontSize: Double = 32
    public var bold = false

    public init() {}
}

public struct DrawingObject: Identifiable, Codable, Equatable, Sendable {
    public var id = UUID()
    public var kind: DrawingKind
    public var points: [DrawingPoint]
    public var text: String
    public var style: DrawingStyle

    public init(kind: DrawingKind, points: [DrawingPoint], text: String = "", style: DrawingStyle = DrawingStyle()) {
        self.kind = kind
        self.points = points
        self.text = text
        self.style = style
    }

    public mutating func move(dx: Double, dy: Double) {
        points = points.map { DrawingPoint(x: $0.x + dx, y: $0.y + dy) }
    }

    public var isValid: Bool {
        !points.isEmpty && points.allSatisfy { $0.x.isFinite && $0.y.isFinite && abs($0.x) <= 10_000 && abs($0.y) <= 10_000 } &&
        (kind != .line || points.count == 2) &&
        (kind != .text || (points.count == 1 && !text.isEmpty)) &&
        style.lineWidth.isFinite && (0.1...8192).contains(style.lineWidth) &&
        style.fontSize.isFinite && (1...8192).contains(style.fontSize) &&
        [style.opacity, style.color.red, style.color.green, style.color.blue, style.color.alpha].allSatisfy { $0.isFinite && (0...1).contains($0) }
    }
}

public enum DrawingRenderer {
    public static func scale(size: CGSize, animation: Animation) -> CGFloat {
        min(size.width / CGFloat(max(1, animation.originalWidth)), size.height / CGFloat(max(1, animation.originalHeight)))
    }

    public static func snappedEndpoint(from: DrawingPoint, to: DrawingPoint, size: CGSize) -> DrawingPoint {
        let a = from.position(in: size), b = to.position(in: size)
        let angle = (atan2(b.y - a.y, b.x - a.x) / (.pi / 4)).rounded() * (.pi / 4)
        let distance = hypot(b.x - a.x, b.y - a.y)
        return DrawingPoint(x: (a.x + cos(angle) * distance) / max(1, size.width), y: (a.y + sin(angle) * distance) / max(1, size.height))
    }

    private static func lines(_ object: DrawingObject, scale: CGFloat) -> [(CTLine, CGFloat, CGFloat, CGFloat)] {
        var font = CTFontCreateWithName(object.style.fontName as CFString, max(1, object.style.fontSize * scale), nil)
        if object.style.bold, let bold = CTFontCreateCopyWithSymbolicTraits(font, 0, nil, .boldTrait, .boldTrait) { font = bold }
        let color = object.style.color.color.copy(alpha: object.style.color.alpha * object.style.opacity) ?? object.style.color.color
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
        ]
        return object.text.components(separatedBy: .newlines).map { text in
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
            var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
            let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
            ascent = max(ascent, CTFontGetAscent(font))
            descent = max(descent, CTFontGetDescent(font))
            return (line, width, ascent, ascent + descent + max(leading, CTFontGetLeading(font)))
        }
    }

    public static func bounds(of object: DrawingObject, size: CGSize, animation: Animation) -> CGRect {
        guard let first = object.points.first else { return .null }
        let factor = scale(size: size, animation: animation)
        if object.kind == .text {
            let metrics = lines(object, scale: factor)
            return CGRect(origin: first.position(in: size), size: CGSize(width: max(1, metrics.map { $0.1 }.max() ?? 1), height: max(1, metrics.reduce(0) { $0 + $1.3 })))
        }
        let points = object.points.map { $0.position(in: size) }
        let xs = points.map(\.x), ys = points.map(\.y)
        let radius = object.style.lineWidth * factor / 2
        return CGRect(x: (xs.min() ?? 0) - radius, y: (ys.min() ?? 0) - radius, width: (xs.max() ?? 0) - (xs.min() ?? 0) + radius * 2, height: (ys.max() ?? 0) - (ys.min() ?? 0) + radius * 2)
    }

    public static func hit(_ object: DrawingObject, at position: CGPoint, size: CGSize, animation: Animation, tolerance: CGFloat = 5) -> Bool {
        guard bounds(of: object, size: size, animation: animation).insetBy(dx: -tolerance, dy: -tolerance).contains(position) else { return false }
        if object.kind == .text { return true }
        let points = object.points.map { $0.position(in: size) }
        guard let first = points.first else { return false }
        let radius = object.style.lineWidth * scale(size: size, animation: animation) / 2 + tolerance
        if hypot(first.x - position.x, first.y - position.y) <= radius { return true }
        return zip(points, points.dropFirst()).contains { a, b in
            let dx = b.x - a.x, dy = b.y - a.y
            let length = dx * dx + dy * dy
            let t = length > 0 ? min(1, max(0, ((position.x - a.x) * dx + (position.y - a.y) * dy) / length)) : 0
            return hypot(position.x - a.x - t * dx, position.y - a.y - t * dy) <= radius
        }
    }

    public static func draw(_ objects: [DrawingObject], in context: CGContext, size: CGSize, animation: Animation) {
        let factor = scale(size: size, animation: animation)
        context.saveGState()
        context.clip(to: CGRect(origin: .zero, size: size))
        for object in objects where object.isValid {
            guard let first = object.points.first else { continue }
            let p = first.position(in: size)
            if object.kind == .text {
                var y = size.height - p.y
                context.textMatrix = .identity
                for (line, _, ascent, height) in lines(object, scale: factor) {
                    context.textPosition = CGPoint(x: p.x, y: y - ascent)
                    CTLineDraw(line, context)
                    y -= height
                }
            } else {
                let color = object.style.color.color.copy(alpha: object.style.color.alpha * object.style.opacity) ?? object.style.color.color
                let width = object.style.lineWidth * factor
                context.setStrokeColor(color)
                context.setFillColor(color)
                context.setLineWidth(width)
                context.setLineCap(.round)
                context.setLineJoin(.round)
                if object.points.count == 1 || object.points.allSatisfy({ $0 == first }) {
                    context.fillEllipse(in: CGRect(x: p.x - width / 2, y: size.height - p.y - width / 2, width: width, height: width))
                } else {
                    context.beginPath()
                    context.move(to: CGPoint(x: p.x, y: size.height - p.y))
                    for point in object.points.dropFirst() {
                        let q = point.position(in: size)
                        context.addLine(to: CGPoint(x: q.x, y: size.height - q.y))
                    }
                    context.strokePath()
                }
            }
        }
        context.restoreGState()
    }
}
