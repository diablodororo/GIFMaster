import Foundation
import XCTest
import GIFCore

private actor BatchRecorder {
    private(set) var updates: [AIBatchUpdate] = []
    private(set) var requests: [URLRequest] = []
    let image: Data
    let statuses: [Int]

    init(image: Data, statuses: [Int] = []) {
        self.image = image
        self.statuses = statuses
    }

    func update(_ update: AIBatchUpdate) { updates.append(update) }

    func respond(_ request: URLRequest) throws -> (Data, URLResponse) {
        let index = requests.count
        requests.append(request)
        let status = statuses.indices.contains(index) ? statuses[index] : 200
        let data = try JSONSerialization.data(withJSONObject: ["data": [["b64_json": image.base64EncodedString()]]])
        let response = try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: status, httpVersion: nil, headerFields: nil))
        return (data, response)
    }

    func successes() -> [UUID: Data] {
        var results: [UUID: Data] = [:]
        for update in updates {
            if case .completed(let id, let data) = update { results[id] = data }
        }
        return results
    }
}

final class AIBatchTests: XCTestCase {
    private func animation() throws -> Animation {
        let urls = try ["frame1.png", "frame2.png", "frame3.png"].map { name in
            try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
        }
        return try ImageCodec.read(urls)
    }

    private func options(usePrevious: Bool = true) -> AIBatchOptions {
        AIBatchOptions(model: .sunburst, instruction: "watercolor", promptTemplate: AIRedraw.defaultPromptTemplate, usePrevious: usePrevious)
    }

    func testOrderedEligiblePlansAndAtomicAdoption() throws {
        var animation = try animation()
        let originals = animation.frames
        let blankA = animation.insertBlank(after: originals[0].id)
        let blankB = animation.insertBlank(after: originals[1].id)
        let empty = animation.insertCanvas(after: nil)
        let blankEnd = animation.insertBlank(after: nil)
        let redraw = AIBatchPlan(animation: animation, mode: .redraw, selection: [originals[2].id, blankA, originals[0].id, empty])
        XCTAssertEqual(redraw.ids, [originals[0].id, originals[2].id])
        XCTAssertEqual(redraw.skippedCount, 2)
        let fill = AIBatchPlan(animation: animation, mode: .inbetween)
        XCTAssertEqual(fill.ids, [blankA, blankB])
        XCTAssertEqual(fill.skippedCount, animation.frames.count - 2)
        let adopted = try fill.applying([blankA: originals[1].png, blankB: originals[2].png], to: animation, model: .sunburst)
        XCTAssertEqual(adopted.frames.map(\.id), animation.frames.map(\.id))
        XCTAssertEqual(adopted.frames.map(\.milliseconds), animation.frames.map(\.milliseconds))
        XCTAssertEqual(adopted.blankCount, 1)
        XCTAssertEqual(adopted.frames.filter { ![blankA, blankB].contains($0.id) }, animation.frames.filter { ![blankA, blankB].contains($0.id) })
        XCTAssertThrowsError(try fill.applying([blankA: originals[1].png, blankB: Data()], to: animation, model: .sunburst))
        XCTAssertThrowsError(try fill.applying([blankEnd: originals[1].png], to: animation, model: .sunburst))
        var changed = animation
        changed.resize(width: 100, height: 100)
        XCTAssertThrowsError(try fill.applying([blankA: originals[1].png], to: changed, model: .sunburst))
        XCTAssertTrue(animation.frames.first { $0.id == blankA }?.isBlank == true)
    }

    func testSequentialRedrawUsesPriorGeneratedCandidateButOriginalCurrentPose() async throws {
        let animation = try animation()
        let plan = AIBatchPlan(animation: animation, mode: .redraw)
        let recorder = BatchRecorder(image: animation.frames[2].png)
        await AIBatch.run(plan: plan, options: options(), apiKey: "mock", transport: { try await recorder.respond($0) }, update: { await recorder.update($0) })
        let requests = await recorder.requests
        let successes = await recorder.successes()
        XCTAssertEqual(requests.count, 3)
        XCTAssertEqual(successes.count, 3)
        let canvas = AIRedraw.referenceCanvas(for: animation)
        let current = try ImageCodec.png(ImageCodec.render(animation.frames[1], using: canvas))
        let priorCandidate = try XCTUnwrap(successes[animation.frames[0].id])
        let renderedPrior = try ImageCodec.png(ImageCodec.render(Frame(png: priorCandidate, name: "generated"), using: canvas))
        let second = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(requests[1].httpBody)) as? [String: Any])
        let images = try XCTUnwrap(second["images"] as? [[String: String]])
        XCTAssertEqual(images.compactMap { $0["image_url"] }, [current, renderedPrior].map { "data:image/png;base64,\($0.base64EncodedString())" })
        let adopted = try plan.applying(successes, to: animation, model: .sunburst)
        XCTAssertEqual(adopted.frames.map(\.id), animation.frames.map(\.id))
        XCTAssertEqual(adopted.frames.map(\.milliseconds), animation.frames.map(\.milliseconds))
    }

    func testPartialFailureRetryOnlyUnfinishedAndFatalStopsQueue() async throws {
        let animation = try animation()
        let plan = AIBatchPlan(animation: animation, mode: .redraw)
        let first = BatchRecorder(image: animation.frames[0].png, statuses: [200, 400, 200])
        await AIBatch.run(plan: plan, options: options(), apiKey: "mock", transport: { try await first.respond($0) }, update: { await first.update($0) })
        let completed = await first.successes()
        XCTAssertEqual(Set(completed.keys), [plan.ids[0], plan.ids[2]])
        let retry = BatchRecorder(image: animation.frames[0].png)
        await AIBatch.run(plan: plan, existing: completed, options: options(), apiKey: "mock", transport: { try await retry.respond($0) }, update: { await retry.update($0) })
        let retried = await retry.successes()
        XCTAssertEqual(Set(retried.keys), [plan.ids[1]])
        let fatal = BatchRecorder(image: animation.frames[0].png, statuses: [200, 429, 200])
        await AIBatch.run(plan: plan, options: options(), apiKey: "mock", transport: { try await fatal.respond($0) }, update: { await fatal.update($0) })
        let requests = await fatal.requests
        XCTAssertEqual(requests.count, 2)
        let successes = await fatal.successes()
        XCTAssertEqual(Set(successes.keys), [plan.ids[0]])
    }

    func testCancellationDoesNotSendFollowingRequests() async throws {
        let animation = try animation()
        let plan = AIBatchPlan(animation: animation, mode: .redraw)
        let recorder = BatchRecorder(image: animation.frames[0].png)
        let batchOptions = options()
        let task = Task {
            await AIBatch.run(plan: plan, options: batchOptions, apiKey: "mock", transport: { request in
                _ = try await recorder.respond(request)
                try await Task.sleep(for: .seconds(10))
                return try await recorder.respond(request)
            }, update: { await recorder.update($0) })
        }
        for _ in 0..<500 {
            if !(await recorder.requests.isEmpty) { break }
            try await Task.sleep(for: .milliseconds(2))
        }
        task.cancel()
        await task.value
        let requestCount = await recorder.requests.count
        let completed = await recorder.successes()
        XCTAssertEqual(requestCount, 1)
        XCTAssertTrue(completed.isEmpty)
    }
}
