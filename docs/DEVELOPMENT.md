# GIFMaster — 開發與驗證紀錄

原生 macOS GIF 逐格編輯工具。開發版本 0.4.1，完整產品需求見 [SPEC.md](../SPEC.md)。

## 啟動

最低目標系統 macOS 14；目前用 Swift 6 語言模式及 Apple 原生 SwiftUI、AppKit、Core Graphics、ImageIO 開發，不需要第三方程式庫。

```sh
./scripts/build.sh
open "dist/GIFMaster Dev.app"
```

在 Xcode 中直接開啟此目錄的 `Package.swift` 可瀏覽原始碼。打包腳本會建立具備專屬圖示（`Resources/AppIcon.icns`，原圖為 `Resources/AppIcon.png`）、專案檔案類型註冊與本機臨時簽章的 .app；不是 Developer ID 公證版或 App Store 發布版本。

## 本機只保留正式版與開發版

| 指令 | 用途與產物 |
|---|---|
| `./scripts/build.sh` 或 `./scripts/build.sh dev` | 以最佳化設定建置並更新 `dist/GIFMaster Dev.app`。若要除錯，改用 `./scripts/build.sh debug` 更新同一路徑。 |
| `./scripts/build.sh verify` | 特殊驗證才使用。啟動暫存的 GIFMaster Verify，指令會等到 App 結束，隨後取消註冊並移除暫存目錄。 |
| `./scripts/build.sh release` | 建置正式識別碼的 Universal App，檢查簽章、架構與 ZIP 完整性，只更新 `dist/GIFMaster-macOS.zip`。不安裝、不上傳。 |
| `./scripts/build.sh check` | 獨立檢查本機產物與 Launch Services 註冊，建置及驗證成功時也會自動執行。 |

- 正式版 `/Applications/GIFMaster.app` 使用 `com.gifmaster.app`，Dev 與 Verify 分別加上 `.dev` 與 `.verify`。各自沿用自己的偏好設定，鑰匙圈服務名稱為識別碼加上 `.ai`。驗證結束不刪除設定或金鑰。非正式版以備選程式身分開啟專案，請用測試文件，避免同時編輯同一份專案。
- 請先儲存並退出舊 Dev，建置成功再開啟。不要用功能、日期或版本號另存 App，也不要並行執行打包。歷史版本以 Git 與已發布的 ZIP 保存。發布前如需保留上一包，請先將 ZIP 歸檔。
- 驗證結束前先儲存測試檔再正常退出。Ctrl-C、TERM 或 HUP 會中止驗證程序並清理，未儲存的測試編輯可能遺失。斷電或強制終止腳本可能留下 `.build/gifmaster-packaging/`，下次打包會停止並顯示路徑。先確認沒有執行中的建置或驗證，檢查是否有需要還原的 `previous`（上一次的 Dev），再清理該暫存目錄並重試。
- 檢查會掃描 `dist/`、`.build/` 的 App 和系統中 GIFMaster 的註冊路徑。出現額外項目或無法讀取註冊清單時會報錯。確認列出的路徑、用途和執行狀態後，只移除已確認的測試副本或其殘留註冊，再執行 `./scripts/build.sh check`。不要清空系統註冊資料庫或整個 `dist/`。

## 操作

- 啟動直接顯示編輯視窗；最後一個視窗關閉後 App 會正常退出，未儲存文件仍保有系統儲存提醒。

- 開啟 GIF 或加入多張圖片；圖片依檔名自然排序。
- 點選縮圖、按住 Command／Shift 多選，拖曳排序。拖曳過程會讓出插入空位，游標靠近序列或網格邊緣時自動捲動；放開才確認順序。右鍵選單亦可向左或向右移動畫面。
- 使用序列工具列「空白幀」，選取空白幀後可匯入單張圖片、以相鄰的前後幀使用 AI 補幀，或確認「開始繪圖」將其轉為合法繪圖幀。
- 從零開始時選擇「新建畫布」，設定尺寸和背景（預設 512 × 512、透明、10 FPS）；已匯入圖片或 GIF 則選取影格後按「編輯畫面」。
- 使用畫筆、直線（Shift 限定方向）、文字、選取及橡皮擦；右側調整樣式、重新編輯文字、移動疊放順序或清除新增內容。橡皮擦移除整筆線條，不修改原圖及文字。
- 製作翻頁動畫時可複製前幀或按「新增畫布」，開啟「洋蔥皮」以半透明方式參考上一幀。完全透明的繪圖幀也可以正常播放與匯出；洋蔥皮不會輸出。
- 在 GIFMaster → 設定輸入 OpenAI 或 Gemini API key（儲於 macOS 鑰匙圈），補幀時可選擇模型、補充動作說明並先檢查候選圖，再採用。每次生成可能收費；空白幀未填完時不會播放或匯出完整 GIF。
- 在設定的「預設補幀提示詞」可修改兩家服務共用的提示詞，自動保存、恢復預設；留白時使用原始預設。可用 `{width}`、`{height}` 代入參考畫布尺寸，單次動作說明仍附加於末尾。
- 選取有內容的影格（包括手繪草稿），按「AI 重繪…」或使用影格右鍵選單，指定風格、模型及是否參考前一幀，生成後先比較再採用。採用會替換該幀的底圖與繪圖物件，可復原；若要長期保留草稿，請先複製或另存專案。
- 設定可獨立修改「預設重繪提示詞」。重繪會重用上次送出的風格說明與前一幀參考選擇，方便連續逐格重繪；前一幀只用於外觀與風格，動作仍以目前幀為準。
- 主工具列「批次 AI」可對全部或已選取影格一次執行重繪／補幀。重繪預設延續前一幀畫風，若前一幀在本批已生成則優先使用該結果。開始後自動依序生成，顯示進度、可停止及續跑未完成項目；可逐格比較並取消勾選不採用的結果，再一次套用與復原。候選尚未採用不修改專案；關閉批次視窗須確認捨棄結果。每幀可能分別收費。
- 調整逐幀時間／FPS、輸出尺寸、縮放品質、背景與播放次數。
- 預覽放大倍率與輸出尺寸獨立；循環預覽不改變匯出的循環設定。
- 使用 Command-S 儲存 .gifmaster，使用檔案選單重新開啟專案；可保留原始畫面及所有編輯設定。
- 匯出 GIF 或目前、選取及所有畫面的 PNG。輸出不覆蓋既有檔案。

