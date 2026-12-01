import SwiftUI
import AppKit
import GIFCore

enum DrawingTool: String, CaseIterable {
    case select, brush, line, text, erase

    var title: String {
        switch self {
        case .select: L10n.text("選取")
        case .brush: L10n.text("畫筆")
        case .line: L10n.text("直線")
        case .text: L10n.text("文字")
        case .erase: L10n.text("橡皮擦")
        }
    }

    var icon: String {
        switch self {
        case .select: "cursorarrow"
        case .brush: "paintbrush.pointed"
        case .line: "line.diagonal"
        case .text: "textformat"
        case .erase: "eraser"
        }
    }

    var hint: String {
        switch self {
        case .select: L10n.text("點選新增內容，拖曳移動；雙擊文字可編輯。")
        case .brush: L10n.text("在畫布上按住並拖曳，放開完成一筆。")
        case .line: L10n.text("拖曳畫直線，按住 Shift 限制角度。")
        case .text: L10n.text("點擊畫布輸入文字；可再次選取修改。")
        case .erase: L10n.text("拖過筆畫即可移除整筆，不會擦掉底圖或文字。")
        }
    }
}

@MainActor
final class DrawingSession: ObservableObject {
    @Published var tool: DrawingTool = .brush
    @Published var style = DrawingStyle()
    @Published var selectedID: UUID?
    @Published var onion = false
    @Published var onionOpacity = 0.25

    func choose(_ tool: DrawingTool) {
        self.tool = tool
        selectedID = nil
    }
}

struct TextDrawingTarget: Identifiable {
    let id = UUID()
    let frameID: UUID
    var object: DrawingObject
    let existing: Bool
}

