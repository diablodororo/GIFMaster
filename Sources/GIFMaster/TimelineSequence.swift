import SwiftUI
import AppKit
import GIFCore
import Combine

private struct TimelineContentOrigin: PreferenceKey {
    static let defaultValue = CGPoint.zero

    static func reduce(value: inout CGPoint, nextValue: () -> CGPoint) {
        value = nextValue()
    }
}

@MainActor
private final class TimelineScrollAccess: ObservableObject {
    weak var scrollView: NSScrollView?

    func scroll(by delta: CGFloat, grid: Bool) -> Bool {
        guard let scrollView, let document = scrollView.documentView else { return false }
        let clip = scrollView.contentView
        var origin = clip.bounds.origin
        let previous = origin
        if grid {
            origin.y += document.isFlipped ? delta : -delta
        } else {
            origin.x += delta
        }
        let constrained = clip.constrainBoundsRect(CGRect(origin: origin, size: clip.bounds.size)).origin
        guard constrained != previous else { return true }
        clip.scroll(to: constrained)
        scrollView.reflectScrolledClipView(clip)
        return true
    }
}

private struct TimelineScrollProbe: NSViewRepresentable {
    let access: TimelineScrollAccess

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        Task { @MainActor [weak view] in access.scrollView = view?.enclosingScrollView }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        if access.scrollView == nil {
            Task { @MainActor [weak view] in access.scrollView = view?.enclosingScrollView }
        }
    }
}

private struct TimelineMetrics {
    let viewport: CGSize
    let size: CGFloat
    let grid: Bool
    let padding: CGFloat = 12
    let spacing: CGFloat = 8

    var tileWidth: CGFloat { size + 12 }
    var tileHeight: CGFloat { size + 32 }
    var horizontalStep: CGFloat { tileWidth + spacing }
    var verticalStep: CGFloat { tileHeight + spacing }
    var columns: Int { grid ? max(1, Int((max(0, viewport.width - padding * 2) + spacing) / horizontalStep)) : 1 }

    func slot(at point: CGPoint) -> (index: Int, afterMidpoint: Bool) {
        let x = point.x - padding
        let y = point.y - padding
        let column = Int(floor(x / horizontalStep))
        if grid {
            let row = max(0, Int(floor(y / verticalStep)))
            let boundedColumn = min(columns - 1, max(0, column))
            return (row * columns + boundedColumn, x - CGFloat(boundedColumn) * horizontalStep > tileWidth / 2)
        }
        return (column, x - CGFloat(column) * horizontalStep > tileWidth / 2)
    }

    func tile(at point: CGPoint, count: Int) -> Int? {
        let x = point.x - padding
        let y = point.y - padding
        guard x >= 0, y >= 0 else { return nil }
        let column = Int(x / horizontalStep)
        let row = grid ? Int(y / verticalStep) : 0
        guard !grid || column < columns,
              x - CGFloat(column) * horizontalStep <= tileWidth,
              y - CGFloat(row) * verticalStep <= tileHeight else { return nil }
        let index = grid ? row * columns + column : column
        return (0..<count).contains(index) ? index : nil
    }

    func center(of index: Int) -> CGPoint {
        let column = grid ? index % columns : index
        let row = grid ? index / columns : 0
        return CGPoint(x: padding + CGFloat(column) * horizontalStep + tileWidth / 2,
                       y: padding + CGFloat(row) * verticalStep + tileHeight / 2)
    }

    func edgeVelocity(at point: CGPoint) -> CGFloat {
        let position = grid ? point.y : point.x
        let length = grid ? viewport.height : viewport.width
        let margin = min(56, length / 3)
        guard margin > 0 else { return 0 }
        if position < margin { return -min(20, max(2, 20 * (margin - position) / margin)) }
        if position > length - margin { return min(20, max(2, 20 * (position - length + margin) / margin)) }
        return 0
    }

    func accepts(_ point: CGPoint) -> Bool {
        (-24...viewport.width + 24).contains(point.x) &&
        (-24...viewport.height + 24).contains(point.y)
    }
}