## 實作與限制

| 使用者功能 | 程式入口 |
|---|---|
| 影格資料、排序、時間及尺寸 | `Sources/GIFCore/Animation.swift` |
| 匯入、渲染、GIF／PNG 編碼 | `Sources/GIFCore/ImageCodec.swift` |
| 繪圖物件、文字渲染與畫布工具 | `Sources/GIFCore/Drawing.swift`、`Sources/GIFMaster/DrawingEditor.swift` |
| 逐格編輯、預覽與設定 | `Sources/GIFMaster/EditorView.swift` |
| 即時拖曳排列與邊緣捲動 | `Sources/GIFMaster/TimelineSequence.swift`、`Sources/GIFCore/TimelineReorder.swift` |
| 批次生成 | `Sources/GIFCore/AIBatch.swift`、`Sources/GIFMaster/AIBatchView.swift` |
| 啟動與退出 | `Sources/GIFMaster/GIFMasterApp.swift` |
| AI 補幀、重繪與設定 | `Sources/GIFCore/AIRedraw.swift`、`Sources/GIFCore/AIInbetween.swift`、`Sources/GIFMaster/AIInbetweenView.swift`、`Sources/GIFMaster/AISettingsView.swift` |
| 專案封裝及儲存 | `Sources/GIFMaster/ProjectDocument.swift` |
| 匯出流程 | `Sources/GIFMaster/ExportViews.swift` |

GIF 以 10 ms 為時間單位，預覽、總長度及匯出均採用四捨五入到可儲存單位的實際時間。各播放軟體可能另外限制最短延遲。ImageIO 的 GIF 循環 API 使用包含第一次的總播放次數，與 GIF 檔內的額外重複次數不同。GIF 採標準最多 256 色與二值透明度，不提供自訂色盤；PNG 保留完整色彩及透明度。

專案以 macOS FileDocument 管理自動儲存與復原／重做，檔案套件內包含 JSON 設定及無損 PNG 底圖；0.3.0 另保留每幀的文字、筆畫、樣式與疊放順序，無底圖的畫布直接由物件渲染。舊版專案可用 0.3.0 開啟；含新繪圖或文字內容的專案不支援用 0.2.x 開啟，以免物件被舊版忽略而遺失。PNG 原始尺寸模式對未加註圖片保留原有尺寸，含新增物件的圖片與繪圖幀則輸出原始專案畫布的合成內容。匯出尺寸限制為 1–8192 px。大型或大量畫面需要額外的記憶體與處理時間；尚未進行極限效能測試。

## 驗證

```sh
swift test
./scripts/build.sh
./scripts/build.sh check
```

測試資料為自建幾何圖形，驗證包含 GIF 的透明局部畫面及 disposal、自然排序、播放時間、循環次數、反轉／複製及調整輸出尺寸。使用本機 macOS 27.3（Apple Silicon）實際操作原生選檔、反轉、FPS、GIF／PNG 匯出及專案儲存、重開與多圖匯入。保留在 dist/ 的 `verification-reversed.gif`、`verification-frames/` 與 `verification-project.gifmaster` 是手動操作實際輸出，可供核對。GIF 及 PNG 的逐幀像素由 Pillow 獨立讀回比對。

實體拖曳手勢尚未取得成功的自動化 UI 證據：本次桌面控制的座標拖曳未能確認位移，核心排序及多選位移測試已通過。仍需於正常滑鼠操作確認序列／網格拖曳、長時間播放、大型檔案及 macOS 14 真機相容性。

AI 補幀的核心測試包含空白幀保存標記、相鄰參考判斷、填入保留 ID 與時間、未填入時 GIF 拒絕匯出、兩家 API 請求格式與模擬回應。真實服務的模型權限、費用、回應與視覺品質需使用者 key 實測，尚未實際請求付費 API。