struct DrawingTextSheet: View {
    let target: TextDrawingTarget
    let apply: (DrawingObject) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(target.existing ? L10n.text("編輯文字") : L10n.text("新增文字")).font(.title2.weight(.semibold))
            TextEditor(text: $text)
                .font(.body)
                .focused($focused)
                .frame(minHeight: 120)
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(EditorTheme.panel, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(EditorTheme.divider))
                .accessibilityLabel(L10n.text("文字內容"))
            HStack {
                Button(L10n.text("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(L10n.text("完成文字")) {
                    var object = target.object
                    object.text = text
                    apply(object)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear { text = target.object.text; focused = true }
    }
}

struct NewCanvasSheet: View {
    let create: (Int, Int, RGBA?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var width = 512
    @State private var height = 512
    @State private var transparent = true
    @State private var background = Color.white

    private var valid: Bool { (1...GIFCore.Animation.maximumDimension).contains(width) && (1...GIFCore.Animation.maximumDimension).contains(height) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(L10n.text("新建繪圖畫布"), systemImage: "paintbrush.pointed").font(.title2.weight(.semibold))
            Grid(alignment: .leading, verticalSpacing: 12) {
                GridRow {
                    Text(L10n.text("寬度"))
                    TextField(L10n.text("寬度"), value: $width, format: .number.grouping(.never)).frame(width: 95)
                    Text("px")
                }
                GridRow {
                    Text(L10n.text("高度"))
                    TextField(L10n.text("高度"), value: $height, format: .number.grouping(.never)).frame(width: 95)
                    Text("px")
                }
            }
            Toggle(L10n.text("透明背景"), isOn: $transparent)
            if !transparent { ColorPicker(L10n.text("背景顏色"), selection: $background, supportsOpacity: false) }
            Text(L10n.text("預設 10 FPS，可隨時在動畫設定中調整。")).font(.caption).foregroundStyle(.secondary)
            if !valid { Text(L10n.text("寬與高必須為 1–8192 px。")).foregroundStyle(.red).font(.caption) }
            HStack {
                Button(L10n.text("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(L10n.text("建立畫布")) {
                    create(width, height, transparent ? nil : rgba(background))
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!valid)
            }
        }
        .padding(24)
        .frame(width: 360)
    }
}

private func rgba(_ color: Color) -> RGBA {
    let ns = NSColor(color).usingColorSpace(.sRGB) ?? .black
    return RGBA(red: ns.redComponent, green: ns.greenComponent, blue: ns.blueComponent, alpha: ns.alphaComponent)
}

struct DrawingInspector: View {
    @ObservedObject var session: DrawingSession
    let frame: Frame
    let change: ([DrawingObject]) -> Void
    let editText: (DrawingObject) -> Void

    private var selected: DrawingObject? { frame.objects.first { $0.id == session.selectedID } }
    private var editingObject: DrawingObject? { session.tool == .select ? selected : nil }
    private var style: DrawingStyle { editingObject?.style ?? session.style }
    private var textStyle: Bool { editingObject?.kind == .text || session.tool == .text }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Label(L10n.text("編輯屬性"), systemImage: "slider.horizontal.3").font(.headline)
                Text(session.tool.hint).font(.callout).foregroundStyle(.secondary)
                if session.tool != .erase && (session.tool != .select || editingObject != nil) {
                    VStack(alignment: .leading, spacing: 12) {
                        ColorPicker(L10n.text("顏色"), selection: Binding(get: { Color(cgColor: style.color.color) }, set: { value in update { $0.color = rgba(value) } }), supportsOpacity: false)
                        if textStyle {
                            Picker(L10n.text("字型"), selection: binding(\.fontName)) {
                                ForEach(fontNames, id: \.self) { Text($0).tag($0) }
                            }
                            HStack {
                                Text(L10n.text("字級"))
                                Spacer()
                                TextField(L10n.text("字級"), value: binding(\.fontSize), format: .number).frame(width: 75)
                                Text("px")
                            }
                            Toggle(L10n.text("粗體"), isOn: binding(\.bold))
                        } else {
                            HStack {
                                Text(L10n.text("線寬"))
                                Spacer()
                                TextField(L10n.text("線寬"), value: binding(\.lineWidth), format: .number).frame(width: 75)
                                Text("px")
                            }
                        }
                        HStack {
                            Text(L10n.text("不透明度"))
                            Slider(value: binding(\.opacity), in: 0...1)
                                .accessibilityLabel(L10n.text("不透明度"))
                            Text("\(Int(style.opacity * 100))%").monospacedDigit().frame(width: 42)
                        }
                    }
                    .padding(12)
                    .background(EditorTheme.panel, in: RoundedRectangle(cornerRadius: 8))
                }
                Divider()
                Label(L10n.text("描繪參考"), systemImage: "square.on.square").font(.headline)
                Toggle(L10n.text("洋蔥皮（前一幀）"), isOn: $session.onion)
                if session.onion {
                    HStack {
                        Text(L10n.text("參考透明度"))
                        Slider(value: $session.onionOpacity, in: 0.05...0.8)
                        Text("\(Int(session.onionOpacity * 100))%").monospacedDigit()
                    }
                    .font(.caption)
                }
                Divider()
                HStack {
                    Text(L10n.text("新增內容")).font(.headline)
                    Spacer()
                    Text(L10n.text("%@ 個", String(describing: frame.objects.count))).foregroundStyle(.secondary).font(.caption)
                }
                if !frame.objects.isEmpty {
                    Picker(L10n.text("選取物件"), selection: Binding<UUID?>(get: { session.selectedID }, set: { id in
                        session.choose(.select)
                        session.selectedID = id
                    })) {
                        Text(L10n.text("未選取")).tag(UUID?.none)
                        ForEach(Array(frame.objects.enumerated()), id: \.element.id) { index, object in
                            Text(objectTitle(object, index: index)).tag(Optional(object.id))
                        }
                    }
                }
                if let selected {
                    if selected.kind == .text { Button(L10n.text("編輯文字")) { editText(selected) } }
                    HStack {
                        Button(L10n.text("移至最上層")) { reorder(selected, top: true) }
                        Button(L10n.text("移至最下層")) { reorder(selected, top: false) }
                    }
                    Button(L10n.text("刪除選取物件"), role: .destructive) {
                        change(frame.objects.filter { $0.id != selected.id })
                        session.selectedID = nil
                    }
                } else {
                    Text(L10n.text("切換選取工具即可移動或修改物件。")).font(.caption).foregroundStyle(.secondary)
                }
                Button(L10n.text("清除新增內容"), role: .destructive) {
                    change([])
                    session.selectedID = nil
                }
                .disabled(frame.objects.isEmpty)
                Text(L10n.text("只影響目前影格，原始底圖不會被修改。")).font(.caption).foregroundStyle(.secondary)
            }
            .padding(16)
        }
        .background(EditorTheme.surface)
    }

    private var fontNames: [String] {
        let names = NSFontManager.shared.availableFontFamilies
        return names.contains(style.fontName) ? names : ([style.fontName] + names)
    }

    private func objectTitle(_ object: DrawingObject, index: Int) -> String {
        switch object.kind {
        case .stroke: L10n.text("%@. 筆畫", String(describing: index + 1))
        case .line: L10n.text("%@. 直線", String(describing: index + 1))
        case .text: L10n.text("%@. 文字 · %@", String(describing: index + 1), String(describing: object.text.prefix(18)))
        }
    }