struct TimelineSequence: View {
    let frames: [Frame]
    let canvas: GIFCore.Animation
    let selected: Set<UUID>
    let active: UUID?
    let size: CGFloat
    let grid: Bool
    let delay: (Frame) -> Int
    let select: (UUID) -> Void
    let begin: (UUID) -> Void
    let commit: (Set<UUID>, UUID?) -> Void
    let moveOne: (UUID, Int) -> Void
    let export: (UUID) -> Void
    let insert: () -> Void
    let insertBlank: (UUID?) -> Void
    let fillBlank: (UUID) -> Void
    let generateBlank: (UUID) -> Void
    let redraw: (UUID) -> Void
    let canGenerateBlank: (UUID) -> Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var scrollAccess = TimelineScrollAccess()
    @State private var origin = CGPoint.zero
    @State private var reorder: TimelineReorder?
    @State private var source: UUID?
    @State private var pointer = CGPoint.zero
    @State private var grabOffset = CGSize.zero
    @State private var cancelled = false
    @GestureState private var receivingDrag = false

    private let timer = Timer.publish(every: 0.025, on: .main, in: .common).autoconnect()
    private var order: [UUID] { frames.map(\.id) }
    private var displayed: [UUID] { reorder?.previewOrder ?? order }

    var body: some View {
        GeometryReader { geometry in
            let metrics = TimelineMetrics(viewport: geometry.size, size: size, grid: grid)
            ScrollViewReader { proxy in
                ScrollView(grid ? .vertical : .horizontal) {
                    Group {
                        if grid {
                            LazyVGrid(columns: Array(repeating: GridItem(.fixed(metrics.tileWidth), spacing: metrics.spacing), count: metrics.columns), alignment: .leading, spacing: metrics.spacing) {
                                tiles(metrics: metrics)
                                addTile(metrics: metrics)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            LazyHStack(alignment: .top, spacing: metrics.spacing) {
                                tiles(metrics: metrics)
                                addTile(metrics: metrics)
                            }
                            .frame(minWidth: max(0, geometry.size.width - 24), alignment: .leading)
                        }
                    }
                    .padding(metrics.padding)
                    .background {
                        GeometryReader { content in
                            Color.clear.preference(key: TimelineContentOrigin.self, value: content.frame(in: .named("timelineViewport")).origin)
                        }
                    }
                    .background(TimelineScrollProbe(access: scrollAccess))
                }
                .coordinateSpace(name: "timelineViewport")
                .onPreferenceChange(TimelineContentOrigin.self) { value in
                    origin = value
                    if reorder != nil { updateDestination(metrics: metrics) }
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 6, coordinateSpace: .named("timelineViewport"))
                        .updating($receivingDrag) { _, state, _ in state = true }
                        .onChanged { value in handleDrag(value, metrics: metrics) }
                        .onEnded { value in finishDrag(value, metrics: metrics) }
                )
                .onReceive(timer) { _ in
                    guard reorder != nil, metrics.accepts(pointer) else { return }
                    let speed = metrics.edgeVelocity(at: pointer)
                    guard speed != 0 else { return }
                    if !scrollAccess.scroll(by: speed, grid: grid) {
                        scrollFallback(proxy: proxy, metrics: metrics, speed: speed)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if let source, let frame = frames.first(where: { $0.id == source }), let reorder, metrics.accepts(pointer) {
                        FrameTile(frame: frame, canvas: canvas, number: (order.firstIndex(of: source) ?? 0) + 1, delay: delay(frame), size: size, selected: true, active: false)
                            .frame(width: metrics.tileWidth, height: metrics.tileHeight)
                            .overlay(alignment: .topTrailing) {
                                if reorder.moving.count > 1 {
                                    Text("\(reorder.moving.count)")
                                        .font(.caption.bold())
                                        .padding(6)
                                        .background(EditorTheme.accent, in: Circle())
                                        .foregroundStyle(.white)
                                }
                            }
                            .background(EditorTheme.panel, in: RoundedRectangle(cornerRadius: 8))
                            .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
                            .opacity(0.85)
                            .scaleEffect(0.78)
                            .position(x: pointer.x - grabOffset.width, y: pointer.y - grabOffset.height - 22)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .clipped()
            }
            .onChange(of: receivingDrag) { _, value in
                if !value {
                    Task { @MainActor in
                        if !receivingDrag { clearDrag() }
                    }
                }
            }
            .onChange(of: order) { _, _ in clearDrag() }
            .onChange(of: grid) { _, _ in clearDrag() }
            .onChange(of: size) { _, _ in clearDrag() }
            .onExitCommand {
                guard receivingDrag || reorder != nil else { return }
                cancelled = true
                clearDrag(keepCancelled: true)
            }
        }
    }

    private func tiles(metrics: TimelineMetrics) -> some View {
        let lookup = Dictionary(uniqueKeysWithValues: frames.map { ($0.id, $0) })
        let moving = Set(reorder?.moving ?? [])
        return ForEach(Array(displayed.enumerated()), id: \.element) { index, id in
            if let frame = lookup[id] {
                FrameTile(frame: frame, canvas: canvas, number: index + 1, delay: delay(frame), size: size, selected: selected.contains(id), active: active == id)
                    .frame(width: metrics.tileWidth, height: metrics.tileHeight, alignment: .top)
                    .opacity(moving.contains(id) ? 0 : 1)
                    .overlay {
                        if moving.contains(id) {
                            RoundedRectangle(cornerRadius: 8)
                                .fill(EditorTheme.accent.opacity(0.12))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 8)
                                        .strokeBorder(EditorTheme.accent, style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
                                }
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { if reorder == nil { select(id) } }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(L10n.text("第 %@ 幀，%@%@ 毫秒", String(describing: index + 1), String(describing: frame.isBlank ? L10n.text("空白幀，") : ""), String(describing: delay(frame))))
                    .accessibilityAddTraits(selected.contains(id) ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { select(id) }
                    .contextMenu {
                        Button(L10n.text("向左移動")) { moveOne(id, -1) }
                        Button(L10n.text("向右移動")) { moveOne(id, 1) }
                        Button(L10n.text("在後方插入空白幀")) { insertBlank(id) }
                        Divider()
                        if frame.isBlank {
                            Button(L10n.text("匯入圖片…")) { fillBlank(id) }
                            Button(L10n.text("AI 補幀…")) { generateBlank(id) }.disabled(!canGenerateBlank(id))
                        } else {
                            if frame.canRedraw { Button(L10n.text("AI 重繪…")) { redraw(id) } }
                            Button(L10n.text("匯出此畫面")) { export(id) }
                        }
                    }
                    .id(id)
            }
        }
    }

    private func addTile(metrics: TimelineMetrics) -> some View {
        Button(action: insert) {
            Image(systemName: "plus")
                .foregroundStyle(.secondary)
                .frame(width: 32, height: size)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .frame(width: metrics.tileWidth, height: metrics.tileHeight, alignment: .topLeading)
        .accessibilityLabel(L10n.text("加入畫面"))
    }

    private func handleDrag(_ value: DragGesture.Value, metrics: TimelineMetrics) {
        guard !cancelled else { return }
        pointer = value.location
        if reorder == nil {
            let start = CGPoint(x: value.startLocation.x - origin.x, y: value.startLocation.y - origin.y)
            guard let index = metrics.tile(at: start, count: order.count) else { cancelled = true; return }
            let id = order[index]
            guard let session = TimelineReorder(order: order, selected: selected, source: id) else { return }
            let center = metrics.center(of: index)
            grabOffset = CGSize(width: start.x - center.x, height: start.y - center.y)
            source = id
            reorder = session
            begin(id)
        }
        updateDestination(metrics: metrics)
    }

    private func updateDestination(metrics: TimelineMetrics) {
        guard var next = reorder, metrics.accepts(pointer) else { return }
        let contentPoint = CGPoint(x: pointer.x - origin.x, y: pointer.y - origin.y)
        let slot = metrics.slot(at: contentPoint)
        next.hover(slot: slot.index, afterMidpoint: slot.afterMidpoint)
        guard next != reorder else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) { reorder = next }
    }

    private func finishDrag(_ value: DragGesture.Value, metrics: TimelineMetrics) {
        pointer = value.location
        if !cancelled, metrics.accepts(pointer) {
            updateDestination(metrics: metrics)
            if let reorder, reorder.previewOrder != order {
                commit(Set(reorder.moving), reorder.target)
            }
        }
        clearDrag()
    }

    private func clearDrag(keepCancelled: Bool = false) {
        reorder = nil
        source = nil
        if !keepCancelled { cancelled = false }
    }

    private func scrollFallback(proxy: ScrollViewProxy, metrics: TimelineMetrics, speed: CGFloat) {
        let leading = grid ? -origin.y : -origin.x
        let far = leading + (grid ? metrics.viewport.height : metrics.viewport.width)
        let step = grid ? metrics.verticalStep : metrics.horizontalStep
        let edge = speed < 0 ? leading : far
        let line = max(0, Int(floor((edge - metrics.padding) / step)) + (speed < 0 ? -1 : 1))
        let index = min(displayed.count - 1, grid ? line * metrics.columns : line)
        guard displayed.indices.contains(index) else { return }
        withAnimation(reduceMotion ? nil : .linear(duration: 0.1)) {
            proxy.scrollTo(displayed[index], anchor: grid ? (speed < 0 ? .top : .bottom) : (speed < 0 ? .leading : .trailing))
        }
    }
}
