import Foundation
import XCTest
import GIFCore

final class AIInbetweenTests: XCTestCase {
    private func sampleAnimation() throws -> Animation {
        let urls = try ["frame1.png", "frame2.png", "frame3.png"].map { name in
            try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
        }
        return try ImageCodec.read(urls)
    }

    func testBlankFramePreservesIdentityDurationAndAnchorImages() throws {
        var animation = try sampleAnimation()
        let originals = animation.frames
        let id = animation.insertBlank(after: originals[0].id)
        let blank = animation.frames[1]
        XCTAssertTrue(blank.isBlank)
        XCTAssertEqual(animation.blankCount, 1)
        XCTAssertEqual(blank.milliseconds, originals[0].milliseconds)
        let references = try XCTUnwrap(animation.references(for: id))
        XCTAssertEqual(references.previous, originals[0])
        XCTAssertEqual(references.next, originals[1])
        XCTAssertThrowsError(try ImageCodec.gif(animation))
        XCTAssertThrowsError(try ImageCodec.render(blank, using: animation))
        XCTAssertThrowsError(try animation.fillBlank(id: id, image: Data(), name: "invalid"))
        XCTAssertTrue(animation.frames[1].isBlank)
        try animation.fillBlank(id: id, image: originals[2].png, name: "Filled")
        XCTAssertEqual(animation.frames[1].id, id)
        XCTAssertEqual(animation.frames[1].milliseconds, blank.milliseconds)
        XCTAssertEqual(animation.blankCount, 0)
        XCTAssertEqual(animation.frames.filter { $0.id != id }, originals)
        XCTAssertNoThrow(try ImageCodec.gif(animation))
    }

    func testAdjacentBlankAndBoundaryAreIneligible() throws {
        var animation = try sampleAnimation()
        let id = animation.insertBlank(after: animation.frames[0].id)
        let second = animation.insertBlank(after: id)
        XCTAssertNil(animation.references(for: id))
        XCTAssertNil(animation.references(for: second))
        let end = animation.insertBlank(after: nil)
        XCTAssertNil(animation.references(for: end))
        animation.move(ids: [id, second], before: animation.frames[0].id)
        XCTAssertNil(animation.references(for: id))
    }

    func testBlankMarkerRoundTripsAndOldManifestStillDecodes() throws {
        var animation = try sampleAnimation()
        let legacy = try JSONEncoder().encode(animation)
        XCTAssertEqual(try JSONDecoder().decode(Animation.self, from: legacy), animation)
        XCTAssertFalse(String(decoding: legacy, as: UTF8.self).contains("placeholder"))
        let id = animation.insertBlank(after: animation.frames[0].id)
        let encoded = try JSONEncoder().encode(animation)
        let decoded = try JSONDecoder().decode(Animation.self, from: encoded)
        XCTAssertEqual(decoded.frames[1].id, id)
        XCTAssertTrue(decoded.frames[1].isBlank)
        XCTAssertEqual(decoded.frames[1].png, Data())
        XCTAssertEqual(decoded, animation)
    }

    func testProjectArchivePreservesUnfilledFramesOnDisk() throws {
        var animation = try sampleAnimation()
        let legacy = try ProjectArchive.write(animation)
        XCTAssertEqual(try ProjectArchive.read(legacy), animation)
        let id = animation.insertBlank(after: animation.frames[0].id)
        let archive = try ProjectArchive.write(animation)
        let images = try XCTUnwrap(archive.fileWrappers?["Frames"]?.fileWrappers)
        XCTAssertEqual(images.count, 3)
        XCTAssertNil(images[id.uuidString + ".png"])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gifmaster")
        defer { try? FileManager.default.removeItem(at: url) }
        try archive.write(to: url, options: .atomic, originalContentsURL: nil)
        let reopened = try ProjectArchive.read(FileWrapper(url: url, options: .immediate))
        XCTAssertEqual(reopened, animation)
        XCTAssertNotNil(reopened.references(for: id))
    }

