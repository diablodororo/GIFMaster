import XCTest
import GIFCore
import CoreGraphics
import ImageIO

final class GIFCoreTests: XCTestCase {
    func fixture(_ name: String) throws -> URL {
        try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
    }

    func pixels(_ image: CGImage) throws -> [UInt8] {
        let context = try XCTUnwrap(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let pointer = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        return Array(UnsafeBufferPointer(start: pointer, count: image.width * image.height * 4))
    }

    func testPartialGIFComposition() throws {
        let animation = try ImageCodec.read([fixture("partial.gif")])
        XCTAssertEqual(animation.frames.count, 3)
        XCTAssertEqual(animation.width, 8)
        XCTAssertEqual(animation.height, 6)
        XCTAssertEqual(animation.frames.map(\.milliseconds), [100, 230, 70])
        XCTAssertEqual(animation.plays, 3)
        for (index, frame) in animation.frames.enumerated() {
            let expected = try ImageCodec.image(Data(contentsOf: fixture("frame\(index + 1).png")))
            let actual = try ImageCodec.image(frame.png)
            XCTAssertEqual(actual.width, expected.width, "frame \(index + 1)")
            XCTAssertEqual(actual.height, expected.height, "frame \(index + 1)")
            XCTAssertEqual(try pixels(actual), try pixels(expected), "frame \(index + 1)")
        }
    }

    func testReorderTimingAndRoundTrip() throws {
        var animation = try ImageCodec.read([fixture("frame3.png"), fixture("frame1.png"), fixture("frame2.png")])
        XCTAssertEqual(animation.frames.map(\.name), ["frame1", "frame2", "frame3"])
        let first = animation.frames[0].id
        animation.move(ids: [first], before: nil)
        XCTAssertEqual(animation.frames.map(\.name), ["frame2", "frame3", "frame1"])
        animation.timing = .fixed
        animation.fps = 12
        XCTAssertEqual(animation.delay(for: animation.frames[0]), 80)
        animation.resampling = .pixel
        animation.resize(width: 16, height: 12)
        for plays in [0, 1, 3] {
            animation.plays = plays
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gif")
            defer { try? FileManager.default.removeItem(at: url) }
            try ImageCodec.gif(animation).write(to: url)
            let imported = try ImageCodec.read([url])
            XCTAssertEqual(imported.plays, plays)
            XCTAssertEqual(imported.frames.count, 3)
            XCTAssertEqual(imported.width, 16)
            XCTAssertEqual(imported.height, 12)
            XCTAssertEqual(imported.frames.map(\.milliseconds), [80, 80, 80])
            for (original, actual) in zip(animation.frames, imported.frames) {
                XCTAssertEqual(try pixels(ImageCodec.render(original, using: animation)), try pixels(ImageCodec.image(actual.png)))
            }
        }
    }

    func testMultiFrameMovePreservesOrder() throws {
        var animation = try ImageCodec.read([fixture("partial.gif")])
        let first = animation.frames[0]
        let second = animation.frames[1]
        let third = animation.frames[2]
        animation.move(ids: [first.id, second.id], before: nil)
        XCTAssertEqual(animation.frames.map(\.id), [third.id, first.id, second.id])
        animation.move(ids: [third.id], before: second.id)
        XCTAssertEqual(animation.frames.map(\.id), [first.id, third.id, second.id])
        animation.move(ids: [first.id, second.id], before: second.id)
        XCTAssertEqual(animation.frames.map(\.id), [first.id, third.id, second.id])
    }

    func testDragPreviewShiftsWithoutMutatingDocument() throws {
        let ids = (0..<5).map { _ in UUID() }
        var animation = Animation()
        animation.frames = ids.enumerated().map { Frame(id: $0.element, png: Data(), name: String($0.offset)) }
        var drag = try XCTUnwrap(TimelineReorder(order: ids, selected: [ids[1]], source: ids[1]))
        XCTAssertEqual(drag.previewOrder, ids)
        drag.hover(slot: 2, afterMidpoint: false)
        XCTAssertEqual(drag.previewOrder, ids)
        drag.hover(slot: 2, afterMidpoint: true)
        XCTAssertEqual(drag.previewOrder, [ids[0], ids[2], ids[1], ids[3], ids[4]])
        drag.hover(slot: 2, afterMidpoint: false)
        XCTAssertEqual(drag.previewOrder, [ids[0], ids[2], ids[1], ids[3], ids[4]])
        XCTAssertEqual(animation.frames.map(\.id), ids)
        drag.hover(slot: 4, afterMidpoint: true)
        XCTAssertEqual(drag.previewOrder, [ids[0], ids[2], ids[3], ids[4], ids[1]])
        animation.move(ids: Set(drag.moving), before: drag.target)
        XCTAssertEqual(animation.frames.map(\.id), drag.previewOrder)
    }

    func testDragMultipleFramesBackToBeginning() throws {
        let ids = (0..<6).map { _ in UUID() }
        var drag = try XCTUnwrap(TimelineReorder(order: ids, selected: [ids[2], ids[4]], source: ids[2]))
        XCTAssertEqual(drag.previewOrder, [ids[0], ids[1], ids[2], ids[4], ids[3], ids[5]])
        drag.hover(slot: 0, afterMidpoint: false)
        XCTAssertEqual(drag.previewOrder, [ids[2], ids[4], ids[0], ids[1], ids[3], ids[5]])
        XCTAssertEqual(drag.target, ids[0])
        drag.hover(slot: 7, afterMidpoint: true)
        XCTAssertEqual(drag.previewOrder, [ids[0], ids[1], ids[3], ids[5], ids[2], ids[4]])
        XCTAssertNil(drag.target)
    }

    func testPixelResizeKeepsTransparency() throws {
        var animation = try ImageCodec.read([fixture("frame1.png")])
        animation.resize(width: 16, height: 12)
        animation.resampling = .pixel
        let rendered = try ImageCodec.render(animation.frames[0], using: animation)
        let rgba = try pixels(rendered)
        XCTAssertEqual(rendered.width, 16)
        XCTAssertEqual(rendered.height, 12)
        let alphas = stride(from: 3, to: rgba.count, by: 4).map { rgba[$0] }
        XCTAssertEqual(alphas.filter { $0 == 255 }.count, 16)
        XCTAssertEqual(alphas.filter { $0 == 0 }.count, 176)
        animation.background = RGBA(red: 1, green: 1, blue: 1)
        let opaque = try pixels(ImageCodec.render(animation.frames[0], using: animation))
        XCTAssertTrue(stride(from: 3, to: opaque.count, by: 4).allSatisfy { opaque[$0] == 255 })
    }

    func testUnreadableFileAndEmptyExportFail() throws {
        XCTAssertThrowsError(try ImageCodec.read([URL(fileURLWithPath: "/invalid.gif")]))
        XCTAssertThrowsError(try ImageCodec.gif(Animation()))
    }

    func testEditing() throws {
        var animation = try ImageCodec.read([fixture("partial.gif")])
        let ids = Set([animation.frames[0].id, animation.frames[2].id])
        animation.reverse(ids: ids)
        XCTAssertEqual(animation.frames.map(\.milliseconds), [70, 230, 100])
        let copies = animation.duplicate(ids: ids)
        XCTAssertEqual(copies.count, 2)
        XCTAssertEqual(animation.frames.count, 5)
        animation.setDuration(124, ids: copies)
        XCTAssertEqual(animation.frames.filter { copies.contains($0.id) }.map { animation.delay(for: $0) }, [120, 120])
        let decoded = try JSONDecoder().decode(Animation.self, from: JSONEncoder().encode(animation))
        XCTAssertEqual(decoded, animation)
    }
}
