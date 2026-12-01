# GIFMaster

<img src="Resources/AppIcon.png" width="120" alt="GIFMaster 圖示">

**在 Mac 上逐格編輯、繪製與製作 GIF 動畫。** GIFMaster 是原生 macOS 編輯工具，支援手繪及選用的 AI 動畫生成。

[English](README.md) · 繁體中文

## 下載

前往 [GitHub Releases](https://github.com/diablodororo/GIFMaster/releases/latest) 下載最新版的 `GIFMaster-macOS.zip`，解壓縮後將 **GIFMaster.app** 拖入「應用程式」資料夾。

- macOS 14 或更新版本
- Universal App，包含 Apple Silicon 與 Intel Mac 執行檔
- 支援英文與繁體中文
- 使用本機臨時簽章，未經 Apple 公證。macOS 可能對下載的 App 顯示安全警告，開啟前請確認來源及發布內容；請勿關閉全系統的安全防護。

## 功能

- **逐格編輯**：匯入 GIF 或多張圖片、拖曳排序、複製、刪除、反轉與播放預覽。
- **播放設定與輸出**：逐幀時間、固定 FPS、解析度、縮放、循環次數，匯出 GIF 或單張、多張 PNG。
- **繪圖與文字**：自由畫筆、直線、可編輯文字、洋蔥皮參考，製作翻頁動畫或為原圖增加內容。
- **AI 補幀**：在兩張有內容的影格之間插入空白幀，生成中間動作。
- **AI 重繪**：將簡單草稿或既有圖片轉為完整圖像，可參考前一幀的畫風。
- **批次 AI**：選定多幀後一次啟動，依序生成，可停止、續跑未完成幀、比較候選圖並一次採用。
- **專案儲存**：以 `.gifmaster` 保留畫面、可編輯繪圖物件與動畫設定。

## 使用方式

1. 開啟 GIFMaster，選擇開啟 GIF、加入圖片或新建畫布。
2. 在下方序列選取與拖曳影格，按住 Command 或 Shift 可多選。
3. 在動畫設定調整播放速度、尺寸及循環方式。
4. 預覽後匯出 GIF 或 PNG，按 Command-S 可儲存專案繼續編輯。

### 選用 AI 功能

在「GIFMaster → 設定」輸入自己的 OpenAI 或 Google Gemini API key。選取有內容的影格使用 AI 重繪，或在相鄰的已填入影格之間插入空白幀使用 AI 補幀。多幀可透過主工具列「批次 AI」一次生成。候選圖未採用前不會修改專案。

API key 儲存在 macOS 鑰匙圈，不寫入專案。生成時會將選用的參考圖與提示詞傳送到所選服務，可能按使用量另外收費，即使停止等待仍可能收費。模型權限取決於服務帳號，AI 不保證動作、畫風與透明度一致。一般 GIF 編輯不需要 API key。

### 語言

預設跟隨 Mac 的 App 語言設定。在「GIFMaster → 設定 → 介面語言」可選 English、繁體中文或跟隨系統，關閉並重新開啟 App 後生效。系統原生選單與對話框遵循 macOS 的 App 語言設定。

## 從原始碼建置

需要 macOS 及 Xcode／Swift 6 工具鏈。

```sh
swift test
./scripts/build.sh
open dist/GIFMaster.app
```

Universal 版本：

```sh
./scripts/build.sh release dist/GIFMaster.app --universal
codesign --verify --strict dist/GIFMaster.app
```

使用 SwiftUI、AppKit、Core Graphics 與 ImageIO，無第三方執行期依賴。

詳細規格及驗證範圍請見 [SPEC.md](SPEC.md) 與 [開發及驗證紀錄](docs/DEVELOPMENT.md)。