    func testProviderPayloadUsesOnlyOrderedAdjacentImages() throws {
        let a = Data([1, 2, 3])
        let b = Data([4, 5, 6])
        for model in AIImageModel.allCases {
            let request = try AIInbetween.request(model: model, apiKey: "test-key", previous: a, next: b, width: 16, height: 9, instruction: "keep grounded foot")
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
            XCTAssertEqual(body["model"] as? String, model.rawValue)
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertFalse(String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self).contains("test-key"))
            if model.provider == .openAI {
                XCTAssertEqual(request.url?.host, "api.openai.com")
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
                let images = try XCTUnwrap(body["images"] as? [[String: String]])
                XCTAssertEqual(images.map { $0["image_url"] }, ["data:image/png;base64,\(a.base64EncodedString())", "data:image/png;base64,\(b.base64EncodedString())"])
                XCTAssertTrue((body["prompt"] as? String)?.contains("keep grounded foot") == true)
            } else {
                XCTAssertEqual(request.url?.host, "generativelanguage.googleapis.com")
                XCTAssertEqual(request.value(forHTTPHeaderField: "x-goog-api-key"), "test-key")
                XCTAssertEqual(body["store"] as? Bool, false)
                let input = try XCTUnwrap(body["input"] as? [[String: String]])
                XCTAssertEqual(input.count, 3)
                XCTAssertEqual(input[1]["data"], a.base64EncodedString())
                XCTAssertEqual(input[2]["data"], b.base64EncodedString())
                XCTAssertTrue(input[0]["text"]?.contains("keep grounded foot") == true)
                XCTAssertEqual((body["response_format"] as? [String: String])?["aspect_ratio"], "16:9")
            }
        }
        XCTAssertThrowsError(try AIInbetween.request(model: .sunburst, apiKey: " ", previous: a, next: b, width: 1, height: 1))
    }

    func testProviderDecodingIgnoresThoughtImagesAndRejectsMissingResult() throws {
        let source = try sampleAnimation().frames[0].png
        let base64 = source.base64EncodedString()
        let response1 = try JSONSerialization.data(withJSONObject: ["data": [["b64_json": base64]]])
        let response2 = try JSONSerialization.data(withJSONObject: ["steps": [["type": "thought", "content": [["type": "image", "data": "bad"]]], ["type": "model_output", "content": [["type": "text", "text": "done"], ["type": "image", "data": base64]]]]])
        for (response, provider) in [(response1, AIProvider.openAI), (response2, .gemini)] {
            let result = try AIInbetween.decodeImage(response, provider: provider)
            XCTAssertEqual(try ImageCodec.image(result).width, try ImageCodec.image(source).width)
        }
        XCTAssertThrowsError(try AIInbetween.decodeImage(Data("{\"steps\":[]}".utf8), provider: .gemini))
        XCTAssertThrowsError(try AIInbetween.decodeImage(Data("{\"data\":[{\"b64_json\":\"not-an-image\"}]}".utf8), provider: .openAI))
    }

    func testCustomPromptReplacesDefaultForBothProviders() throws {
        let image = Data([1, 2, 3])
        for model in [AIImageModel.sunburst, .banana] {
            for template in ["畫出中間動作，畫布 {width}:{height}。", "   \n"] {
                let request = try AIInbetween.request(model: model, apiKey: "test", previous: image, next: image, width: 16, height: 9, instruction: "左腳不動", promptTemplate: template)
                let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
                let prompt = try XCTUnwrap(model.provider == .openAI ? body["prompt"] as? String : (body["input"] as? [[String: String]])?.first?["text"])
                if template.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    XCTAssertTrue(prompt.contains("Create exactly ONE animation in-between frame"))
                    XCTAssertTrue(prompt.contains("16:9"))
                } else {
                    XCTAssertEqual(prompt, "畫出中間動作，畫布 16:9。\nAdditional motion direction: 左腳不動")
                }
            }
        }
    }

    func testGenerationWithMockServiceReturnsOriginalCanvasSize() async throws {
        var animation = try sampleAnimation()
        let id = animation.insertBlank(after: animation.frames[0].id)
        let references = try XCTUnwrap(animation.references(for: id))
        let output = references.previous.png.base64EncodedString()
        for model in [AIImageModel.sunburst, .banana] {
            let result = try await AIInbetween.generate(model: model, apiKey: "test", references: references, animation: animation, instruction: "", promptTemplate: "Custom midpoint", transport: { request in
                let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
                let prompt = try XCTUnwrap(model.provider == .openAI ? body["prompt"] as? String : (body["input"] as? [[String: String]])?.first?["text"])
                XCTAssertEqual(prompt, "Custom midpoint")
                let payload: [String: Any] = model.provider == .openAI ? ["data": [["b64_json": output]]] : ["steps": [["type": "model_output", "content": [["type": "image", "data": output]]]]]
                let data = try JSONSerialization.data(withJSONObject: payload)
                let response = try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil))
                return (data, response)
            })
            let image = try ImageCodec.image(result)
            XCTAssertEqual(image.width, animation.originalWidth)
            XCTAssertEqual(image.height, animation.originalHeight)
            XCTAssertTrue(animation.frames[1].isBlank)
        }
    }
}
