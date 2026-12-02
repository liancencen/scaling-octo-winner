# 台股即時損益 iPhone App（0 元免費免開發者帳號安裝指南）

這份教學專門給 **不註冊 Apple 付費開發者帳號、也沒有 Mac** 的使用者。
你只需要一個**免費 GitHub 帳號** ＋ Windows 免費軟體 **Sideloadly** ＋ 你自己原本的**免費 Apple ID**，全程 **0 元** 就能把 App（含動態島）裝進你的 **iPhone 17 Pro**！

---

## 先了解免費 Apple ID 的 2 個系統限制（Apple 原廠限制）

1. **每 7 天需續簽一次**：Sideloadly 支援 **Wi-Fi 自動續簽**，只要電腦與 iPhone 偶爾連在同一個 Wi-Fi 下，它會在到期前自動幫你續期，不用每次插線。
2. **動態島僅限本機更新**：免費 Apple ID 無法申請 Apple APNs 推播金鑰，因此切出 App 或鎖屏後，動態島數字不會在背景自己跳動（打開 App 刷新時會即時同步到動態島；也可以到 App「設定」開啟 **「看盤時螢幕保持常亮」**，放在桌上充電時就能每 5–10 秒持續跳動）。

---

## 步驟一：用 GitHub Actions 免費編譯 `.ipa`（完全不用設定任何 Secret！）

1. 免費註冊／登入 GitHub（https://github.com/），建立一個新的倉庫（公開或私人皆可，例如 `mystock`）。
2. 把你電腦裡的整個 `c:\Users\yicen.lian\Downloads\mystock` 資料夾推送到 GitHub：
   ```powershell
   cd c:\Users\yicen.lian\Downloads\mystock
   git init
   git add .
   git commit -m "Initial commit"
   git branch -M main
   git remote add origin https://github.com/你的GitHub帳號/mystock.git
   git push -u origin main
   ```
   > `.gitignore` 已經幫你排除了 `portfolio.json`，不用擔心個人庫存外洩。
3. 打開 GitHub 倉庫網頁 → 上方點 **Actions** → 左側點 **Build iOS Unsigned IPA (免費免開發者帳號)**。
4. 點右側 **Run workflow** → 綠色 **Run workflow** 按鈕。
5. 等大約 **3 分鐘**跑完出現綠色勾勾，點進去往下滑到 **Artifacts**，下載 **`MyStockApp-Free-Unsigned-IPA`** 並解壓縮，就會拿到 **`MyStockApp-Free-Unsigned.ipa`**！

---

## 步驟二：在 Windows 用 Sideloadly 裝進 iPhone 17 Pro

1. 在 Windows 下載並安裝免費的 **Sideloadly**：https://sideloadly.io/
   - （如果你的 Windows 還沒裝過 Apple 驅動，Sideloadly 頁面也提供 iTunes 傳統安裝版連結，請安裝網頁版 iTunes，不要用 Microsoft Store 版）
2. 用 USB-C 傳輸線把 **iPhone 17 Pro** 接到電腦，手機跳出「信任這部電腦」請點信任。
3. 打開 **Sideloadly**：
   - 把剛剛下載的 `MyStockApp-Free-Unsigned.ipa` 拖進左邊的 **IPA** 圖示。
   - **iDevice** 欄位確認已顯示你的 iPhone 17 Pro。
   - **Apple ID** 填入你自己的免費 Apple ID。
   - （選填但推薦）勾選底下的 **Sideloadly Daemon / Wi-Fi 自動續簽**，之後免插線就能自動續期。
4. 點擊 **Start**（第一次會要求輸入 Apple ID 密碼與雙重驗證碼，僅用於向 Apple 取得免費 7 天個人開發憑證），約 30 秒就安裝完成！

---

## 步驟三：在 iPhone 17 Pro 首次開啟設定

1. **開啟開發者模式**（iOS 16+ 首次側載必做）：
   - 前往 iPhone **設定 → 隱私權與安全性 → 最下方「開發者模式」→ 開啟**（會重開機一次）。
2. **信任你的 Apple ID 憑證**：
   - 前往 iPhone **設定 → 一般 → VPN 與裝置管理** → 點選你的 Apple ID → 按 **「信任」**。
3. **開啟即時動態權限**：
   - 前往 iPhone **設定 → App → 台股即時損益 → 開啟「即時動態」**。
4. 回到主畫面打開 **「台股即時損益」**，新增你的持股與成本，按一下主畫面的 **「啟動」動態島**，就能在 iPhone 17 Pro 上看到動態島與鎖定畫面卡片了！

> 💡 **小提醒**：免費 Apple ID 同時間最多只能裝 3 個自簽 App／Extension（本專案主 App + 動態島 Extension 佔 2 個），請確認手機裡沒有同時用 Sideloadly 裝超過 1 個其他自簽 App。
