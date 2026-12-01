import Foundation
import CoreGraphics

public enum AIProvider: String, CaseIterable, Sendable {
    case openAI, gemini

    public var title: String {
        switch self {
        case .openAI: "OpenAI（ChatGPT）"
        case .gemini: "Google Gemini"
        }
    }
}

public enum AIImageModel: String, CaseIterable, Sendable {
    case sunburst = "gpt-image-2.6-sunburst"
    case flare = "gpt-image-2.6-flare"
    case banana = "gemini-nano-banana-2.1"
    case bananaPro = "gemini-3-pro-image"

    public var provider: AIProvider {
        switch self {
        case .sunburst, .flare: .openAI
        case .banana, .bananaPro: .gemini
        }
    }

    public var title: String {
        switch self {
        case .sunburst: "GPT Image 2.6 Sunburst"
        case .flare: "GPT Image 2.6 Flare"
        case .banana: "Nano Banana 2.1"
        case .bananaPro: "Nano Banana Pro"
        }
    }
}

public enum AIFrameError: LocalizedError, Sendable {
    case missingKey, referencesTooLarge, noImage, invalidResponse, rejected(Int)

    public var errorDescription: String? {
        switch self {
        case .missingKey: L10n.text("請先在 AI 設定輸入此服務的 API key。")
        case .referencesTooLarge: L10n.text("參考圖片超出 API 上傳大小限制。")
        case .noImage: L10n.text("服務沒有回傳可用的圖片。可調整生成說明後重試。")
        case .invalidResponse: L10n.text("無法讀取生圖服務的回應。")
        case .rejected(401), .rejected(403): L10n.text("API key 無效，或帳號沒有使用此模型的權限。")
        case .rejected(402), .rejected(429): L10n.text("API 額度不足、未開通計費，或請求過於頻繁。請檢查服務帳號。")
        case .rejected(400): L10n.text("服務不接受此次請求。請確認模型可用性，或更換參考圖片後重試。")
        case .rejected(404): L10n.text("此模型或服務目前無法使用，請選擇其他模型。")
        case .rejected(let status): L10n.text("生圖服務暫時無法完成請求（HTTP %@）。", String(describing: status))
        }
    }
}

public enum AIInbetween {
    public static let defaultPromptTemplate = """
    Create exactly ONE animation in-between frame, at the temporal midpoint (50%) between the two supplied consecutive keyframes. The first reference is the preceding frame (t=0); the second is the following frame (t=1). Draw the same subject in a plausible intermediate pose, preserving its identity, proportions, anatomy, palette, drawing style, line weight and details. Interpolate the motion, position, joints and occlusion naturally. Keep the camera, composition, canvas registration, scale, ground contact and background consistent. Preserve transparent background when the references have transparency. Do not overlay, crossfade, blend ghost images, duplicate the subject, add text, borders or make a contact sheet. Output only one full-frame image matching the reference canvas aspect ratio {width}:{height}.
    """

    public static func request(model: AIImageModel, apiKey: String, previous: Data, next: Data, width: Int, height: Int, instruction: String = "", promptTemplate: String = defaultPromptTemplate) throws -> URLRequest {
        let prompt = formattedPrompt(promptTemplate, fallback: defaultPromptTemplate, width: width, height: height, instruction: instruction, label: "Additional motion direction")
        return try imageRequest(model: model, apiKey: apiKey, images: [previous, next], width: width, height: height, prompt: prompt)
    }

    static func formattedPrompt(_ template: String, fallback: String, width: Int, height: Int, instruction: String, label: String) -> String {
        let trimmed = template.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = (trimmed.isEmpty ? fallback : trimmed).replacingOccurrences(of: "{width}", with: String(width)).replacingOccurrences(of: "{height}", with: String(height))
        let details = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        return details.isEmpty ? base : base + "\n\(label): \(details)"
    }