於 macOS 27.3 / Apple Silicon 的 0.2.0 獨立測試視窗，實際開啟含空白幀的專案、在圖片間插入空白幀、進入 AI 比對視窗及設定、確認缺少 key 提示、取消與手動填入 PNG，並儲存後讀回。`dist/ai-verification/blank-first.gifmaster` 為測試產物（5 幀，其中 1 幀未填、4 幀有對應 PNG）。

0.2.1 於相同環境的獨立測試版實際操作設定：編輯多行提示詞、關閉並重開設定、退出並重啟 App 後確認保留、恢復原始提示詞。16 項核心測試通過，包含兩家服務的自訂提示詞、留白回退、尺寸代入及單次動作附加；未呼叫付費 API。

0.3.0 候選版於相同環境的獨立測試 App 實際操作：新建 512 × 512 透明畫布、畫筆與直線拖曳、貼入多行繁體中文及英文、複製並移動文字、復原／重做、洋蔥皮、橡皮擦及新增完全透明的第四幀。設定 2 FPS 後預覽一次，於最後一幀停止；從正常匯出入口儲存 GIF、四張 PNG 及專案。重新開啟專案仍能選取兩個物件並進入文字編輯，保留兩行文字；完整結束 App 並重新啟動後再次讀取，確認四幀及可編輯物件仍在。另在匯入 PNG 後畫線，擦除後原圖保持不變；插入空白幀，確認取消手繪維持待填入狀態、確認轉換後恢復 GIF 匯出、復原則回到待填入狀態。獨立使用 Pillow 確認 GIF 尺寸 512 × 512、4 幀各 500 ms、末幀與對應 PNG 完全透明。21 項核心測試通過，涵蓋新舊專案、畫布與占位符、匯出尺寸、座標／文字渲染及 AI 模擬請求參考圖。證據位於 `dist/drawing-verification/`（專案、GIF、四張 PNG、測試與讀回紀錄）。

尚未逐一完成實體中文輸入法組字、所有樣式與尺寸變化、繪圖期間的序列拖曳、多幀選取的 UI 驗收；相關資料與合成規則有核心測試補充，但不等同所有操作都已實測。未使用真實 AI API 或 macOS 14 裝置。

0.3.1 於 macOS 27.3 / Apple Silicon 的獨立候選版實際開啟 0.3.0 四幀專案，確認第一幀無風格參考仍可重繪、第二幀可啟閉前一幀參考、兩張合成草稿顯示不同位置的文字與相同線條，右鍵能開啟指定影格，純透明無內容的繪圖幀不提供重繪入口。確認模型選單可切換 Gemini、設定存在獨立重繪提示詞、未設定 Gemini key 時顯示錯誤且關閉不修改原動畫。最終版重新檢視三個比較區的正確畫布比例。24 項核心測試全數通過，新增重繪請求順序、兩家模擬傳輸、畫布比例、失敗不改動及替換保留 ID／時間／順序與專案讀回。未使用真實付費 API，成功生成與採用操作的完整實際 UI 路徑及 AI 逐格美術一致性仍待使用者實測；測試紀錄為 `dist/redraw-verification/swift-test.log`。

0.4.0 於 macOS 27.3 / Apple Silicon 的獨立候選版（與交付版執行檔程式碼相同）實際驗證直接啟動編輯視窗、最後視窗關閉後程序退出、未儲存文件的儲存提醒，以及批次重繪／補幀、全部／選取範圍、參考圖和缺少 key 提示。另以不連網的獨立模擬傳輸版從四幀 GIF 開始批次生成：一次啟動完成四幀、取消勾選第四幀後採用三幀、單次復原恢復原圖；再次生成於 2/4 時停止，保留兩張結果並續跑到 4/4，採用後儲存為 `dist/drawing-verification/batch-mock-adopted.gifmaster`。28 項核心測試通過，包含順序、前一幀風格參考、停止、續跑、失敗處理及原子採用；測試紀錄在 `dist/batch-verification/swift-test.log`。未實際呼叫付費 API，真實服務可用性及動畫畫風一致性尚待實測。Dock 固定的捷徑或系統最近使用項目不屬於執行中的 App。

0.4.1 新增兩套語言資源與介面語言設定，於 macOS 27.3 / Apple Silicon 的獨立候選版驗證英語主視窗、GIF 匯入與匯出、批次 AI 視窗及語言選單；於設定切換繁體中文、儲存測試專案、退出並重新啟動後出現繁體中文主視窗。未呼叫付費 API。30 項測試均通過，包括語言選擇、雙語目錄與動態格式字串。Universal 建置包含 arm64 與 x86_64，兩者 Mach-O 最低部署目標均為 macOS 14；Intel 與 macOS 14 真機尚未實際操作。語言設定僅影響 App 自有文字，macOS 原生選單、選檔視窗與其他系統文字仍遵循系統 App 語言。驗證資料位於 `dist/localization-verification/` 及 `dist/english-localization-test.gif`。
