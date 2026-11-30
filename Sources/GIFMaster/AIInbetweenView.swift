import SwiftUI
import AppKit
import GIFCore

struct AIInbetweenView: View {
    let animation: GIFCore.Animation
    let references: InbetweenReferences
    let onAccept: (Data, AIImageModel) -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("aiImageModel") private var defaultModel = AIImageModel.sunburst.rawValue
    @AppStorage("aiInbetweenPrompt") private var prompt = AIInbetween.defaultPromptTemplate
    @State private var model = AIImageModel.sunburst
    @State private var instruction = ""
    @State private var candidate: Data?
    @State private var previousPreview: Data?
    @State private var nextPreview: Data?
    @State private var candidateModel: AIImageModel?
    @State private var worker: Task<Void, Never>?
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Label("AI 補幀", systemImage: "sparkles").font(.title2.weight(.semibold))
            Text("根據前後兩幀，繪製一張中間動作。原本的影格不會被修改。")
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                framePreview("前一幀", data: previousPreview)
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
                framePreview("中間幀", data: candidate)
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
                framePreview("後一幀", data: nextPreview)
            }
            Picker("生圖模型", selection: $model) {
                ForEach(AIImageModel.allCases, id: \.self) { item in
                    Text("\(item.provider.title) · \(item.title)").tag(item)
                }
            }
            .disabled(worker != nil)
            TextField("動作補充說明（選填）", text: $instruction, axis: .vertical)
                .lineLimit(2...4)
                .textFieldStyle(.roundedBorder)
                .disabled(worker != nil)
            HStack(alignment: .top) {
                Text("生成會傳送這兩張參考影格至所選服務，可能產生 API 費用。AI 不保證動作或透明度完全一致，請先檢查結果。停止等待可能仍會收費。")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                SettingsLink { Label("AI 設定", systemImage: "gearshape") }
            }
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(.red).font(.callout)
            }
            if worker != nil {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("正在生成中間幀…")
                    Spacer()
                    Button("停止") { cancel() }
                }
            }
            Divider()
            HStack {
                Button("關閉") { cancel(); dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(candidate == nil ? "生成中間幀" : "重新生成") { generate() }
                    .disabled(worker != nil)
                Button("採用此影格") {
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
        .onAppear { model = AIImageModel(rawValue: defaultModel) ?? .sunburst }
        .task {
            let canvas = AIInbetween.referenceCanvas(for: animation)
            let result = await Task.detached {
                let a = try? ImageCodec.png(ImageCodec.thumbnail(references.previous, using: canvas, maximum: 512))
                let b = try? ImageCodec.png(ImageCodec.thumbnail(references.next, using: canvas, maximum: 512))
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
            ZStack {
                Checkerboard()
                if let data, let image = NSImage(data: data) {
                    Image(nsImage: image).resizable().interpolation(animation.resampling == .pixel ? .none : .high).scaledToFit()
                } else if worker != nil {
                    ProgressView()
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: "sparkles").font(.title)
                        Text("待生成").font(.caption)
                    }
                    .padding(12)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                }
            }
            .frame(height: 185)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(EditorTheme.divider))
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
            let template = prompt
            worker = Task {
                do {
                    let result = try await AIInbetween.generate(model: selected, apiKey: key, references: references, animation: animation, instruction: details, promptTemplate: template)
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
