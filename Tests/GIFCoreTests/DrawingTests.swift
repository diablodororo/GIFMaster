import XCTest
import GIFCore
import CoreGraphics
import ImageIO

final class DrawingTests: XCTestCase {
    private func canvas() -> Animation {
        var animation = Animation()
        animation.originalWidth = 100
        animation.originalHeight = 80
        animation.resize(width: 100, height: 80)
        return animation
    }

    private func point(_ x: Double, _ y: Double) -> DrawingPoint {
        DrawingPoint(x: x, y: y)
    }

    private func line() -> DrawingObject {
        var style = DrawingStyle()
        style.color = RGBA(red: 1, green: 0, blue: 0)
        style.lineWidth = 4
        return DrawingObject(kind: .line, points: [point(0.2, 0.25), point(0.8, 0.25)], style: style)
    }

    private func pixels(_ image: CGImage) throws -> [UInt8] {
        let context = try XCTUnwrap(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.clear(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let ptr = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        return Array(UnsafeBufferPointer(start: ptr, count: image.width * image.height * 4))
    }

    private func rgba(_ data: [UInt8], width: Int, x: Int, y: Int) -> [UInt8] {
        let i = (y * width + x) * 4
        return Array(data[i..<i+4])
    }

    func testCanvasAndPlaceholderHaveDifferentExportSemantics() throws {
        var animation = canvas()
        let first = animation.insertCanvas(after: nil)
        try animation.setObjects([line()], for: first)
        let blank = animation.insertBlank(after: first)
        XCTAssertEqual(animation.blankCount, 1)
        XCTAssertThrowsError(try ImageCodec.gif(animation))
        let before = animation.frames[1]
        try animation.fillBlankWithCanvas(id: blank)
        XCTAssertEqual(animation.frames[1].id, before.id)
        XCTAssertEqual(animation.frames[1].milliseconds, before.milliseconds)
        XCTAssertFalse(animation.frames[1].isBlank)
        XCTAssertTrue(animation.frames[1].isDrawingCanvas)
        XCTAssertEqual(animation.blankCount, 0)
        let empty = try pixels(ImageCodec.render(animation.frames[1], using: animation))
        XCTAssertTrue(empty.allSatisfy { $0 == 0 })
        let gif = try ImageCodec.gif(animation)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(gif as CFData, nil))
        XCTAssertEqual(CGImageSourceGetCount(source), 2)
        let trailing = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 1, nil))
        XCTAssertTrue(try pixels(trailing).allSatisfy { $0 == 0 }, "Empty frame must not inherit previous drawing")
    }

    func testCompositionTopLeftCoordinatesScaleAndText() throws {
        var animation = canvas()
        let id = animation.insertCanvas(after: nil)
        var style = DrawingStyle()
        style.fontSize = 16
        style.color = RGBA(red: 0, green: 0, blue: 1)
        let text = DrawingObject(kind: .text, points: [point(0.1, 0.45)], text: "中文\nHi", style: style)
        try animation.setObjects([line(), text], for: id)
        let frame = animation.frames[0]
        let image = try ImageCodec.render(frame, using: animation)
        let data = try pixels(image)
        XCTAssertEqual(rgba(data, width: 100, x: 50, y: 20), [255, 0, 0, 255])
        XCTAssertEqual(rgba(data, width: 100, x: 50, y: 60), [0, 0, 0, 0])
        let blue = stride(from: 0, to: data.count, by: 4).filter { data[$0+2] > 0 }
        XCTAssertGreaterThan(blue.count, 20)
        XCTAssertTrue(blue.allSatisfy { $0 / 4 / 100 >= 36 })
        animation.resize(width: 200, height: 160)
        let resized = try pixels(ImageCodec.render(frame, using: animation))
        XCTAssertEqual(rgba(resized, width: 200, x: 100, y: 40), [255, 0, 0, 255])
        let png = try ImageCodec.image(ImageCodec.pngData(frame, using: animation, original: true))
        XCTAssertEqual(png.width, 100)
        XCTAssertEqual(png.height, 80)
        XCTAssertEqual(try pixels(png), data)
        XCTAssertTrue(DrawingRenderer.hit(text, at: CGPoint(x: 12, y: 40), size: CGSize(width: 100, height: 80), animation: animation))
    }

    func testNonDestructiveCompositionAndArchive() throws {
        var animation = canvas()
        let url = try XCTUnwrap(Bundle.module.url(forResource: "frame1.png", withExtension: nil, subdirectory: "Fixtures"))
        let original = try Data(contentsOf: url)
        let frame = Frame(png: original, name: "base")
        animation.frames = [frame]
        let first = line()
        try animation.setObjects([first], for: frame.id)
        XCTAssertEqual(animation.frames[0].png, original)
        XCTAssertNotEqual(try ImageCodec.pngData(animation.frames[0], using: animation, original: true), original)
        let copyID = try XCTUnwrap(animation.duplicate(ids: [frame.id]).first)
        var moved = first
        moved.move(dx: 0.1, dy: 0.2)
        try animation.setObjects([moved], for: copyID)
        let blank = animation.insertBlank(after: copyID)
        let drawing = animation.insertCanvas(after: blank)
        try animation.setObjects([first], for: drawing)
        let archive = try ProjectArchive.write(animation)
        let loaded = try ProjectArchive.read(archive)
        XCTAssertEqual(loaded, animation)
        XCTAssertEqual(loaded.frames[0].objects, [first])
        XCTAssertEqual(loaded.frames[1].objects, [moved])
        animation.move(ids: [drawing], before: frame.id)
        XCTAssertEqual(animation.frames[0].objects, [first])
        try animation.setObjects([], for: frame.id)
        let cleared = try XCTUnwrap(animation.frames.first { $0.id == frame.id })
        XCTAssertEqual(try ImageCodec.pngData(cleared, using: animation, original: true), original)
        XCTAssertEqual(cleared, frame)
    }

    func testDrawingGeometryAndValidation() throws {
        let animation = canvas()
        let size = CGSize(width: 100, height: 80)
        let object = line()
        XCTAssertTrue(DrawingRenderer.hit(object, at: CGPoint(x: 50, y: 20), size: size, animation: animation))
        XCTAssertFalse(DrawingRenderer.hit(object, at: CGPoint(x: 50, y: 55), size: size, animation: animation))
        let end = DrawingRenderer.snappedEndpoint(from: point(0.2, 0.2), to: point(0.7, 0.25), size: size)
        XCTAssertEqual(end.y, 0.2, accuracy: 0.0001)
        var malformed = object
        malformed.points = []
        var model = animation
        let id = model.insertCanvas(after: nil)
        XCTAssertThrowsError(try model.setObjects([malformed], for: id))
        XCTAssertThrowsError(try model.setObjects([object, object], for: id))
        XCTAssertTrue(model.frames[0].objects.isEmpty)
    }

    func testAIReferencesContainDrawnContent() async throws {
        var animation = canvas()
        let preceding = animation.insertCanvas(after: nil)
        try animation.setObjects([line()], for: preceding)
        let blank = animation.insertBlank(after: preceding)
        _ = animation.insertCanvas(after: blank)
        let references = try XCTUnwrap(animation.references(for: blank))
        let expected = try ImageCodec.png(ImageCodec.render(references.previous, using: AIInbetween.referenceCanvas(for: animation)))
        let result = try await AIInbetween.generate(model: .sunburst, apiKey: "test", references: references, animation: animation, instruction: "", transport: { request in
            let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
            let images = try XCTUnwrap(payload["images"] as? [[String: String]])
            XCTAssertEqual(images.first?["image_url"], "data:image/png;base64,\(expected.base64EncodedString())")
            let data = try JSONSerialization.data(withJSONObject: ["data": [["b64_json": expected.base64EncodedString()]]])
            let response = try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil))
            return (data, response)
        })
        XCTAssertEqual(try pixels(ImageCodec.image(result)), try pixels(ImageCodec.image(expected)))
    }
}
