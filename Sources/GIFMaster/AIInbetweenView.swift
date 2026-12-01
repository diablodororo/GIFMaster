import SwiftUI
import AppKit
import GIFCore

enum AIFrameJob {
    case inbetween(InbetweenReferences)
    case redraw(RedrawReferences)

    var isRedraw: Bool {
        if case .redraw = self { return true }
        return false
    }
}

struct AIFrameGenerationView: View {
    let animation: GIFCore.Animation
    let job: AIFrameJob
    let onAccept: (Data, AIImageModel) -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("aiImageModel") private var defaultModel = AIImageModel.sunburst.rawValue
    @AppStorage("aiInbetweenPrompt") private var prompt = AIInbetween.defaultPromptTemplate
    @AppStorage("aiRedrawPrompt") private var redrawPrompt = AIRedraw.defaultPromptTemplate
    @AppStorage("aiRedrawInstruction") private var lastRedrawInstruction = ""
    @AppStorage("aiRedrawUsePrevious") private var lastUsePrevious = false
    @State private var usePrevious = false
    @State private var model = AIImageModel.sunburst
    @State private var instruction = ""
    @State private var candidate: Data?
    @State private var previousPreview: Data?
    @State private var nextPreview: Data?
    @State private var candidateModel: AIImageModel?
    @State private var worker: Task<Void, Never>?
    @State private var failure: String?

