import SwiftUI
import AppKit
import UniformTypeIdentifiers
import GIFCore

enum EditorTheme {
    static let surface = Color(nsColor: .windowBackgroundColor)
    static let panel = Color(nsColor: .controlBackgroundColor)
    static let divider = Color(nsColor: .separatorColor)
    static let accent = Color(red: 0.06, green: 0.46, blue: 0.43)
}

enum ImportAction {
    case replace, insert
}

private struct AIFrameTarget: Identifiable {
    let id: UUID
    let references: InbetweenReferences
    let animation: GIFCore.Animation
}

private struct AIRedrawTarget: Identifiable {
    let id: UUID
    let references: RedrawReferences
    let animation: GIFCore.Animation
}

struct EditorView: View {
    @Binding var document: ProjectDocument
    @Environment(\.undoManager) private var undoManager
    @State private var selection = Set<UUID>()
    @State private var anchor: UUID?
    @State private var current: UUID?
    @State private var playback: Task<Void, Never>?
    @State private var work: Task<Void, Never>?
    @State private var playing = false
    @State private var repeatPreview = true
    @State private var lockRatio = true
    @State private var zoom = 0
    @State private var grid = false
    @State private var thumbSize = 88.0
    @State private var status = ""
    @State private var error: String?
    @State private var busy = false
    @State private var confirmReplace = false
    @State private var showGIFExport = false
    @State private var showPNGExport = false
    @State private var aiTarget: AIFrameTarget?
    @State private var redrawTarget: AIRedrawTarget?
    @State private var showBatch = false
    @State private var previewImage: CGImage?
    @State private var sourceURLs = Set<URL>()
    @State private var previewTask: Task<Void, Never>?
    @StateObject private var drawingSession = DrawingSession()
    @State private var drawingMode = false
    @State private var showNewCanvas = false
    @State private var blankDrawingTarget: UUID?
    @State private var textTarget: TextDrawingTarget?

    private var animation: GIFCore.Animation { document.animation }
    private var frames: [Frame] { animation.frames }
    private var index: Int { current.flatMap { id in frames.firstIndex { $0.id == id } } ?? 0 }
    private var activeFrame: Frame? { frames.indices.contains(index) ? frames[index] : nil }
    private var selectedIDs: Set<UUID> {
        selection.isEmpty ? Set(activeFrame.map { [$0.id] } ?? []) : selection
    }
    private var hasFrames: Bool { !frames.isEmpty }
    private var hasImages: Bool { frames.contains { !$0.isBlank } }
    private var hasBlanks: Bool { animation.blankCount > 0 }
    private var isDrawing: Bool { drawingMode && activeFrame?.isBlank == false }
    private var previousDrawingFrame: Frame? {
        guard index > 0, !frames[index - 1].isBlank else { return nil }
        return frames[index - 1]
    }
    private var canvasSettings: GIFCore.Animation {
        var canvas = animation
        canvas.frames = []
        return canvas
    }

