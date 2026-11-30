import Foundation

public struct RedrawReferences: Equatable, Sendable {
    public let source: Frame
    public let previous: Frame?
}

public enum AIRedraw {
    public static let defaultPromptTemplate = """
    Redraw exactly ONE finished animation frame based on the first supplied image. Treat its sketch, lines or existing artwork as the pose and composition guide. Refine it into coherent, polished artwork while preserving the subject's identity, proportions, pose, silhouette, joint positions, expression, camera, placement, scale, ground contact and canvas registration. Keep the background and transparency consistent unless the user specifies otherwise. Do not add unrelated subjects, captions, borders, panels, or extra animation poses. Output only one full-frame image matching the canvas aspect ratio {width}:{height}.
    """

    public static func referenceCanvas(for animation: Animation) -> Animation {
        var canvas = animation
        canvas.frames = []
        let scale = min(1.0, 1536.0 / Double(max(animation.width, animation.height)))
        canvas.resize(width: max(1, Int(Double(animation.width) * scale)), height: max(1, Int(Double(animation.height) * scale)))
        return canvas
    }

    public static func request(model: AIImageModel, apiKey: String, source: Data, previous: Data?, width: Int, height: Int, instruction: String = "", promptTemplate: String = defaultPromptTemplate) throws -> URLRequest {
        var prompt = AIInbetween.formattedPrompt(promptTemplate, fallback: defaultPromptTemplate, width: width, height: height, instruction: instruction, label: "Additional art direction")
        if previous != nil {
            prompt += "\nThe first image is the current frame's pose and composition. The second image is ONLY a reference for character identity, colors, rendering style and background continuity. Do not copy its pose or placement; follow the current frame's motion."
        }
        return try AIInbetween.imageRequest(model: model, apiKey: apiKey, images: [source] + (previous.map { [$0] } ?? []), width: width, height: height, prompt: prompt)
    }

    public static func generate(model: AIImageModel, apiKey: String, references: RedrawReferences, animation: Animation, usePrevious: Bool, instruction: String, promptTemplate: String = defaultPromptTemplate, transport: (@Sendable (URLRequest) async throws -> (Data, URLResponse))? = nil) async throws -> Data {
        guard references.source.canRedraw else { throw CodecError.invalidProject }
        let canvas = referenceCanvas(for: animation)
        let source = try ImageCodec.png(ImageCodec.render(references.source, using: canvas))
        let previous = try (usePrevious ? references.previous : nil).map { try ImageCodec.png(ImageCodec.render($0, using: canvas)) }
        try Task.checkCancellation()
        let request = try request(model: model, apiKey: apiKey, source: source, previous: previous, width: canvas.width, height: canvas.height, instruction: instruction, promptTemplate: promptTemplate)
        return try await AIInbetween.perform(request, model: model, width: animation.width, height: animation.height, animation: animation, transport: transport)
    }
}