    private var isRedraw: Bool { job.isRedraw }
    private var hasStyleReference: Bool {
        if case .redraw(let references) = job { return references.previous != nil }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Label(isRedraw ? L10n.text("AI 重繪") : L10n.text("AI 補幀"), systemImage: "sparkles").font(.title2.weight(.semibold))
            Text(isRedraw ? L10n.text("依照目前畫面的動作與構圖重繪成完整圖像。") : L10n.text("根據前後兩幀，繪製一張中間動作。原本的影格不會被修改。"))
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                if isRedraw {
                    framePreview(L10n.text("目前畫面"), data: previousPreview)
                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    framePreview(L10n.text("重繪結果"), data: candidate)
                    if usePrevious && hasStyleReference {
                        framePreview(L10n.text("前一幀 · 風格參考"), data: nextPreview)
                    }
                } else {
                    framePreview(L10n.text("前一幀"), data: previousPreview)
                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    framePreview(L10n.text("中間幀"), data: candidate)
                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    framePreview(L10n.text("後一幀"), data: nextPreview)
                }
            }
            if isRedraw {
                Toggle(L10n.text("參考前一幀的角色外觀與畫風"), isOn: $usePrevious)
                    .disabled(!hasStyleReference || worker != nil)
                    .help(hasStyleReference ? L10n.text("目前幀決定動作，前一幀提供風格參考。") : L10n.text("沒有可用的相鄰前一幀。"))
                if !hasStyleReference {
                    Text(L10n.text("沒有可用的前一幀，可直接重繪目前畫面。")).font(.caption).foregroundStyle(.secondary)
                }
            }
            Picker(L10n.text("生圖模型"), selection: $model) {
                ForEach(AIImageModel.allCases, id: \.self) { item in
                    Text("\(item.provider.title) · \(item.title)").tag(item)
                }
            }
            .disabled(worker != nil)
            TextField(isRedraw ? L10n.text("風格與重繪說明（選填）") : L10n.text("動作補充說明（選填）"), text: $instruction, axis: .vertical)
                .lineLimit(2...4)
                .textFieldStyle(.roundedBorder)
                .disabled(worker != nil)
            HStack(alignment: .top) {
                Text(isRedraw ? L10n.text("生成會送出目前畫面及已啟用的風格參考，可能產生 API 費用。AI 不保證角色或透明度完全一致。採用後會替換此幀的圖像與繪圖物件，可復原；若要保留草稿，請先複製影格。停止等待可能仍會收費。") : L10n.text("生成會傳送這兩張參考影格至所選服務，可能產生 API 費用。AI 不保證動作或透明度完全一致，請先檢查結果。停止等待可能仍會收費。"))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                SettingsLink { Label(L10n.text("AI 設定"), systemImage: "gearshape") }
            }
            if candidate != nil {
                Text(L10n.text("採用的是上一次成功生成的畫面；修改設定後需重新生成才會生效。")).font(.caption).foregroundStyle(.secondary)
            }
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(.red).font(.callout)
            }
            if worker != nil {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(isRedraw ? L10n.text("正在重繪畫面…") : L10n.text("正在生成中間幀…"))
                    Spacer()
                    Button(L10n.text("停止")) { cancel() }
                }
            }
            Divider()
            HStack {
                Button(L10n.text("關閉")) { cancel(); dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(candidate == nil ? (isRedraw ? L10n.text("生成重繪") : L10n.text("生成中間幀")) : L10n.text("重新生成")) { generate() }
                    .disabled(worker != nil)
                Button(isRedraw ? L10n.text("採用重繪結果") : L10n.text("採用此影格")) {
                    guard let candidate, let candidateModel else { return }
                    onAccept(candidate, candidateModel)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(candidate == nil || worker != nil)
            }
        }
        .padding(23)
        .frame(width: 720)
        .onAppear {
            model = AIImageModel(rawValue: defaultModel) ?? .sunburst
            if isRedraw {
                instruction = lastRedrawInstruction
                usePrevious = hasStyleReference && lastUsePrevious
            }
        }
        .task {
            let images: (Frame, Frame?, GIFCore.Animation)
            switch job {
            case .inbetween(let references):
                images = (references.previous, references.next, AIInbetween.referenceCanvas(for: animation))
            case .redraw(let references):
                images = (references.source, references.previous, AIRedraw.referenceCanvas(for: animation))
            }
            let result = await Task.detached {
                let a = try? ImageCodec.png(ImageCodec.thumbnail(images.0, using: images.2, maximum: 512))
                let b = images.1.flatMap { try? ImageCodec.png(ImageCodec.thumbnail($0, using: images.2, maximum: 512)) }
                return (a, b)
            }.value
            previousPreview = result.0
            nextPreview = result.1
        }
        .onDisappear { cancel() }
    }

    private func framePreview(_ title: String, data: Data?) -> some View {
        VStack(spacing: 8) {
            Text(title).font(.subheadline.weight(.medium))
            GeometryReader { proxy in
                let width = isRedraw ? animation.width : animation.originalWidth
                let height = isRedraw ? animation.height : animation.originalHeight
                let ratio = CGFloat(width) / CGFloat(max(1, height))
                let fittedWidth = min(proxy.size.width, proxy.size.height * ratio)
                let fittedHeight = fittedWidth / ratio
                ZStack {
                    RoundedRectangle(cornerRadius: 8).fill(EditorTheme.panel)
                    ZStack {
                        Checkerboard()
                        if let data, let image = NSImage(data: data) {
                            Image(nsImage: image).resizable().interpolation(animation.resampling == .pixel ? .none : .high).scaledToFit()
                        } else if worker != nil {
                            ProgressView()
                        } else {
                            VStack(spacing: 6) {
                                Image(systemName: "sparkles").font(.title)
                                Text(L10n.text("待生成")).font(.caption)
                            }
                            .padding(10)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    .frame(width: fittedWidth, height: fittedHeight)
                    .clipped()
                    .overlay(Rectangle().strokeBorder(EditorTheme.divider))
                }
            }
            .frame(height: 185)
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .frame(maxWidth: .infinity)
    }

    private func generate() {
        guard worker == nil else { return }
        do {
            guard let key = try AIKeychain.read(model.provider) else { throw AIFrameError.missingKey }
            failure = nil
            let selected = model
            let details = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
            let template = isRedraw ? redrawPrompt : prompt
            let includePrevious = usePrevious
            if isRedraw {
                lastRedrawInstruction = details
                if hasStyleReference { lastUsePrevious = includePrevious }
            }
            worker = Task {
                do {
                    let result: Data
                    switch job {
                    case .inbetween(let references):
                        result = try await AIInbetween.generate(model: selected, apiKey: key, references: references, animation: animation, instruction: details, promptTemplate: template)
                    case .redraw(let references):
                        result = try await AIRedraw.generate(model: selected, apiKey: key, references: references, animation: animation, usePrevious: includePrevious, instruction: details, promptTemplate: template)
                    }
                    guard !Task.isCancelled else { return }
                    candidate = result
                    candidateModel = selected
                    worker = nil
                } catch {
                    guard !Task.isCancelled else { return }
                    failure = error.localizedDescription
                    worker = nil
                }
            }
        } catch { failure = error.localizedDescription }
    }

    private func cancel() {
        worker?.cancel()
        worker = nil
    }
}
