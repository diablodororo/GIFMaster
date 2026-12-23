import SwiftUI
import Security
import GIFCore

struct KeychainFailure: LocalizedError {
    let code: OSStatus
    var errorDescription: String? { L10n.text("無法存取 macOS 鑰匙圈（%@）。", String(describing: code)) }
}

enum AIKeychain {
    private static let service = (Bundle.main.bundleIdentifier ?? "com.gifmaster.app.dev") + ".ai"

    private static func query(_ provider: AIProvider) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: provider.rawValue]
    }

    static func read(_ provider: AIProvider) throws -> String? {
        var request = query(provider)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainFailure(code: status) }
        guard let data = result as? Data, let value = String(data: data, encoding: .utf8) else { throw KeychainFailure(code: errSecDecode) }
        return value
    }

    static func save(_ key: String, provider: AIProvider) throws {
        let value = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        let data = Data(value.utf8)
        let status = SecItemUpdate(query(provider) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw KeychainFailure(code: status) }
        var attributes = query(provider)
        attributes[kSecValueData as String] = data
        let added = SecItemAdd(attributes as CFDictionary, nil)
        guard added == errSecSuccess else { throw KeychainFailure(code: added) }
    }

    static func remove(_ provider: AIProvider) throws {
        let status = SecItemDelete(query(provider) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainFailure(code: status) }
    }
}

struct AISettingsView: View {
    @AppStorage(L10n.preferenceKey) private var language = "system"
    @AppStorage("aiImageModel") private var model = AIImageModel.sunburst.rawValue
    @AppStorage("aiInbetweenPrompt") private var prompt = AIInbetween.defaultPromptTemplate
    @AppStorage("aiRedrawPrompt") private var redrawPrompt = AIRedraw.defaultPromptTemplate

    var body: some View {
        Form {
            Section(L10n.text("介面語言")) {
                Picker(L10n.text("介面語言"), selection: $language) {
                    Text(L10n.text("跟隨系統")).tag("system")
                    Text("English").tag("en")
                    Text(verbatim: "繁體中文").tag("zh-Hant")
                }
                Text(L10n.text("重新開啟 GIFMaster 後套用。")).font(.caption).foregroundStyle(.secondary)
            }
            Section(L10n.text("預設生圖模型")) {
                Picker(L10n.text("模型"), selection: $model) {
                    ForEach(AIImageModel.allCases, id: \.rawValue) { item in
                        Text("\(item.provider.title) · \(item.title)").tag(item.rawValue)
                    }
                }
                Text(L10n.text("每次補幀或重繪前都可以另外選擇模型。")).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(AIProvider.allCases, id: \.self) { provider in
                APIKeyField(provider: provider)
            }
            Section(L10n.text("預設補幀提示詞")) {
                TextEditor(text: $prompt)
                    .font(.system(size: 13))
                    .frame(minHeight: 200)
                    .accessibilityLabel(L10n.text("預設補幀提示詞"))
                Text(L10n.text("兩種生圖服務共用此提示詞，修改後自動儲存。每次補幀輸入的動作說明仍會附加在末尾。"))
                    .font(.caption).foregroundStyle(.secondary)
                Text(L10n.text("可使用 {width}、{height} 代表參考畫布的寬與高。"))
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    if prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(L10n.text("留白時使用原始預設提示詞。"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(L10n.text("恢復預設提示詞")) { prompt = AIInbetween.defaultPromptTemplate }
                        .disabled(prompt == AIInbetween.defaultPromptTemplate)
                }
            }
            Section(L10n.text("預設重繪提示詞")) {
                TextEditor(text: $redrawPrompt)
                    .font(.system(size: 13))
                    .frame(minHeight: 160)
                    .accessibilityLabel(L10n.text("預設重繪提示詞"))
                Text(L10n.text("重繪提示詞獨立於補幀，修改後自動儲存。可使用 {width}、{height}，留白時使用原始預設。"))
                    .font(.caption).foregroundStyle(.secondary)
                Button(L10n.text("恢復預設重繪提示詞")) { redrawPrompt = AIRedraw.defaultPromptTemplate }
                    .disabled(redrawPrompt == AIRedraw.defaultPromptTemplate)
            }
            Section {
                Text(L10n.text("API key 儲存在這台 Mac 的鑰匙圈，不寫入 GIFMaster 專案。只有按下生成時，才會將視窗中選用的參考影格及生成說明送到所選服務。API 可能依使用量收費，與 ChatGPT 或 Gemini 訂閱分開。"))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 640, height: 680)
        .padding(14)
    }
}

private struct APIKeyField: View {
    let provider: AIProvider
    @State private var input = ""
    @State private var saved = false
    @State private var failure: String?

    var body: some View {
        Section(provider.title) {
            HStack {
                SecureField(saved ? L10n.text("輸入新 key 以替換") : L10n.text("輸入 API key"), text: $input)
                    .onSubmit { save() }
                Button(L10n.text("儲存")) { save() }
                    .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            HStack {
                Label(saved ? L10n.text("已儲存 key") : L10n.text("尚未設定"), systemImage: saved ? "checkmark.circle.fill" : "key")
                    .foregroundStyle(saved ? Color.green : .secondary)
                Spacer()
                if saved {
                    Button(L10n.text("移除 key"), role: .destructive) { remove() }
                }
                if provider == .openAI {
                    Link(L10n.text("取得 API key"), destination: URL(string: "https://platform.openai.com/api-keys")!)
                } else {
                    Link(L10n.text("取得 API key"), destination: URL(string: "https://aistudio.google.com/apikey")!)
                }
            }
            if let failure { Text(failure).font(.caption).foregroundStyle(.red) }
        }
        .onAppear { refresh() }
    }

    private func refresh() {
        do { saved = try AIKeychain.read(provider) != nil; failure = nil }
        catch { failure = error.localizedDescription }
    }

    private func save() {
        do {
            try AIKeychain.save(input, provider: provider)
            input = ""
            refresh()
        } catch { failure = error.localizedDescription }
    }

    private func remove() {
        do { try AIKeychain.remove(provider); input = ""; refresh() }
        catch { failure = error.localizedDescription }
    }
}