    var body: some View {
        VStack(spacing: 0) {
            HSplitView {
                preview
                    .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
                Group {
                    if isDrawing, let frame = activeFrame {
                        DrawingInspector(session: drawingSession, frame: frame, change: { commitDrawing($0, for: frame.id) }, editText: { openText($0, frameID: frame.id, existing: true) })
                    } else {
                        inspector
                    }
                }
                    .frame(minWidth: 275, idealWidth: 295, maxWidth: 340)
            }
            Divider()
            timeline
                .frame(minHeight: 160, idealHeight: grid ? 260 : 180, maxHeight: grid ? 330 : 210)
            Divider()
            statusBar
        }
        .background(EditorTheme.surface)
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button { requestReplace() } label: { HStack(spacing: 5) { Image(systemName: "folder"); Text(L10n.text("開啟")) } }
                Button { chooseFiles(.insert) } label: { HStack(spacing: 5) { Image(systemName: "plus.rectangle.on.rectangle"); Text(L10n.text("加入圖片")) } }
            }
            ToolbarItemGroup {
                Button { undoManager?.undo() } label: { Label(L10n.text("復原"), systemImage: "arrow.uturn.backward") }
                    .disabled(undoManager?.canUndo != true)
                Button { undoManager?.redo() } label: { Label(L10n.text("重做"), systemImage: "arrow.uturn.forward") }
                    .disabled(undoManager?.canRedo != true)
                Button { endDrawing(); stop(); showBatch = true } label: { HStack(spacing: 5) { Image(systemName: "sparkles.rectangle.stack"); Text(L10n.text("批次 AI")) } }
                    .disabled(!hasFrames)
                    .help(L10n.text("批次重繪或補幀"))
                Button { endDrawing(); stop(); showPNGExport = true } label: { HStack(spacing: 5) { Image(systemName: "photo"); Text(L10n.text("匯出 PNG")) } }
                    .disabled(!hasImages)
                Button { endDrawing(); stop(); showGIFExport = true } label: { HStack(spacing: 5) { Image(systemName: "square.and.arrow.up"); Text(L10n.text("匯出 GIF")) } }
                    .buttonStyle(.borderedProminent)
                    .disabled(!hasFrames || hasBlanks)
                    .help(hasBlanks ? L10n.text("請先填入或刪除空白幀") : L10n.text("匯出 GIF"))
            }
        }
        .disabled(busy)
        .overlay {
            if busy {
                VStack(spacing: 12) {
                    ProgressView()
                    Text(L10n.text("正在讀取圖片…")).font(.headline)
                    Button(L10n.text("取消")) { work?.cancel() }
                }
                .padding(24)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                .shadow(radius: 12)
                .disabled(false)
            }
        }
        .alert(L10n.text("無法完成操作"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button(L10n.text("好")) { error = nil }
        } message: { Text(error ?? "") }
        .confirmationDialog(L10n.text("要替換目前的畫面嗎？"), isPresented: $confirmReplace, titleVisibility: .visible) {
            Button(L10n.text("開啟並替換"), role: .destructive) { chooseFiles(.replace) }
            Button(L10n.text("取消"), role: .cancel) {}
        } message: { Text(L10n.text("目前的畫面會被新檔案取代。你可以使用復原取回原本的內容。")) }
        .sheet(isPresented: $showNewCanvas) {
            NewCanvasSheet { width, height, background in
                var next = GIFCore.Animation()
                next.originalWidth = width
                next.originalHeight = height
                next.resize(width: width, height: height)
                next.background = background
                next.timing = .fixed
                next.fps = 10
                let id = next.insertCanvas(after: nil)
                document.animation = next
                focusDrawing(id)
            }
        }
        .confirmationDialog(L10n.text("將空白幀轉為繪圖畫布？"), isPresented: Binding(get: { blankDrawingTarget != nil }, set: { if !$0 { blankDrawingTarget = nil } }), titleVisibility: .visible, presenting: blankDrawingTarget) { id in
            Button(L10n.text("開始繪圖")) { fillDrawingCanvas(id) }
            Button(L10n.text("取消"), role: .cancel) {}
        } message: { _ in Text(L10n.text("此幀將成為可播放的畫面。可以使用復原回到未填入的空白幀。")) }
        .sheet(item: $textTarget) { target in
            DrawingTextSheet(target: target) { object in
                guard let frame = frames.first(where: { $0.id == target.frameID }) else { return }
                var objects = frame.objects
                if target.existing {
                    guard let index = objects.firstIndex(where: { $0.id == object.id }) else { return }
                    objects[index] = object
                } else { objects.append(object) }
                commitDrawing(objects, for: target.frameID)
                drawingSession.choose(.select)
                drawingSession.selectedID = object.id
            }
        }
        .sheet(isPresented: $showGIFExport) {
            GIFExportView(animation: animation, sourceURLs: sourceURLs) { status = $0 }
        }
        .sheet(item: $aiTarget) { target in
            AIFrameGenerationView(animation: target.animation, job: .inbetween(target.references)) { image, model in
                guard animation.references(for: target.id) == target.references else {
                    error = L10n.text("參考畫面已變更，請重新生成中間幀。")
                    return
                }
                do { try fillBlank(target.id, image: image, name: "AI-\(model.rawValue)") }
                catch { self.error = error.localizedDescription }
            }
        }
        .sheet(item: $redrawTarget) { target in
            AIFrameGenerationView(animation: target.animation, job: .redraw(target.references)) { image, model in
                guard animation == target.animation else {
                    error = L10n.text("專案內容已變更，請重新開啟 AI 重繪。")
                    return
                }
                var next = animation
                do {
                    try next.replaceWithRedraw(id: target.id, image: image, name: L10n.text("AI 重繪-%@", String(describing: model.rawValue)))
                    document.animation = next
                    status = L10n.text("已採用重繪畫面")
                } catch { self.error = error.localizedDescription }
            }
        }
        .sheet(isPresented: $showBatch) {
            AIBatchView(animation: animation, selection: selectedIDs) { plan, candidates, model in
                do {
                    document.animation = try plan.applying(candidates, to: animation, model: model)
                    status = L10n.text("已採用 %@ 張 AI 生成影格", String(describing: candidates.count))
                } catch { self.error = error.localizedDescription }
            }
        }
        .sheet(isPresented: $showPNGExport) {
            PNGExportView(animation: animation, sourceURLs: sourceURLs, current: activeFrame?.id, selection: selectedIDs) { status = $0 }
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            receiveFiles(providers)
        }
        .onAppear { reconcileSelection(); updatePreview() }
        .onChange(of: animation) { _, _ in
            reconcileSelection()
            if !hasFrames { endDrawing() }
            if let id = drawingSession.selectedID, activeFrame?.objects.contains(where: { $0.id == id }) != true { drawingSession.selectedID = nil }
            updatePreview()
        }
        .onChange(of: current) { _, _ in drawingSession.selectedID = nil; updatePreview() }
        .onChange(of: drawingMode) { _, _ in updatePreview() }
        .onDisappear { stop(); work?.cancel(); previewTask?.cancel() }
    }

    private var preview: some View {
        VStack(spacing: 0) {
            HStack {
                Label(isDrawing ? L10n.text("編輯畫面 · 第 %@ 幀", String(describing: index + 1)) : L10n.text("預覽"), systemImage: isDrawing ? "pencil.and.outline" : "play.rectangle")
                    .font(.headline)
                Spacer()
                Picker(L10n.text("預覽縮放"), selection: $zoom) {
                    Text(L10n.text("符合視窗")).tag(0)
                    ForEach([25, 50, 100, 200, 400], id: \.self) { Text("\($0)%").tag($0) }
                }
                .labelsHidden()
                .frame(width: 116)
                if let frame = activeFrame, frame.canRedraw {
                    Button { openRedraw(frame.id) } label: { Label(L10n.text("AI 重繪…"), systemImage: "sparkles") }
                        .help(L10n.text("以目前影格生成新圖像"))
                }
                if drawingMode {
                    Button(L10n.text("完成")) { endDrawing() }.buttonStyle(.borderedProminent)
                } else if let frame = activeFrame, !frame.isBlank {
                    Button { startDrawing() } label: { Label(L10n.text("編輯畫面"), systemImage: "pencil") }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            Divider()
            if hasFrames {
                if isDrawing, let frame = activeFrame {
                    drawingToolbar
                    drawingWorkspace(frame)
                } else if let frame = activeFrame, frame.isBlank {
                    blankPreview(frame)
                } else {
                    GeometryReader { proxy in
                        let available = CGSize(width: max(1, proxy.size.width - 48), height: max(1, proxy.size.height - 48))
                        let factor = zoom == 0 ? min(available.width / CGFloat(animation.width), available.height / CGFloat(animation.height)) : CGFloat(zoom) / 100
                        let size = CGSize(width: max(1, CGFloat(animation.width) * factor), height: max(1, CGFloat(animation.height) * factor))
                        ScrollView([.horizontal, .vertical]) {
                            ZStack {
                                Checkerboard()
                                if let previewImage {
                                    Image(decorative: previewImage, scale: 1)
                                        .resizable()
                                        .interpolation(animation.resampling == .pixel ? .none : .high)
                                } else {
                                    ProgressView()
                                }
                            }
                            .frame(width: size.width, height: size.height)
                            .overlay(Rectangle().strokeBorder(.black.opacity(0.15), lineWidth: 1))
                            .frame(minWidth: available.width, minHeight: available.height)
                            .padding(24)
                        }
                    }
                }
                if !drawingMode { playbackControls }
            } else {
                VStack(spacing: 16) {
                    Image(systemName: "film.stack")
                        .font(.system(size: 46, weight: .light))
                        .foregroundStyle(EditorTheme.accent)
                    Text(L10n.text("從圖片或畫布開始")).font(.title2.weight(.semibold))
                    Text(L10n.text("開啟 GIF、加入圖片，或直接繪製逐格動畫。"))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    HStack {
                        Button(L10n.text("開啟 GIF")) { chooseFiles(.replace) }
                            .buttonStyle(.borderedProminent)
                        Button(L10n.text("加入圖片")) { chooseFiles(.insert) }
                        Button(L10n.text("新建畫布")) { showNewCanvas = true }
                            .buttonStyle(.borderedProminent)
                    }
                    Text(L10n.text("也可以將檔案拖曳到這裡"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(24)
            }
        }
    }

    private func blankPreview(_ frame: Frame) -> some View {
        let canGenerate = animation.references(for: frame.id) != nil
        return VStack(spacing: 14) {
            Image(systemName: "rectangle.dashed").font(.system(size: 44, weight: .light)).foregroundStyle(EditorTheme.accent)
            Text(L10n.text("空白幀")).font(.title2.weight(.semibold))
            Text(L10n.text("匯入圖片、使用 AI 補幀，或直接在畫布上繪圖。"))
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack(spacing: 10) {
                Button { importIntoBlank(frame.id) } label: { Label(L10n.text("匯入圖片…"), systemImage: "photo.badge.plus") }
                Button { blankDrawingTarget = frame.id } label: { Label(L10n.text("開始繪圖"), systemImage: "paintbrush.pointed") }
                Button { openAI(frame.id) } label: { Label(L10n.text("AI 補幀…"), systemImage: "sparkles") }
                    .buttonStyle(.borderedProminent).disabled(!canGenerate)
            }
            if !canGenerate {
                Text(L10n.text("AI 補幀需要前、後相鄰各一張已填入的影格。"))
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            SettingsLink { Label(L10n.text("AI 設定"), systemImage: "gearshape") }
                .font(.caption)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private var drawingToolbar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(DrawingTool.allCases, id: \.self) { tool in
                    Button { drawingSession.choose(tool) } label: {
                        Label(tool.title, systemImage: tool.icon)
                            .padding(.horizontal, 4).padding(.vertical, 5)
                            .background(drawingSession.tool == tool ? EditorTheme.accent.opacity(0.2) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .help(tool.hint)
                    .accessibilityAddTraits(drawingSession.tool == tool ? .isSelected : [])
                }
                Divider().frame(height: 24)
                Button { drawingSession.onion.toggle() } label: {
                    Label(L10n.text("洋蔥皮"), systemImage: "square.on.square")
                        .padding(5)
                        .background(drawingSession.onion ? EditorTheme.accent.opacity(0.2) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help(L10n.text("半透明顯示前一幀"))
                .accessibilityAddTraits(drawingSession.onion ? .isSelected : [])
            }
            .padding(.horizontal, 12).padding(.vertical, 5)
        }
        .background(EditorTheme.panel)
    }

    private func drawingWorkspace(_ frame: Frame) -> some View {
        GeometryReader { proxy in
            let available = CGSize(width: max(1, proxy.size.width - 48), height: max(1, proxy.size.height - 48))
            let factor = zoom == 0 ? min(available.width / CGFloat(animation.width), available.height / CGFloat(animation.height)) : CGFloat(zoom) / 100
            let size = CGSize(width: max(1, CGFloat(animation.width) * factor), height: max(1, CGFloat(animation.height) * factor))
            ScrollView([.horizontal, .vertical]) {
                ZStack {
                    Checkerboard()
                    DrawingCanvas(frame: frame, animation: canvasSettings, previous: previousDrawingFrame, session: drawingSession, change: { commitDrawing($0, for: frame.id) }, textAt: { point in
                        openText(DrawingObject(kind: .text, points: [point], style: drawingSession.style), frameID: frame.id, existing: false)
                    }, editText: { openText($0, frameID: frame.id, existing: true) })
                }
                .frame(width: size.width, height: size.height)
                .overlay(Rectangle().strokeBorder(EditorTheme.divider).allowsHitTesting(false))
                .frame(minWidth: available.width, minHeight: available.height)
                .padding(24)
            }
        }
    }

    private func startDrawing() {
        stop()
        drawingSession.selectedID = nil
        drawingMode = true
    }

    private func endDrawing() {
        drawingMode = false
        drawingSession.selectedID = nil
    }

    private func focusDrawing(_ id: UUID) {
        stop()
        current = id
        selection = [id]
        anchor = id
        startDrawing()
    }

    private func addDrawingCanvas() {
        if frames.isEmpty { showNewCanvas = true; return }
        var next = animation
        let id = next.insertCanvas(after: activeFrame?.id)
        document.animation = next
        focusDrawing(id)
        status = L10n.text("已新增繪圖幀")
    }

    private func fillDrawingCanvas(_ id: UUID) {
        var next = animation
        do {
            try next.fillBlankWithCanvas(id: id)
            document.animation = next
            focusDrawing(id)
            status = L10n.text("已建立繪圖畫布")
        } catch { self.error = error.localizedDescription }
    }

    private func commitDrawing(_ objects: [DrawingObject], for id: UUID) {
        guard activeFrame?.id == id else { return }
        var next = animation
        do {
            try next.setObjects(objects, for: id)
            if next != animation { document.animation = next }
        } catch { self.error = error.localizedDescription }
    }

    private func openText(_ object: DrawingObject, frameID: UUID, existing: Bool) {
        textTarget = TextDrawingTarget(frameID: frameID, object: object, existing: existing)
    }

    private var playbackControls: some View {
        VStack(spacing: 8) {
            Slider(value: Binding(get: { Double(index) }, set: { stop(); focus(at: Int($0.rounded())) }), in: 0...Double(max(1, frames.count - 1)), step: 1)
                .disabled(frames.count < 2)
                .accessibilityLabel(L10n.text("播放進度"))
            HStack(spacing: 14) {
                Text(L10n.text("%@ / %@ 幀", String(describing: index + 1), String(describing: frames.count)))
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer()
                transport("backward.end.fill", L10n.text("第一幀")) { stop(); focus(at: 0) }
                transport("backward.frame.fill", L10n.text("上一幀")) { stop(); focus(at: index - 1) }
                transport(playing ? "pause.fill" : "play.fill", playing ? L10n.text("暫停") : L10n.text("播放")) { playing ? stop() : play() }
                    .font(.title2)
                    .keyboardShortcut(.space, modifiers: [])
                    .disabled(hasBlanks)
                    .help(hasBlanks ? L10n.text("請先填入或刪除空白幀") : L10n.text("播放動畫"))
                transport("forward.frame.fill", L10n.text("下一幀")) { stop(); focus(at: index + 1) }
                transport("forward.end.fill", L10n.text("最後一幀")) { stop(); focus(at: frames.count - 1) }
                Spacer()
                Toggle(L10n.text("循環預覽"), isOn: $repeatPreview).toggleStyle(.checkbox)
                    .help(L10n.text("關閉時依匯出播放次數停止；若設定無限循環，則預覽一次。"))
            }
            HStack {
                Text(String(format: L10n.text("%.2f 秒 / %.2f 秒"), elapsed, animation.duration))
                Spacer()
                Text("\(animation.width) × \(animation.height) px")
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .padding(16)
        .background(EditorTheme.panel)
    }

    private var elapsed: Double {
        Double(frames.prefix(index).reduce(0) { $0 + animation.delay(for: $1) }) / 1000
    }

    private func transport(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 24, height: 24) }
            .buttonStyle(.plain)
            .help(title)
            .accessibilityLabel(title)
    }

    private var inspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(L10n.text("動畫設定")).font(.headline)
                VStack(alignment: .leading, spacing: 8) {
                    sectionTitle(L10n.text("播放時間"), "clock")
                    Picker(L10n.text("時間模式"), selection: setting(\.timing)) {
                        Text(L10n.text("逐幀時間")).tag(TimingMode.individual)
                        Text(L10n.text("固定 FPS")).tag(TimingMode.fixed)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    if animation.timing == .fixed {
                        HStack {
                            Text("FPS")
                            Spacer()
                            TextField("FPS", value: Binding(get: { animation.fps }, set: { value in mutate { $0.fps = value.isFinite ? min(100, max(0.002, value)) : 10 } }), format: .number.precision(.fractionLength(0...3)))
                                .multilineTextAlignment(.trailing)
                                .frame(width: 88)
                        }
                        Text(L10n.text("實際每幀 %@ ms", String(describing: activeFrame.map(animation.delay(for:)) ?? 100)))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    HStack {
                        Text(L10n.text("動畫長度"))
                        Spacer()
                        Text(String(format: L10n.text("%.2f 秒"), animation.duration)).monospacedDigit()
                    }
                }
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    sectionTitle(L10n.text("選取畫面"), "rectangle.stack")
                    if hasFrames {
                        Text(L10n.text("已選取 %@ 幀", String(describing: selectedIDs.count))).font(.caption).foregroundStyle(.secondary)
                        if animation.timing == .individual {
                            DurationField(value: frames.first(where: { selectedIDs.contains($0.id) })?.milliseconds ?? 100, mixed: Set(frames.filter { selectedIDs.contains($0.id) }.map(\.milliseconds)).count > 1) { milliseconds in
                                mutate { $0.setDuration(milliseconds, ids: selectedIDs) }
                            }
                            Text(L10n.text("GIF 以 10 ms 為時間單位。")).font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text(L10n.text("目前使用固定 FPS。")).foregroundStyle(.secondary).font(.caption)
                        }
                    } else {
                        Text(L10n.text("尚未選取畫面")).foregroundStyle(.secondary)
                    }
                }
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    sectionTitle(L10n.text("輸出尺寸"), "aspectratio")
                    HStack {
                        Text(L10n.text("寬度"))
                        Spacer()
                        TextField(L10n.text("寬度"), value: dimension(width: true), format: .number.grouping(.never))
                            .multilineTextAlignment(.trailing).frame(width: 76)
                        Text("px").foregroundStyle(.secondary)
                    }
                    HStack {
                        Text(L10n.text("高度"))
                        Spacer()
                        TextField(L10n.text("高度"), value: dimension(width: false), format: .number.grouping(.never))
                            .multilineTextAlignment(.trailing).frame(width: 76)
                        Text("px").foregroundStyle(.secondary)
                    }
                    Toggle(L10n.text("鎖定長寬比例"), isOn: $lockRatio)
                    HStack {
                        Text(L10n.text("縮放比例"))
                        Spacer()
                        TextField(L10n.text("縮放比例"), value: Binding(get: { Int((Double(animation.width) / Double(animation.originalWidth) * 100).rounded()) }, set: { value in
                            let factor = min(Double(GIFCore.Animation.maximumDimension) / Double(max(animation.originalWidth, animation.originalHeight)), Double(min(819200, max(1, value))) / 100)
                            mutate { $0.resize(width: Int((Double($0.originalWidth) * factor).rounded()), height: Int((Double($0.originalHeight) * factor).rounded())) }
                        }), format: .number.grouping(.never))
                        .multilineTextAlignment(.trailing).frame(width: 76)
                        Text("%").foregroundStyle(.secondary)
                    }
                    Picker(L10n.text("畫面適配"), selection: setting(\.fit)) {
                        Text(L10n.text("等比例置入")).tag(FitMode.contain)
                        Text(L10n.text("等比例填滿")).tag(FitMode.cover)
                        Text(L10n.text("拉伸")).tag(FitMode.stretch)
                    }
                    Picker(L10n.text("縮放品質"), selection: setting(\.resampling)) {
                        Text(L10n.text("平滑縮放")).tag(Resampling.smooth)
                        Text(L10n.text("像素保真")).tag(Resampling.pixel)
                    }
                    Toggle(L10n.text("透明背景"), isOn: Binding(get: { animation.background == nil }, set: { transparent in
                        mutate { $0.background = transparent ? nil : RGBA(red: 1, green: 1, blue: 1) }
                    }))
                    if let background = animation.background {
                        ColorPicker(L10n.text("背景顏色"), selection: Binding(get: { Color(cgColor: background.color) }, set: { color in
                            if let converted = NSColor(color).usingColorSpace(.sRGB) {
                                mutate { $0.background = RGBA(red: converted.redComponent, green: converted.greenComponent, blue: converted.blueComponent) }
                            }
                        }), supportsOpacity: false)
                    }
                }
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    sectionTitle(L10n.text("匯出循環"), "repeat")
                    Picker(L10n.text("播放方式"), selection: Binding(get: { animation.plays == 0 ? 0 : animation.plays == 1 ? 1 : 2 }, set: { value in
                        mutate { $0.plays = value == 2 ? 2 : value }
                    })) {
                        Text(L10n.text("無限循環")).tag(0)
                        Text(L10n.text("播放一次")).tag(1)
                        Text(L10n.text("指定次數")).tag(2)
                    }
                    if animation.plays > 1 {
                        HStack {
                            Text(L10n.text("總播放次數"))
                            Spacer()
                            TextField(L10n.text("次數"), value: Binding(get: { animation.plays }, set: { n in mutate { $0.plays = min(65536, max(2, n)) } }), format: .number.grouping(.never))
                                .frame(width: 76)
                        }
                    }
                }

            }
            .padding(16)
            .disabled(!hasFrames)
        }
        .background(EditorTheme.panel)
    }

    private func sectionTitle(_ title: String, _ icon: String) -> some View {
        Label(title, systemImage: icon).font(.subheadline.weight(.semibold))
    }

    private func setting<T>(_ path: WritableKeyPath<GIFCore.Animation, T>) -> Binding<T> {
        Binding(get: { animation[keyPath: path] }, set: { value in mutate { $0[keyPath: path] = value } })
    }

    private func dimension(width: Bool) -> Binding<Int> {
        Binding(get: { width ? animation.width : animation.height }, set: { value in
            let number = min(GIFCore.Animation.maximumDimension, max(1, value))
            mutate { a in
                let ratio = Double(a.width) / Double(a.height)
                if width {
                    let adjustedWidth = lockRatio ? min(number, max(1, Int((Double(GIFCore.Animation.maximumDimension) * ratio).rounded()))) : number
                    a.resize(width: adjustedWidth, height: lockRatio ? Int((Double(adjustedWidth) / ratio).rounded()) : a.height)
                } else {
                    let adjustedHeight = lockRatio ? min(number, max(1, Int((Double(GIFCore.Animation.maximumDimension) / ratio).rounded()))) : number
                    a.resize(width: lockRatio ? Int((Double(adjustedHeight) * ratio).rounded()) : a.width, height: adjustedHeight)
                }
            }
        })
    }

    private var timeline: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(L10n.text("畫面序列")).font(.headline)
                Text(L10n.text("%@ 幀", String(describing: frames.count))).foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                Button { chooseFiles(.insert) } label: { Label(L10n.text("插入"), systemImage: "plus") }
                Button { addDrawingCanvas() } label: { Label(L10n.text("新增畫布"), systemImage: "paintbrush.pointed") }
                Button { insertBlank(after: activeFrame?.id) } label: { Label(L10n.text("空白幀"), systemImage: "rectangle.dashed") }
                    .help(L10n.text("在目前畫面後插入空白幀"))
                    .accessibilityLabel(L10n.text("插入空白幀"))
                Button { mutate { selection = $0.duplicate(ids: selectedIDs) }; current = frames.first(where: { selection.contains($0.id) })?.id } label: { Label(L10n.text("複製"), systemImage: "plus.square.on.square") }
                    .disabled(!hasFrames)
                Button { let ids = selectedIDs; mutate { $0.frames.removeAll { ids.contains($0.id) } } } label: { Label(L10n.text("刪除"), systemImage: "trash") }
                    .disabled(!hasFrames)
                Menu {
                    Button(L10n.text("反轉全部")) { mutate { $0.reverse(ids: []) } }
                    Button(L10n.text("反轉選取")) { let ids = selectedIDs; mutate { $0.reverse(ids: ids) } }
                        .disabled(selectedIDs.count < 2)
                } label: { Label(L10n.text("反轉"), systemImage: "arrow.left.arrow.right") }
                .fixedSize()
                .disabled(frames.count < 2)
                Divider().frame(height: 20)
                Button { grid.toggle() } label: { Image(systemName: grid ? "film" : "square.grid.2x2") }
                    .help(grid ? L10n.text("序列檢視") : L10n.text("網格檢視"))
                Slider(value: $thumbSize, in: 56...128).frame(width: 72)
                    .accessibilityLabel(L10n.text("縮圖大小"))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            Divider()
            if frames.isEmpty {
                Text(L10n.text("加入圖片後，即可拖曳縮圖調整播放順序。"))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                TimelineSequence(
                    frames: frames,
                    canvas: canvasSettings,
                    selected: selection,
                    active: activeFrame?.id,
                    size: thumbSize,
                    grid: grid,
                    delay: animation.delay(for:),
                    select: select,
                    begin: { id in
                        stop()
                        if !selection.contains(id) { selection = [id] }
                        current = id
                        anchor = id
                    },
                    commit: { ids, target in mutate { $0.move(ids: ids, before: target) } },
                    moveOne: { id, direction in moveOne(id, direction: direction) },
                    export: { id in endDrawing(); stop(); current = id; selection = [id]; showPNGExport = true },
                    insert: { chooseFiles(.insert) },
                    insertBlank: { id in insertBlank(after: id) },
                    fillBlank: importIntoBlank,
                    generateBlank: openAI,
                    redraw: openRedraw,
                    canGenerateBlank: { animation.references(for: $0) != nil }
                )
            }
        }
        .background(EditorTheme.panel)
    }

    private var statusBar: some View {
        HStack {
            Text(hasBlanks ? L10n.text("%@ 個空白幀 · 填入圖片、手繪或 AI 補幀後即可播放及匯出 GIF", String(describing: animation.blankCount)) : (status.isEmpty ? L10n.text("拖曳畫面排序 · ⌘ 或 ⇧ 多選") : status))
                .lineLimit(1).truncationMode(.middle)
            Spacer()
            if hasFrames { Text(L10n.text("%@ 個已選取", String(describing: selectedIDs.count))) }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
    }

    private func mutate(_ action: (inout GIFCore.Animation) -> Void) {
        stop()
        var next = animation
        action(&next)
        if next != animation { document.animation = next }
    }

    private func moveOne(_ id: UUID, direction: Int) {
        guard let i = frames.firstIndex(where: { $0.id == id }) else { return }
        let next = i + direction
        guard frames.indices.contains(next) else { return }
        mutate { $0.frames.swapAt(i, next) }
    }

    private func reconcileSelection() {
        let valid = Set(frames.map(\.id))
        selection.formIntersection(valid)
        if current.map({ !valid.contains($0) }) ?? true { current = frames.first?.id }
        if selection.isEmpty, let current { selection = [current] }
    }

    private func focus(at index: Int) {
        guard !frames.isEmpty else { return }
        current = frames[min(frames.count - 1, max(0, index))].id
        if let current { selection = [current]; anchor = current }
    }

    private func select(_ id: UUID) {
        stop()
        let modifiers = NSEvent.modifierFlags
        if modifiers.contains(.shift), let anchor, let a = frames.firstIndex(where: { $0.id == anchor }), let b = frames.firstIndex(where: { $0.id == id }) {
            selection = Set(frames[min(a, b)...max(a, b)].map(\.id))
        } else if modifiers.contains(.command) {
            if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
            anchor = id
        } else {
            selection = [id]
            anchor = id
        }
        if selection.isEmpty { selection = [id] }
        current = selection.contains(id) ? id : frames.first(where: { selection.contains($0.id) })?.id
    }

    private func updatePreview() {
        previewTask?.cancel()
        guard !isDrawing, let frame = activeFrame, !frame.isBlank else { previewImage = nil; return }
        let snapshot = canvasSettings
        previewTask = Task {
            do {
                let rendered = try await Task.detached(priority: .userInitiated) { try ImageCodec.render(frame, using: snapshot) }.value
                guard !Task.isCancelled else { return }
                previewImage = rendered
            } catch {
                guard !Task.isCancelled else { return }
                previewImage = nil
                self.error = error.localizedDescription
            }
        }
    }

    private func play() {
        guard hasFrames, !hasBlanks else { return }
        endDrawing()
        stop()
        if index == frames.count - 1 { focus(at: 0) }
        playing = true
        playback = Task {
            var completed = 0
            while !Task.isCancelled, let frame = activeFrame {
                let milliseconds = animation.delay(for: frame)
                do { try await Task.sleep(for: .milliseconds(milliseconds)) } catch { return }
                guard !Task.isCancelled else { return }
                if index == frames.count - 1 {
                    completed += 1
                    if !repeatPreview && completed >= max(1, animation.plays) { playing = false; if let current { selection = [current] }; return }
                    current = frames.first?.id
                } else { current = frames[index + 1].id }
            }
            playing = false
        }
    }

    private func stop() {
        if playing, let current { selection = [current] }
        playback?.cancel()
        playback = nil
        playing = false
    }

    private func insertBlank(after id: UUID?) {
        var next = animation
        let blank = next.insertBlank(after: id)
        stop()
        document.animation = next
        current = blank
        selection = [blank]
        anchor = blank
        status = L10n.text("已插入空白幀")
    }

    private func openAI(_ id: UUID) {
        stop()
        guard let references = animation.references(for: id) else {
            error = L10n.text("AI 補幀需要前後相鄰各一張已填入的影格。")
            return
        }
        endDrawing()
        current = id
        selection = [id]
        aiTarget = AIFrameTarget(id: id, references: references, animation: animation)
    }

    private func openRedraw(_ id: UUID) {
        guard let references = animation.redrawReferences(for: id) else { return }
        stop()
        endDrawing()
        current = id
        selection = [id]
        anchor = id
        redrawTarget = AIRedrawTarget(id: id, references: references, animation: animation)
    }

    private func fillBlank(_ id: UUID, image: Data, name: String) throws {
        var next = animation
        if !hasImages {
            let decoded = try ImageCodec.image(image)
            next.originalWidth = decoded.width
            next.originalHeight = decoded.height
            next.resize(width: decoded.width, height: decoded.height)
        }
        try next.fillBlank(id: id, image: image, name: name)
        stop()
        document.animation = next
        current = id
        selection = [id]
        anchor = id
        status = L10n.text("已填入影格")
    }

    private func importIntoBlank(_ id: UUID) {
        guard !busy, frames.contains(where: { $0.id == id && $0.isBlank }) else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .webP, .heic, .tiff]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = L10n.text("選擇要填入空白幀的圖片")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        stop()
        busy = true
        let worker = Task.detached(priority: .userInitiated) { try ImageCodec.read([url]) }
        work = Task {
            defer { busy = false; work = nil }
            do {
                let incoming = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
                try Task.checkCancellation()
                guard let frame = incoming.frames.first else { throw CodecError.empty }
                try fillBlank(id, image: frame.png, name: frame.name)
                sourceURLs.insert(url.standardizedFileURL.resolvingSymlinksInPath())
            } catch is CancellationError { status = L10n.text("已取消匯入") }
            catch { self.error = error.localizedDescription }
        }
    }

    private func requestReplace() {
        if hasFrames { confirmReplace = true } else { chooseFiles(.replace) }
    }

    private func chooseFiles(_ mode: ImportAction) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.gif, .png, .jpeg, .webP, .heic, .tiff]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = L10n.text("選擇 GIF 或圖片檔案")
        if panel.runModal() == .OK { importFiles(panel.urls, mode: mode) }
    }

    private func importFiles(_ urls: [URL], mode: ImportAction) {
        guard !busy, !urls.isEmpty else { return }
        let replacing = mode == .replace || frames.isEmpty
        stop()
        busy = true
        let worker = Task.detached(priority: .userInitiated) { try ImageCodec.read(urls) }
        work = Task {
            defer { busy = false; work = nil }
            do {
                let incoming = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
                try Task.checkCancellation()
                if replacing {
                    endDrawing()
                    document.animation = incoming
                } else {
                    let position = min(index + 1, frames.count)
                    mutate { $0.frames.insert(contentsOf: incoming.frames, at: position) }
                }
                sourceURLs.formUnion(urls.map { $0.standardizedFileURL.resolvingSymlinksInPath() })
                current = incoming.frames.first?.id
                selection = replacing ? Set(current.map { [$0] } ?? []) : Set(incoming.frames.map(\.id))
                anchor = current
                status = L10n.text("已加入 %@ 幀", String(describing: incoming.frames.count))
            } catch is CancellationError {
                status = L10n.text("已取消匯入")
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func receiveFiles(_ providers: [NSItemProvider]) -> Bool {
        guard !busy else { return false }
        let acceptable = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !acceptable.isEmpty else { return false }
        Task {
            var urls: [URL] = []
            for provider in acceptable {
                if let value = try? await provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) {
                    if let url = value as? URL { urls.append(url) }
                    else if let data = value as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) { urls.append(url) }
                    else if let string = value as? String, let url = URL(string: string), url.isFileURL { urls.append(url) }
                }
            }
            guard urls.count == acceptable.count else { error = L10n.text("無法讀取拖曳的檔案，請使用選檔按鈕重試。"); return }
            importFiles(urls, mode: .insert)
        }
        return true
    }
}

struct Checkerboard: View {
    private static let pattern: CGImage? = {
        guard let context = CGContext(data: nil, width: 20, height: 20, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 0.86, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        context.setFillColor(CGColor(gray: 0.96, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
        context.fill(CGRect(x: 10, y: 10, width: 10, height: 10))
        return context.makeImage()
    }()

    var body: some View {
        Group {
            if let pattern = Self.pattern {
                Rectangle().fill(ImagePaint(image: Image(decorative: pattern, scale: 1), scale: 1))
            } else {
                Rectangle().fill(Color(white: 0.9))
            }
        }
        .accessibilityHidden(true)
    }
}

private struct TileRenderKey: Equatable {
    let frame: Frame
    let canvas: GIFCore.Animation
}

struct FrameTile: View {
    let frame: Frame
    let canvas: GIFCore.Animation
    let number: Int
    let delay: Int
    let size: Double
    let selected: Bool
    let active: Bool
    @State private var thumbnail: NSImage?

    var body: some View {
        VStack(spacing: 5) {
            ZStack {
                Checkerboard()
                if frame.isBlank {
                    VStack(spacing: 5) {
                        Image(systemName: "rectangle.dashed").font(.title2)
                        Text(L10n.text("空白幀")).font(.caption2.weight(.medium))
                    }
                    .foregroundStyle(EditorTheme.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(EditorTheme.panel)
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(EditorTheme.accent.opacity(0.65), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
                } else if let thumbnail {
                    Image(nsImage: thumbnail).resizable().interpolation(.none).scaledToFit()
                }
                if frame.hasDrawingContent {
                    Image(systemName: "pencil").font(.caption2)
                        .padding(4).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 4))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(4)
                }
                if active {
                    Image(systemName: "play.fill").font(.caption2)
                        .padding(4).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 4))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(4)
                }
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: 5))
            HStack(spacing: 3) {
                Text(String(format: "%03d", number)).fontWeight(.semibold)
                Spacer(minLength: 0)
                Text("\(delay)ms").foregroundStyle(.secondary)
            }
            .font(.caption2.monospacedDigit())
            .frame(width: size)
        }
        .padding(6)
        .background(selected ? EditorTheme.accent.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? EditorTheme.accent : EditorTheme.divider, lineWidth: selected ? 2 : 1))
        .accessibilityLabel(L10n.text("第 %@ 幀，%@ 毫秒%@", String(describing: number), String(describing: delay), String(describing: frame.isDrawingCanvas ? L10n.text("，繪圖幀") : frame.isBlank ? L10n.text("，空白幀") : "")))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .task(id: TileRenderKey(frame: frame, canvas: canvas)) {
            guard !frame.isBlank else { thumbnail = nil; return }
            let rendered = await Task.detached(priority: .utility) { try? ImageCodec.thumbnail(frame, using: canvas, maximum: 240) }.value
            guard !Task.isCancelled else { return }
            thumbnail = rendered.map { NSImage(cgImage: $0, size: .zero) }
        }
    }
}

struct DurationField: View {
    let value: Int
    let mixed: Bool
    let apply: (Int) -> Void
    @State private var text = ""

    var body: some View {
        HStack {
            Text(L10n.text("顯示時間"))
            Spacer()
            TextField(mixed ? L10n.text("多種") : L10n.text("時間"), text: $text)
                .multilineTextAlignment(.trailing)
                .frame(width: 76)
                .onSubmit { commit() }
            Text("ms").foregroundStyle(.secondary)
            Button(L10n.text("套用")) { commit() }.disabled(Int(text) == nil)
        }
        .onAppear { reset() }
        .onChange(of: value) { _, _ in reset() }
        .onChange(of: mixed) { _, _ in reset() }
    }

    private func reset() { text = mixed ? "" : String(value) }
    private func commit() { if let n = Int(text) { apply(n); reset() } }
}