    private func binding<T>(_ path: WritableKeyPath<DrawingStyle, T>) -> Binding<T> {
        Binding(get: { style[keyPath: path] }, set: { value in update { $0[keyPath: path] = value } })
    }

    private func update(_ mutation: (inout DrawingStyle) -> Void) {
        var next = style
        mutation(&next)
        guard next.lineWidth.isFinite, (0.1...8192).contains(next.lineWidth), next.fontSize.isFinite, (1...8192).contains(next.fontSize) else { return }
        if let editingObject {
            change(frame.objects.map { object in
                guard object.id == editingObject.id else { return object }
                var copy = object
                copy.style = next
                return copy
            })
        } else {
            session.style = next
        }
    }

    private func reorder(_ object: DrawingObject, top: Bool) {
        var objects = frame.objects.filter { $0.id != object.id }
        objects.insert(object, at: top ? objects.count : 0)
        change(objects)
    }
}

struct DrawingCanvas: NSViewRepresentable {
    let frame: Frame
    let animation: GIFCore.Animation
    let previous: Frame?
    @ObservedObject var session: DrawingSession
    let change: ([DrawingObject]) -> Void
    let textAt: (DrawingPoint) -> Void
    let editText: (DrawingObject) -> Void

    func makeNSView(context: Context) -> DrawingCanvasView {
        DrawingCanvasView()
    }

    func updateNSView(_ view: DrawingCanvasView, context: Context) {
        view.configure(frame: frame, animation: animation, previous: session.onion ? previous : nil, tool: session.tool, style: session.style, selection: session.selectedID, onionOpacity: session.onionOpacity)
        view.onChange = change
        view.onSelect = { session.selectedID = $0 }
        view.onText = textAt
        view.onEditText = editText
    }
}

@MainActor
final class DrawingCanvasView: NSView {
    private var frameData: Frame?
    private var animation = GIFCore.Animation()
    private var previousFrame: Frame?
    private var previousCanvas: GIFCore.Animation?
    private var base: CGImage?
    private var onion: CGImage?
    private var onionOpacity = 0.25
    private var tool: DrawingTool = .brush
    private var style = DrawingStyle()
    private var selection: UUID?
    private var draft: [DrawingObject]?
    private var gestureStart: DrawingPoint?
    private var lastPoint: DrawingPoint?
    private var movingID: UUID?
    private var strokeID: UUID?

