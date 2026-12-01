import SwiftUI
import AppKit
import GIFCore

struct AIBatchView: View {
    let animation: GIFCore.Animation
    let selection: Set<UUID>
    let onAccept: (AIBatchPlan, [UUID: Data], AIImageModel) -> Void

    @Environment(\.dismiss) private var dismiss
    @AppStorage("aiImageModel") private var defaultModel = AIImageModel.sunburst.rawValue
    @AppStorage("aiInbetweenPrompt") private var inbetweenPrompt = AIInbetween.defaultPromptTemplate
    @AppStorage("aiRedrawPrompt") private var redrawPrompt = AIRedraw.defaultPromptTemplate
    @AppStorage("aiRedrawInstruction") private var lastInstruction = ""
    @AppStorage("aiBatchUsePrevious") private var lastUsePrevious = true
    @State private var model = AIImageModel.sunburst
    @State private var mode: AIBatchMode = .redraw
    @State private var selectedOnly = false
    @State private var instruction = ""
    @State private var usePrevious = true
    @State private var candidates: [UUID: Data] = [:]
    @State private var failures: [UUID: String] = [:]
    @State private var included = Set<UUID>()
    @State private var current: UUID?
    @State private var running: UUID?
    @State private var worker: Task<Void, Never>?
    @State private var frozenOptions: AIBatchOptions?
    @State private var failure: String?
    @State private var stopping = false
    @State private var confirmClose = false

