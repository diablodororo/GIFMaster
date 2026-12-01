import SwiftUI
import AppKit
import UniformTypeIdentifiers
import GIFCore

struct GIFExportView: View {
    let animation: GIFCore.Animation
    let sourceURLs: Set<URL>
    let onSaved: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var data: Data?
    @State private var progress = 0.0
    @State private var error: String?
    @State private var worker: Task<Data, Error>?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(L10n.text("匯出 GIF"), systemImage: "film")
                .font(.title2.weight(.semibold))
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 10) {
                row(L10n.text("解析度"), "\(animation.width) × \(animation.height) px")
                row(L10n.text("畫面數"), L10n.text("%@ 幀", String(describing: animation.frames.count)))
                row(L10n.text("動畫長度"), String(format: L10n.text("%.2f 秒"), animation.duration))
                row(L10n.text("播放時間"), animation.timing == .fixed ? "\(animation.fps.formatted()) FPS" : L10n.text("逐幀時間"))
                row(L10n.text("循環"), animation.plays == 0 ? L10n.text("無限循環") : L10n.text("%@ 次", String(describing: animation.plays)))
                row(L10n.text("色彩"), L10n.text("GIF 每幀最多 256 色"))
                row(L10n.text("檔案大小"), data.map { ByteCountFormatter.string(fromByteCount: Int64($0.count), countStyle: .file) } ?? L10n.text("計算中…"))
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(EditorTheme.panel, in: RoundedRectangle(cornerRadius: 8))
            Text(L10n.text("GIF 不支援半透明像素，部分色彩可能與原始圖片不同。"))
                .font(.caption).foregroundStyle(.secondary)
            if let error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                Button(L10n.text("重試")) { Task { await prepare() } }
            } else if data == nil {
                ProgressView(value: progress) { Text(L10n.text("正在產生 GIF…")) }
            }
            HStack {
                Spacer()
                Button(L10n.text("取消")) { worker?.cancel(); dismiss() }.keyboardShortcut(.cancelAction)
                Button(L10n.text("儲存 GIF…")) { save() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(data == nil)
            }
        }
        .padding(24)
        .frame(width: 420)
        .task { await prepare() }
        .onDisappear { worker?.cancel() }
    }

    private func row(_ title: String, _ value: String) -> some View {
        GridRow { Text(title).foregroundStyle(.secondary); Text(value).monospacedDigit() }
    }

    private func prepare() async {
        error = nil
        progress = 0
        let snapshot = animation
        let task = Task.detached(priority: .userInitiated) {
            try ImageCodec.gif(snapshot) { fraction in
                Task { @MainActor in progress = fraction }
            }
        }
        worker = task
        do { data = try await task.value }
        catch is CancellationError {}
        catch { self.error = error.localizedDescription }
    }

    private func save() {
        guard let data else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.gif]
        panel.nameFieldStringValue = "animation.gif"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard !sourceURLs.contains(url.standardizedFileURL.resolvingSymlinksInPath()), !FileManager.default.fileExists(atPath: url.path) else { error = L10n.text("請選擇不同的檔名，既有檔案不會被覆蓋。"); return }
        do {
            try data.write(to: url, options: .atomic)
            onSaved(L10n.text("已匯出 %@", String(describing: url.lastPathComponent)))
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

enum PNGScope: String, CaseIterable {
    case current, selected, all

    var title: String {
        switch self {
        case .current: L10n.text("目前畫面")
        case .selected: L10n.text("選取畫面")
        case .all: L10n.text("所有畫面")
        }
    }
}

struct PNGExportView: View {
    let animation: GIFCore.Animation
    let sourceURLs: Set<URL>
    let current: UUID?
    let selection: Set<UUID>
    let onSaved: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var scope: PNGScope = .current
    @State private var original = false
    @State private var folderName = "animation"
    @State private var error: String?
    @State private var busy = false
    @State private var worker: Task<Int, Error>?

    private var frames: [Frame] {
        switch scope {
        case .current: animation.frames.filter { $0.id == current }
        case .selected: animation.frames.filter { selection.contains($0.id) }
        case .all: animation.frames
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(L10n.text("匯出 PNG"), systemImage: "photo.on.rectangle").font(.title2.weight(.semibold))
            Picker(L10n.text("匯出範圍"), selection: $scope) {
                ForEach(PNGScope.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.radioGroup)
            Picker(L10n.text("圖片尺寸"), selection: $original) {
                Text(L10n.text("目前輸出尺寸（%@ × %@）", String(describing: animation.width), String(describing: animation.height))).tag(false)
                Text(L10n.text("各畫面原始尺寸")).tag(true)
            }
            .pickerStyle(.radioGroup)
            if original && frames.contains(where: \.hasDrawingContent) {
                Text(L10n.text("含繪圖或文字的畫面將使用原始專案畫布尺寸，保留全部新增內容。")).font(.caption).foregroundStyle(.secondary)
            }
            if frames.count > 1 {
                TextField(L10n.text("檔名前綴"), text: $folderName)
                Text(L10n.text("將建立新資料夾，按照播放順序儲存 PNG。"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if frames.contains(where: \.isBlank) {
                Text(L10n.text("此範圍含有空白幀，請先填入圖片，或選擇其他範圍。")).font(.caption).foregroundStyle(.secondary)
            }
            if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
            if busy { ProgressView(L10n.text("正在產生 PNG…")) }
            HStack {
                Text(L10n.text("%@ 張圖片", String(describing: frames.count))).foregroundStyle(.secondary)
                Spacer()
                Button(L10n.text("取消")) { worker?.cancel(); dismiss() }.keyboardShortcut(.cancelAction)
                Button(L10n.text("匯出…")) { export() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(busy || frames.isEmpty || frames.contains(where: \.isBlank) || (frames.count > 1 && !validName))
            }
        }
        .padding(24)
        .frame(width: 400)
        .onDisappear { worker?.cancel() }
    }

    private var validName: Bool {
        !folderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !folderName.contains("/") && !folderName.contains(":") && folderName != "." && folderName != ".."
    }

    private func export() {
        let selected = frames
        guard !selected.isEmpty, !selected.contains(where: \.isBlank) else { return }
        let single = selected.count == 1
        let destination: URL
        if single {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.png]
            panel.nameFieldStringValue = (selected.first?.name ?? "frame") + ".png"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            guard !sourceURLs.contains(url.standardizedFileURL.resolvingSymlinksInPath()), !FileManager.default.fileExists(atPath: url.path) else { error = L10n.text("請選擇不同的檔名，既有檔案不會被覆蓋。"); return }
            destination = url
        } else {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.canCreateDirectories = true
            panel.message = L10n.text("選擇 PNG 序列的儲存位置")
            guard panel.runModal() == .OK, let url = panel.url else { return }
            var folder = url.appendingPathComponent(folderName, isDirectory: true)
            var suffix = 2
            while FileManager.default.fileExists(atPath: folder.path) {
                folder = url.appendingPathComponent("\(folderName)-\(suffix)", isDirectory: true)
                suffix += 1
            }
            destination = folder
        }
        busy = true
        error = nil
        let snapshot = animation
        let useOriginal = original
        let prefix = folderName
        let task = Task.detached(priority: .userInitiated) {
            if single, let frame = selected.first {
                let data = try ImageCodec.pngData(frame, using: snapshot, original: useOriginal)
                try Task.checkCancellation()
                try data.write(to: destination, options: .withoutOverwriting)
            } else {
                let temporary = destination.deletingLastPathComponent().appendingPathComponent(".gifmaster-\(UUID().uuidString)", isDirectory: true)
                try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: false)
                do {
                    for (index, frame) in selected.enumerated() {
                        try Task.checkCancellation()
                        let data = try ImageCodec.pngData(frame, using: snapshot, original: useOriginal)
                        let name = String(format: "%@_%03d.png", prefix, index + 1)
                        try data.write(to: temporary.appendingPathComponent(name), options: .withoutOverwriting)
                    }
                    try Task.checkCancellation()
                    try FileManager.default.moveItem(at: temporary, to: destination)
                } catch {
                    try? FileManager.default.removeItem(at: temporary)
                    throw error
                }
            }
            return selected.count
        }
        worker = task
        Task {
            defer { busy = false; worker = nil }
            do {
                let count = try await task.value
                onSaved(L10n.text("已匯出 %@ 張 PNG", String(describing: count)))
                dismiss()
            } catch is CancellationError {}
            catch { self.error = error.localizedDescription }
        }
    }
}