    var onChange: ([DrawingObject]) -> Void = { _ in }
    var onSelect: (UUID?) -> Void = { _ in }
    var onText: (DrawingPoint) -> Void = { _ in }
    var onEditText: (DrawingObject) -> Void = { _ in }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(L10n.text("繪圖畫布"))
    }

    required init?(coder: NSCoder) { nil }

    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { false }

    func configure(frame: Frame, animation: GIFCore.Animation, previous: Frame?, tool: DrawingTool, style: DrawingStyle, selection: UUID?, onionOpacity: Double) {
        if frameData?.id != frame.id || frameData?.objects != frame.objects || self.tool != tool { cancelDraft() }
        if frameData?.png != frame.png || frameData?.isDrawingCanvas != frame.isDrawingCanvas {
            base = frame.isDrawingCanvas ? nil : try? ImageCodec.image(frame.png)
        }
        frameData = frame
        var canvas = animation
        canvas.frames = []
        self.animation = canvas
        if previousFrame != previous || previousCanvas != canvas {
            previousFrame = previous
            previousCanvas = canvas
            onion = previous.flatMap { try? ImageCodec.thumbnail($0, using: canvas, maximum: 1536) }
        }
        if self.tool != tool { window?.invalidateCursorRects(for: self) }
        self.tool = tool
        self.style = style
        self.selection = selection
        self.onionOpacity = onionOpacity
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let context = NSGraphicsContext.current?.cgContext, let frameData else { return }
        context.saveGState()
        context.clip(to: bounds)
        ImageCodec.drawBase(base, in: context, size: bounds.size, animation: animation)
        if let onion {
            context.saveGState()
            context.setAlpha(onionOpacity)
            context.interpolationQuality = animation.resampling == .pixel ? .none : .high
            context.draw(onion, in: bounds)
            context.restoreGState()
        }
        let objects = draft ?? frameData.objects
        DrawingRenderer.draw(objects, in: context, size: bounds.size, animation: animation)
        if tool == .select, let object = objects.first(where: { $0.id == selection }) {
            let rect = DrawingRenderer.bounds(of: object, size: bounds.size, animation: animation).insetBy(dx: -3, dy: -3)
            let flipped = CGRect(x: rect.minX, y: bounds.height - rect.maxY, width: rect.width, height: rect.height)
            context.setLineWidth(1.5)
            context.setStrokeColor(NSColor.white.cgColor)
            context.stroke(flipped)
            context.setStrokeColor(NSColor.systemTeal.cgColor)
            context.setLineDash(phase: 0, lengths: [4, 3])
            context.stroke(flipped)
        }
        context.restoreGState()
    }

    private func point(_ event: NSEvent) -> DrawingPoint {
        let p = convert(event.locationInWindow, from: nil)
        return DrawingPoint(x: p.x / max(1, bounds.width), y: (bounds.height - p.y) / max(1, bounds.height))
    }

    private func hit(_ p: DrawingPoint, objects: [DrawingObject]) -> DrawingObject? {
        objects.reversed().first { DrawingRenderer.hit($0, at: p.position(in: bounds.size), size: bounds.size, animation: animation) }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: tool == .text ? .iBeam : tool == .select ? .arrow : .crosshair)
    }

    override func mouseDown(with event: NSEvent) {
        guard let frameData else { return }
        window?.makeFirstResponder(self)
        cancelDraft()
        let p = point(event)
        gestureStart = p
        lastPoint = p
        switch tool {
        case .select:
            let object = hit(p, objects: frameData.objects)
            selection = object?.id
            onSelect(selection)
            if event.clickCount >= 2, let object, object.kind == .text {
                cancelDraft()
                onEditText(object)
                return
            }
            movingID = object?.id
            if movingID != nil { draft = frameData.objects }
        case .brush, .line:
            let object = DrawingObject(kind: tool == .brush ? .stroke : .line, points: tool == .brush ? [p] : [p, p], style: style)
            draft = frameData.objects + [object]
            strokeID = object.id
        case .erase:
            draft = frameData.objects
            erase(from: p, to: p)
        case .text:
            cancelDraft()
            onText(p)
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        updateGesture(event)
    }

    private func updateGesture(_ event: NSEvent) {
        guard let start = gestureStart, let frameData, var objects = draft else { return }
        let p = point(event)
        switch tool {
        case .select:
            if let movingID, let index = objects.firstIndex(where: { $0.id == movingID }), var original = frameData.objects.first(where: { $0.id == movingID }) {
                original.move(dx: p.x - start.x, dy: p.y - start.y)
                objects[index] = original
                draft = objects
            }
        case .brush, .line:
            if let strokeID, let index = objects.firstIndex(where: { $0.id == strokeID }) {
                if tool == .line {
                    let end = event.modifierFlags.contains(.shift) ? DrawingRenderer.snappedEndpoint(from: start, to: p, size: bounds.size) : p
                    objects[index].points = [start, end]
                } else if objects[index].points.last != p {
                    objects[index].points.append(p)
                }
                draft = objects
            }
        case .erase: erase(from: lastPoint ?? p, to: p)
        case .text: break
        }
        lastPoint = p
        needsDisplay = true
    }

    private func erase(from: DrawingPoint, to: DrawingPoint) {
        let a = from.position(in: bounds.size), b = to.position(in: bounds.size)
        let steps = max(1, Int(ceil(hypot(b.x - a.x, b.y - a.y) / 4)))
        draft = draft?.filter { object in
            guard object.kind != .text else { return true }
            return !(0...steps).contains { step in
                let t = CGFloat(step) / CGFloat(steps)
                let p = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
                return DrawingRenderer.hit(object, at: p, size: bounds.size, animation: animation, tolerance: 6)
            }
        }
    }

    override func mouseUp(with event: NSEvent) {
        updateGesture(event)
        let result = draft
        cancelDraft()
        if let result, result != frameData?.objects {
            onChange(result)
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            cancelDraft()
            selection = nil
            onSelect(nil)
        } else if (event.keyCode == 51 || event.keyCode == 117), let selection, let frameData, tool == .select {
            onChange(frameData.objects.filter { $0.id != selection })
            self.selection = nil
            onSelect(nil)
        } else {
            super.keyDown(with: event)
        }
    }

    private func cancelDraft() {
        draft = nil
        gestureStart = nil
        lastPoint = nil
        movingID = nil
        strokeID = nil
        needsDisplay = true
    }
}