    private var plan: AIBatchPlan { AIBatchPlan(animation: animation, mode: mode, selection: selectedOnly ? selection : nil) }
    private var busy: Bool { worker != nil }
    private var locked: Bool { frozenOptions != nil }
    private var selectedFrame: Frame? { animation.frames.first { $0.id == current } }
    private var remaining: Int { plan.ids.count - candidates.count }
    private var accepted: [UUID: Data] { candidates.filter { included.contains($0.key) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(L10n.text("批次 AI 生成"), systemImage: "sparkles").font(.title2.weight(.semibold))
            HStack {
                Picker(L10n.text("作業"), selection: $mode) {
                    ForEach(AIBatchMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented).disabled(locked)
                Picker(L10n.text("範圍"), selection: $selectedOnly) {
                    Text(L10n.text("全部影格")).tag(false)
                    Text(L10n.text("已選取影格（%@）", String(describing: selection.count))).tag(true)
                }.disabled(locked)
            }
            HStack {
                Text(L10n.text("%@ 幀可生成 · 略過 %@ 幀", String(describing: plan.ids.count), String(describing: plan.skippedCount)))
                    .font(.subheadline.weight(.medium))
                Spacer()
                Picker(L10n.text("模型"), selection: $model) {
                    ForEach(AIImageModel.allCases, id: \.self) { Text("\($0.provider.title) · \($0.title)").tag($0) }
                }.disabled(locked)
            }
            TextField(mode == .redraw ? L10n.text("風格與重繪說明（選填）") : L10n.text("動作補充說明（選填）"), text: $instruction, axis: .vertical)
                .lineLimit(1...3).textFieldStyle(.roundedBorder).disabled(locked)
            if mode == .redraw {
                Toggle(L10n.text("延續前一幀畫風（優先使用本批已生成結果）"), isOn: $usePrevious).disabled(locked)
            } else {
                Text(L10n.text("只處理直接前後都有可用畫面的空白幀，不跨越連續空白幀。")).font(.caption).foregroundStyle(.secondary)
            }
            HStack(alignment: .top, spacing: 15) {
                batchList
                    .frame(width: 260)
                comparison
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(height: 245)
            if let failure { Label(failure, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.red) }
            HStack {
                ProgressView(value: Double(candidates.count), total: Double(max(1, plan.ids.count)))
                Text(L10n.text("%@ / %@ 完成%@", String(describing: candidates.count), String(describing: plan.ids.count), String(describing: failures.isEmpty ? "" : L10n.text(" · %@ 失敗", String(describing: failures.count)))))
                    .monospacedDigit().font(.caption)
            }
            if stopping {
                Text(L10n.text("正在停止，已完成結果仍會保留。")).font(.caption).foregroundStyle(.secondary)
            } else if let running {
                Text(L10n.text("正在生成第 %@ 幀…", String(describing: frameNumber(running)))).font(.caption).foregroundStyle(.secondary)
            }
            HStack(alignment: .top) {
                Text(L10n.text("每幀可能各產生一次 API 費用。結果未採用前不修改原始影格；停止等待可能仍會收費。重繪會替換原圖與繪圖物件，採用可一次復原。"))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                SettingsLink { Label(L10n.text("AI 設定"), systemImage: "gearshape") }
            }
            Divider()
            HStack {
                Button(L10n.text("關閉")) { close() }.keyboardShortcut(.cancelAction)
                Spacer()
                if busy {
                    Button(L10n.text("停止")) { stopping = true; worker?.cancel() }.disabled(stopping)
                } else {
                    Button(locked ? L10n.text("生成未完成影格") : L10n.text("開始批次生成")) { start() }
                        .disabled(remaining == 0)
                }
                Button(L10n.text("採用 %@ 張結果", String(describing: accepted.count))) {
                    onAccept(plan, accepted, frozenOptions?.model ?? model)
                    dismiss()
                }.buttonStyle(.borderedProminent).disabled(busy || accepted.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 780)
        .onAppear {
            model = AIImageModel(rawValue: defaultModel) ?? .sunburst
            selectedOnly = selection.count > 1
            if plan.ids.isEmpty && AIBatchPlan(animation: animation, mode: .inbetween, selection: selectedOnly ? selection : nil).ids.count > 0 { mode = .inbetween }
            instruction = mode == .redraw ? lastInstruction : ""
            usePrevious = lastUsePrevious
            current = plan.ids.first
        }
        .onChange(of: mode) { _, _ in instruction = mode == .redraw ? lastInstruction : ""; current = plan.ids.first; failures = [:]; failure = nil }
        .onChange(of: selectedOnly) { _, _ in current = plan.ids.first; failures = [:]; failure = nil }
        .onDisappear { worker?.cancel() }
        .interactiveDismissDisabled(busy || !candidates.isEmpty)
        .confirmationDialog(L10n.text("捨棄尚未採用的生成結果？"), isPresented: $confirmClose, titleVisibility: .visible) {
            Button(L10n.text("捨棄並關閉"), role: .destructive) { worker?.cancel(); dismiss() }
            Button(L10n.text("返回"), role: .cancel) {}
        } message: { Text(L10n.text("已生成的圖片尚未寫入專案，關閉後不會保留。")) }
    }

    private var batchList: some View {
        ScrollView {
            LazyVStack(spacing: 4) {
                ForEach(plan.ids, id: \.self) { id in
                    HStack(spacing: 8) {
                        Toggle(L10n.text("採用第 %@ 幀", String(describing: frameNumber(id))), isOn: Binding(get: { included.contains(id) }, set: { value in
                            if value { included.insert(id) } else { included.remove(id) }
                        }))
                        .labelsHidden()
                        .disabled(candidates[id] == nil || busy)
                        Button { current = id } label: {
                            HStack {
                                Text(L10n.text("第 %@ 幀", String(describing: frameNumber(id)))).font(.subheadline)
                                Spacer()
                                if running == id {
                                    ProgressView().controlSize(.small)
                                } else if candidates[id] != nil {
                                    Label(L10n.text("完成"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                                } else if failures[id] != nil {
                                    Label(L10n.text("失敗"), systemImage: "exclamationmark.circle").foregroundStyle(.red)
                                } else {
                                    Text(L10n.text("等待")).foregroundStyle(.secondary)
                                }
                            }
                            .font(.caption)
                            .padding(8)
                            .contentShape(Rectangle())
                            .background(current == id ? EditorTheme.accent.opacity(0.22) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                        }.buttonStyle(.plain)
                    }
                }
                if plan.ids.isEmpty {
                    Text(L10n.text("沒有符合條件的影格")).font(.callout).foregroundStyle(.secondary).padding(12)
                }
            }.padding(6)
        }
        .background(EditorTheme.panel, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(EditorTheme.divider))
    }

    private var comparison: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let current, let selectedFrame {
                HStack(spacing: 8) {
                    if mode == .redraw {
                        preview(L10n.text("原始畫面"), data: sourcePreview(selectedFrame))
                    } else if let references = animation.references(for: current) {
                        preview(L10n.text("前一幀"), data: sourcePreview(references.previous))
                    }
                    preview(L10n.text("生成結果"), data: candidates[current])
                    if mode == .inbetween, let references = animation.references(for: current) {
                        preview(L10n.text("後一幀"), data: sourcePreview(references.next))
                    }
                }
                if let error = failures[current] { Text(error).font(.caption).foregroundStyle(.red) }
                Text(L10n.text("點選左側影格即可比較原圖與候選結果。勾選要採用的成功影格。")).font(.caption).foregroundStyle(.secondary)
            } else {
                ContentUnavailableView(L10n.text("尚無可生成的影格"), systemImage: "photo.on.rectangle.angled", description: Text(L10n.text("請切換作業或範圍。")))
            }
        }
    }

    private func frameNumber(_ id: UUID) -> Int { (animation.frames.firstIndex { $0.id == id } ?? 0) + 1 }

    private func sourcePreview(_ frame: Frame) -> Data? {
        let canvas = mode == .redraw ? AIRedraw.referenceCanvas(for: animation) : AIInbetween.referenceCanvas(for: animation)
        return try? ImageCodec.png(ImageCodec.thumbnail(frame, using: canvas, maximum: 320))
    }

    private func preview(_ title: String, data: Data?) -> some View {
        VStack(spacing: 5) {
            Text(title).font(.caption.weight(.medium))
            GeometryReader { proxy in
                let ratio = CGFloat(mode == .redraw ? animation.width : animation.originalWidth) / CGFloat(max(1, mode == .redraw ? animation.height : animation.originalHeight))
                let width = min(proxy.size.width, proxy.size.height * ratio)
                ZStack {
                    RoundedRectangle(cornerRadius: 6).fill(EditorTheme.panel)
                    ZStack {
                        Checkerboard()
                        if let data, let image = NSImage(data: data) {
                            Image(nsImage: image).resizable().scaledToFit()
                        } else {
                            Text(L10n.text("待生成")).font(.caption).padding(8).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 5))
                        }
                    }.frame(width: width, height: width / ratio).clipped()
                }
            }
        }.frame(maxWidth: .infinity)
    }

    private func start() {
        guard worker == nil, remaining > 0 else { return }
        do {
            let options = frozenOptions ?? AIBatchOptions(model: model, instruction: instruction, promptTemplate: mode == .redraw ? redrawPrompt : inbetweenPrompt, usePrevious: usePrevious)
            guard let key = try AIKeychain.read(options.model.provider) else { throw AIFrameError.missingKey }
            frozenOptions = options
            if mode == .redraw { lastInstruction = instruction; lastUsePrevious = usePrevious }
            failure = nil
            stopping = false
            failures = [:]
            let snapshot = plan
            let existing = candidates
            worker = Task {
                await AIBatch.run(plan: snapshot, existing: existing, options: options, apiKey: key) { update in
                    await MainActor.run {
                        switch update {
                        case .started(let id): running = id
                        case .completed(let id, let data):
                            candidates[id] = data
                            included.insert(id)
                            running = nil
                        case .failed(let id, let message):
                            failures[id] = message
                            running = nil
                        }
                    }
                }
                running = nil
                worker = nil
                stopping = false
                if candidates.isEmpty { frozenOptions = nil }
                if !failures.isEmpty {
                    failure = L10n.text("有 %@ 幀生成失敗。請點選失敗的影格查看原因，再生成未完成影格。", String(describing: failures.count))
                }
            }
        } catch { failure = error.localizedDescription }
    }

    private func close() {
        if busy || !candidates.isEmpty { confirmClose = true }
        else { dismiss() }
    }
}