    static func imageRequest(model: AIImageModel, apiKey: String, images: [Data], width: Int, height: Int, prompt: String) throws -> URLRequest {
        guard !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AIFrameError.missingKey }
        guard !images.isEmpty, images.allSatisfy({ $0.count < 14_000_000 }) else { throw AIFrameError.referencesTooLarge }
        let body: [String: Any]
        var request: URLRequest
        switch model.provider {
        case .openAI:
            request = URLRequest(url: URL(string: "https://api.openai.com/v1/images/edits")!)
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            body = ["model": model.rawValue, "prompt": prompt, "images": images.map { ["image_url": "data:image/png;base64,\($0.base64EncodedString())"] }, "n": 1, "output_format": "png", "size": "auto", "background": "auto"]
        case .gemini:
            request = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/interactions")!)
            request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
            request.setValue("2026-05-20", forHTTPHeaderField: "Api-Revision")
            let inputs: [[String: String]] = [["type": "text", "text": prompt]] + images.map { ["type": "image", "mime_type": "image/png", "data": $0.base64EncodedString()] }
            body = ["model": model.rawValue, "input": inputs, "response_format": ["type": "image", "aspect_ratio": closestRatio(width: width, height: height), "image_size": "1K"], "store": false]
        }
        request.httpMethod = "POST"
        request.timeoutInterval = 240
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    public static func decodeImage(_ data: Data, provider: AIProvider) throws -> Data {
        guard let body = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw AIFrameError.invalidResponse }
        let encoded: String?
        switch provider {
        case .openAI:
            encoded = (body["data"] as? [[String: Any]])?.first?["b64_json"] as? String
        case .gemini:
            let parts = (body["steps"] as? [[String: Any]] ?? []).filter { $0["type"] as? String == "model_output" }.flatMap { $0["content"] as? [[String: Any]] ?? [] }
            encoded = parts.last(where: { $0["type"] as? String == "image" })?["data"] as? String ?? (body["output_image"] as? [String: Any])?["data"] as? String
        }
        guard let encoded, let image = Data(base64Encoded: encoded), !image.isEmpty else { throw AIFrameError.noImage }
        return try ImageCodec.png(ImageCodec.image(image))
    }

    public static func referenceCanvas(for animation: Animation) -> Animation {
        var canvas = animation
        canvas.frames = []
        let scale = min(1.0, 1536.0 / Double(max(animation.originalWidth, animation.originalHeight)))
        canvas.resize(width: max(1, Int(Double(animation.originalWidth) * scale)), height: max(1, Int(Double(animation.originalHeight) * scale)))
        return canvas
    }

    public static func generate(model: AIImageModel, apiKey: String, references: InbetweenReferences, animation: Animation, instruction: String, promptTemplate: String = defaultPromptTemplate, transport: (@Sendable (URLRequest) async throws -> (Data, URLResponse))? = nil) async throws -> Data {
        let referenceCanvas = referenceCanvas(for: animation)
        let previous = try ImageCodec.png(ImageCodec.render(references.previous, using: referenceCanvas))
        let next = try ImageCodec.png(ImageCodec.render(references.next, using: referenceCanvas))
        try Task.checkCancellation()
        let request = try request(model: model, apiKey: apiKey, previous: previous, next: next, width: referenceCanvas.width, height: referenceCanvas.height, instruction: instruction, promptTemplate: promptTemplate)
        return try await perform(request, model: model, width: animation.originalWidth, height: animation.originalHeight, animation: animation, transport: transport)
    }

    static func perform(_ request: URLRequest, model: AIImageModel, width: Int, height: Int, animation: Animation, transport: (@Sendable (URLRequest) async throws -> (Data, URLResponse))?) async throws -> Data {
        try Task.checkCancellation()
        let (responseData, response): (Data, URLResponse)
        if let transport {
            (responseData, response) = try await transport(request)
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForResource = 300
            let session = URLSession(configuration: configuration)
            defer { session.finishTasksAndInvalidate() }
            (responseData, response) = try await session.data(for: request)
        }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw AIFrameError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw AIFrameError.rejected(http.statusCode) }
        let image = try decodeImage(responseData, provider: model.provider)
        var canvas = animation
        canvas.resize(width: width, height: height)
        canvas.background = nil
        canvas.fit = .contain
        return try ImageCodec.png(ImageCodec.render(Frame(png: image, name: L10n.text("AI 補幀")), using: canvas))
    }

    private static func closestRatio(width: Int, height: Int) -> String {
        let ratio = Double(max(1, width)) / Double(max(1, height))
        let ratios = [(1, 1), (2, 3), (3, 2), (3, 4), (4, 3), (4, 5), (5, 4), (9, 16), (16, 9), (21, 9)]
        let best = ratios.min { abs(log(Double($0.0) / Double($0.1) / ratio)) < abs(log(Double($1.0) / Double($1.1) / ratio)) } ?? (1, 1)
        return "\(best.0):\(best.1)"
    }
}
