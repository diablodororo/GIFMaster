import Foundation
import XCTest
import GIFCore

final class AIRedrawTests: XCTestCase {
    private func animation() throws -> Animation {
        let urls = try ["frame1.png", "frame2.png"].map { name in
            try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
        }
        return try ImageCodec.read(urls)
    }

    func testEligibilityAndReplacementPreserveFrameIdentityAndTiming() throws {
        var animation = try animation()
        let originals = animation.frames
        let first = originals[0].id
        let blank = animation.insertBlank(after: first)
        let sketch = animation.insertCanvas(after: blank)
        XCTAssertNil(animation.redrawReferences(for: blank))
        XCTAssertNil(animation.redrawReferences(for: sketch))
        XCTAssertNil(animation.redrawReferences(for: first)?.previous)
        let stroke = DrawingObject(kind: .stroke, points: [DrawingPoint(x: 0.2, y: 0.3), DrawingPoint(x: 0.8, y: 0.6)])
        try animation.setObjects([stroke], for: sketch)
        animation.setDuration(340, ids: [sketch])
        let before = animation
        let references = try XCTUnwrap(animation.redrawReferences(for: sketch))
        XCTAssertEqual(references.source.objects, [stroke])
        XCTAssertNil(references.previous)
        XCTAssertThrowsError(try animation.replaceWithRedraw(id: sketch, image: Data(), name: "invalid"))
        XCTAssertEqual(animation, before)
        XCTAssertThrowsError(try animation.replaceWithRedraw(id: blank, image: originals[0].png, name: "invalid"))
        try animation.replaceWithRedraw(id: sketch, image: originals[1].png, name: "AI redraw")
        XCTAssertEqual(animation.frames.map(\.id), before.frames.map(\.id))
        let frame = try XCTUnwrap(animation.frames.first { $0.id == sketch })
        XCTAssertEqual(frame.milliseconds, 340)
        XCTAssertFalse(frame.isDrawingCanvas)
        XCTAssertFalse(frame.isBlank)
        XCTAssertTrue(frame.objects.isEmpty)
        XCTAssertFalse(frame.png.isEmpty)
        XCTAssertEqual(animation.frames.filter { $0.id != sketch }, before.frames.filter { $0.id != sketch })
        XCTAssertEqual(try ProjectArchive.read(ProjectArchive.write(animation)), animation)
    }

    func testRequestRoutesSourceAndOptionalStyleInOrderForBothProviders() throws {
        let source = Data([1, 2, 3]), style = Data([4, 5, 6])
        for model in AIImageModel.allCases {
            for previous in [nil, style] as [Data?] {
                let request = try AIRedraw.request(model: model, apiKey: "test", source: source, previous: previous, width: 16, height: 9, instruction: "水彩風", promptTemplate: "以 {width}:{height} 重繪")
                let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
                let expected = [source] + (previous.map { [$0] } ?? [])
                let prompt: String
                if model.provider == .openAI {
                    let images = try XCTUnwrap(body["images"] as? [[String: String]])
                    XCTAssertEqual(images.compactMap { $0["image_url"] }, expected.map { "data:image/png;base64,\($0.base64EncodedString())" })
                    prompt = try XCTUnwrap(body["prompt"] as? String)
                } else {
                    let input = try XCTUnwrap(body["input"] as? [[String: String]])
                    XCTAssertEqual(input.dropFirst().compactMap { $0["data"] }, expected.map { $0.base64EncodedString() })
                    prompt = try XCTUnwrap(input.first?["text"])
                }
                XCTAssertTrue(prompt.hasPrefix("以 16:9 重繪\nAdditional art direction: 水彩風"))
                XCTAssertEqual(prompt.contains("ONLY a reference"), previous != nil)
            }
        }
        let fallback = try AIRedraw.request(model: .sunburst, apiKey: "test", source: source, previous: nil, width: 16, height: 9, promptTemplate: " ")
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(fallback.httpBody)) as? [String: Any])
        XCTAssertTrue((payload["prompt"] as? String)?.contains("Redraw exactly ONE") == true)
        XCTAssertThrowsError(try AIRedraw.request(model: .sunburst, apiKey: "", source: source, previous: nil, width: 1, height: 1))
    }

    func testGenerationUsesCompositedSketchAndOptionalPreviousAtCurrentAspect() async throws {
        var animation = try animation()
        animation.resize(width: 64, height: 32)
        let id = animation.insertCanvas(after: animation.frames[0].id)
        let stroke = DrawingObject(kind: .line, points: [DrawingPoint(x: 0.1, y: 0.3), DrawingPoint(x: 0.9, y: 0.6)])
        try animation.setObjects([stroke], for: id)
        let references = try XCTUnwrap(animation.redrawReferences(for: id))
        let previous = try XCTUnwrap(references.previous)
        let canvas = AIRedraw.referenceCanvas(for: animation)
        let source = try ImageCodec.png(ImageCodec.render(references.source, using: canvas))
        let style = try ImageCodec.png(ImageCodec.render(previous, using: canvas))
        let before = animation
        for model in [AIImageModel.sunburst, .banana] {
            for includePrevious in [false, true] {
                let output = try await AIRedraw.generate(model: model, apiKey: "test", references: references, animation: animation, usePrevious: includePrevious, instruction: "Watercolor", transport: { request in
                    let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
                    let expected = (includePrevious ? [source, style] : [source]).map { $0.base64EncodedString() }
                    if model.provider == .openAI {
                        let inputs = try XCTUnwrap(body["images"] as? [[String: String]])
                        XCTAssertEqual(inputs.compactMap { $0["image_url"] }, expected.map { "data:image/png;base64,\($0)" })
                    } else {
                        let inputs = try XCTUnwrap(body["input"] as? [[String: String]])
                        XCTAssertEqual(inputs.dropFirst().compactMap { $0["data"] }, expected)
                    }
                    let encoded = source.base64EncodedString()
                    let payload: [String: Any] = model.provider == .openAI ? ["data": [["b64_json": encoded]]] : ["steps": [["type": "model_output", "content": [["type": "image", "data": encoded]]]]]
                    let data = try JSONSerialization.data(withJSONObject: payload)
                    let response = try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil))
                    return (data, response)
                })
                let image = try ImageCodec.image(output)
                XCTAssertEqual(image.width, 64)
                XCTAssertEqual(image.height, 32)
                XCTAssertEqual(animation, before)
            }
        }
    }
}
