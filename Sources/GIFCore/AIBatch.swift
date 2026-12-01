import Foundation

public enum AIBatchMode: String, CaseIterable, Sendable {
    case redraw, inbetween

    public var title: String { self == .redraw ? L10n.text("重繪") : L10n.text("補幀") }
}

public struct AIBatchPlan: Sendable {
    public let animation: Animation
    public let mode: AIBatchMode
    public let ids: [UUID]
    public let skippedCount: Int

    public init(animation: Animation, mode: AIBatchMode, selection: Set<UUID>? = nil) {
        self.animation = animation
        self.mode = mode
        let requested = animation.frames.filter { selection?.contains($0.id) ?? true }
        ids = requested.filter { frame in
            mode == .redraw ? frame.canRedraw : animation.references(for: frame.id) != nil
        }.map(\.id)
        skippedCount = requested.count - ids.count
    }

    public func applying(_ candidates: [UUID: Data], to current: Animation, model: AIImageModel) throws -> Animation {
        guard current == animation, !candidates.isEmpty, Set(candidates.keys).isSubset(of: Set(ids)) else { throw CodecError.invalidProject }
        var updated = current
        for id in ids {
            guard let image = candidates[id] else { continue }
            switch mode {
            case .redraw: try updated.replaceWithRedraw(id: id, image: image, name: L10n.text("AI 重繪-%@", String(describing: model.rawValue)))
            case .inbetween: try updated.fillBlank(id: id, image: image, name: "AI-\(model.rawValue)")
            }
        }
        return updated
    }
}

public struct AIBatchOptions: Sendable {
    public let model: AIImageModel
    public let instruction: String
    public let promptTemplate: String
    public let usePrevious: Bool

    public init(model: AIImageModel, instruction: String, promptTemplate: String, usePrevious: Bool) {
        self.model = model
        self.instruction = instruction
        self.promptTemplate = promptTemplate
        self.usePrevious = usePrevious
    }
}

public enum AIBatchUpdate: Sendable {
    case started(UUID)
    case completed(UUID, Data)
    case failed(UUID, String)
}

public enum AIBatch {
    public static func run(plan: AIBatchPlan, existing: [UUID: Data] = [:], options: AIBatchOptions, apiKey: String, transport: (@Sendable (URLRequest) async throws -> (Data, URLResponse))? = nil, update: @Sendable (AIBatchUpdate) async -> Void) async {
        var candidates = existing
        for id in plan.ids where candidates[id] == nil {
            guard !Task.isCancelled else { break }
            await update(.started(id))
            do {
                let result: Data
                switch plan.mode {
                case .redraw:
                    guard let original = plan.animation.redrawReferences(for: id) else { throw CodecError.invalidProject }
                    var previous = original.previous
                    if let prior = previous, let generated = candidates[prior.id] {
                        var converted = prior
                        converted.png = generated
                        converted.drawingCanvas = nil
                        converted.drawingObjects = nil
                        previous = converted
                    }
                    let references = RedrawReferences(source: original.source, previous: previous)
                    result = try await AIRedraw.generate(model: options.model, apiKey: apiKey, references: references, animation: plan.animation, usePrevious: options.usePrevious, instruction: options.instruction, promptTemplate: options.promptTemplate, transport: transport)
                case .inbetween:
                    guard let references = plan.animation.references(for: id) else { throw CodecError.invalidProject }
                    result = try await AIInbetween.generate(model: options.model, apiKey: apiKey, references: references, animation: plan.animation, instruction: options.instruction, promptTemplate: options.promptTemplate, transport: transport)
                }
                try Task.checkCancellation()
                candidates[id] = result
                await update(.completed(id, result))
            } catch {
                if Task.isCancelled { break }
                await update(.failed(id, error.localizedDescription))
                if shouldStop(error) { break }
            }
        }
    }

    private static func shouldStop(_ error: Error) -> Bool {
        if let error = error as? AIFrameError {
            switch error {
            case .missingKey, .rejected(401), .rejected(403), .rejected(402), .rejected(404), .rejected(429): return true
            default: return false
            }
        }
        return error is URLError
    }
}
