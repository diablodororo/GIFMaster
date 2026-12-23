# GIFMaster 專案指引

- 先讀[產品規格](SPEC.md)、[使用說明](README.zh-Hant.md)與[開發說明](docs/DEVELOPMENT.md)。使用 macOS 與 Xcode／Swift 6，依開發說明啟動候選；`swift test` 驗證 Swift 套件，`./scripts/build.sh` 建置 App。
- 修改編輯或輸出流程時，依規格用樣本驗證預覽與 GIF／PNG 實際輸出。使用內建 AI 的驗證需另依授權與可用環境執行。
- 日常以 `./scripts/build.sh` 固定更新 `dist/GIFMaster Dev.app`，不要另建按功能或版本命名的 App。特殊驗證用 `./scripts/build.sh verify`，完成後退出。正式打包用 `./scripts/build.sh release`，只保留 ZIP，未經授權不安裝或發布。
- 交付前執行 `./scripts/build.sh check`，只允許正式版和本專案的 Dev。若有其他副本或註冊，先確認歸屬，勿刪除不明檔案或測試證據。
