# 台股即時損益 iPhone App（含動態島）免 Mac 設定與安裝教學

本專案讓你在 **只有 Windows 電腦、沒有 Mac** 的情況下，透過 **GitHub Actions 雲端打包** + **Ad-Hoc 網頁一鍵安裝** + **Cloudflare Workers 免費推播後端**，將支援**動態島即時盤中損益**的原生 iOS App 裝到你的 **iPhone 17 Pro**。

---

## 整體架構一覽

- `ios-app/`：原生 SwiftUI App + 動態島 / 鎖定畫面 Widget Extension（使用 XcodeGen 管理）
- `push-worker/`：Cloudflare Workers 免費後端（週一～五 09:00–13:35 每 30 秒自動計算台股損益並透過 Apple APNs 更新動態島）
- `.github/workflows/build-ios-adhoc.yml`：自動編譯、Ad-Hoc 簽名並發佈 Safari 一鍵安裝網頁

---

## 步驟一：準備 Apple 開發者帳號與 iPhone UDID

1. 註冊個人 **Apple Developer Program**（USD $99 / 年）：https://developer.apple.com/programs/
2. 查出你的 **iPhone 17 Pro UDID**（Windows 做法）：
   - 從 Microsoft Store 安裝免費的 **Apple Devices**（或 iTunes）。
   - 用傳輸線連接 iPhone 並按「信任這部電腦」。
   - 點擊上方裝置資訊列的「序號（Serial Number）」幾下，就會切換顯示 **UDID**，複製起來。
3. 登入 https://developer.apple.com/account → **Certificates, Identifiers & Profiles**：
   - 記下右上角的 **Team ID**（10 碼英數字）。
   - 到 **Devices → ＋**，把你的 iPhone 17 Pro UDID 登記進去。

---

## 步驟二：在 Windows 產生憑證、App ID 與 Ad-Hoc 描述檔（免 Mac）

> Windows 只要有安裝 **Git for Windows**，就內建 `openssl` 工具（通常在 `C:\Program Files\Git\usr\bin\openssl.exe`）。

### 2-1. 產生 Apple Distribution 憑證（`.p12`）
1. 在本機新建一個**專案外的私密資料夾**（例如 `C:\AppleCerts`，千萬不要提交到 GitHub），打開 PowerShell 執行：
   ```powershell
   openssl genrsa -out ios_dist.key 2048
   openssl req -new -key ios_dist.key -out ios_dist.csr -subj "/CN=MyStock Distribution/C=TW"
   ```
2. 到 Apple Developer → **Certificates → ＋** → 選 **Apple Distribution** → 上傳剛剛產生的 `ios_dist.csr` → 下載 `distribution.cer` 放到同一個資料夾。
3. 轉成 `.p12`（會請你設定一組匯出密碼，請記下來，稍後填入 `APPLE_CERT_PASSWORD`）：
   ```powershell
   openssl x509 -in distribution.cer -inform DER -out ios_dist.pem -outform PEM
   openssl pkcs12 -export -inkey ios_dist.key -in ios_dist.pem -out ios_dist.p12
   ```

### 2-2. 建立 2 個 App ID（主 App 與動態島 Extension）
到 Apple Developer → **Identifiers → ＋ → App IDs → App**：
1. **主 App**：
   - Bundle ID（Explicit）：自己取一個唯一 ID，例如 `com.你的名字.mystock`
   - Capabilities（功能）務必勾選：**Push Notifications**
2. **動態島 Widget Extension**：
   - Bundle ID（Explicit）：必須是主 App ID 加上 `.widget`，例如 `com.你的名字.mystock.widget`

### 2-3. 建立 2 個 Ad-Hoc Provisioning Profile（`.mobileprovision`）
到 Apple Developer → **Profiles → ＋ → Distribution → Ad Hoc**：
1. 選主 App ID → 選剛建的 Apple Distribution 憑證 → 勾選你的 iPhone 17 Pro → 命名 `MyStock_App_AdHoc` → 下載 `MyStock_App_AdHoc.mobileprovision`。
2. 再建一次 Ad Hoc Profile：選 `.widget` 的 App ID → 選同張憑證 → 勾選你的 iPhone 17 Pro → 命名 `MyStock_Widget_AdHoc` → 下載 `MyStock_Widget_AdHoc.mobileprovision`。

### 2-4. 建立 APNs 推播金鑰（`.p8`，給盤中動態島背景更新用）
到 Apple Developer → **Keys → ＋**：
- 勾選 **Apple Push Notifications service (APNs)** → 建立並下載 `.p8` 檔（只能下載一次，請妥善保存）。
- 記下這組金鑰的 **Key ID**（10 碼）。

---

## 步驟三：部署免費的 Cloudflare Workers 盤中推播後端

1. 免費註冊 Cloudflare 帳號：https://dash.cloudflare.com/
2. 在 PowerShell 進入 `push-worker` 資料夾並登入部署：
   ```powershell
   cd push-worker
   npx wrangler login
   npx wrangler kv namespace create STOCK_SESSIONS
   ```
3. 把指令輸出的 `id` 貼進 `push-worker/wrangler.toml` 的 `id = "REPLACE_WITH_YOUR_KV_NAMESPACE_ID"`。
4. 設定 4 個加密環境變數（依序執行並貼上對應的值）：
   ```powershell
   npx wrangler secret put APNS_TEAM_ID
   npx wrangler secret put APNS_KEY_ID
   npx wrangler secret put WORKER_API_SECRET
   ```
   > `WORKER_API_SECRET` 可自訂一組任意密碼（例如 `MyStock2026Secret!`），稍後填進 iPhone App 設定頁。
   
   設定 `.p8` 私鑰內容（把整份 `.p8` 檔內容寫入）：
   ```powershell
   Get-Content -Raw "C:\AppleCerts\AuthKey_你的KEYID.p8" | npx wrangler secret put APNS_PRIVATE_KEY
   ```
5. 部署上線：
   ```powershell
   npx wrangler deploy
   ```
   完成後會得到一個專屬網址，例如 `https://mystock-push-worker.你的名稱.workers.dev`。

---

## 步驟四：設定 GitHub Secrets 並一鍵雲端打包

1. 在 GitHub 建立一個新倉庫（建議設為 **Public** 以免費啟用 GitHub Pages 一鍵安裝網頁；專案內**不含**你的庫存與任何金鑰，且編譯出的 `.ipa` 只有你登記過 UDID 的 iPhone 能裝）。
2. 將本專案推送到 GitHub 的 `main` 分支（`.gitignore` 已自動排除 `portfolio.json` 與所有憑證檔）。
3. 在 GitHub 倉庫頁面 → **Settings → Pages** → Source 選擇 **GitHub Actions**。
4. 先在 Windows PowerShell 把三個檔案轉成 Base64（直接複製到剪貼簿）：
   ```powershell
   [Convert]::ToBase64String([IO.File]::ReadAllBytes("C:\AppleCerts\ios_dist.p12")) | Set-Clipboard
   # 貼到 GitHub Secret: APPLE_CERT_P12_BASE64

   [Convert]::ToBase64String([IO.File]::ReadAllBytes("C:\AppleCerts\MyStock_App_AdHoc.mobileprovision")) | Set-Clipboard
   # 貼到 GitHub Secret: APP_PROVISIONING_PROFILE_BASE64

   [Convert]::ToBase64String([IO.File]::ReadAllBytes("C:\AppleCerts\MyStock_Widget_AdHoc.mobileprovision")) | Set-Clipboard
   # 貼到 GitHub Secret: WIDGET_PROVISIONING_PROFILE_BASE64
   ```
5. 到 GitHub 倉庫 → **Settings → Secrets and variables → Actions → New repository secret**，新增以下 6 組 Secret：

   | Secret 名稱 | 填入內容 |
   | :--- | :--- |
   | `APPLE_TEAM_ID` | Apple 10 碼 Team ID |
   | `APP_BUNDLE_ID` | 主 App Bundle ID（例如 `com.你的名字.mystock`） |
   | `APPLE_CERT_P12_BASE64` | `ios_dist.p12` 的 Base64 字串 |
   | `APPLE_CERT_PASSWORD` | 步驟 2-1 設定的 `.p12` 密碼 |
   | `APP_PROVISIONING_PROFILE_BASE64` | 主 App `.mobileprovision` 的 Base64 字串 |
   | `WIDGET_PROVISIONING_PROFILE_BASE64` | Widget `.mobileprovision` 的 Base64 字串 |

6. 到 GitHub 倉庫 → **Actions** → 點左側 **Build iOS Ad-Hoc & Deploy OTA Page** → 按 **Run workflow**！
7. 約等待 3–5 分鐘跑完後，用 **iPhone 17 Pro 的 Safari** 開啟：
   ```text
   https://你的GitHub帳號.github.io/你的倉庫名稱/
   ```
   點擊 **「一鍵安裝到 iPhone」** 即可直接裝進桌面！

---

## 步驟五：在 iPhone 17 Pro 啟動盤中動態島

1. 打開「台股即時損益」App，點右上角 **⚙ 設定**：
   - 填入你的 Cloudflare Worker 網址與 `WORKER_API_SECRET`，按「測試推播後端連線」確認顯示成功。
   - 選擇動態島收合時要顯示 **今日損益金額 / 今日漲跌幅 % / 隱私遮罩**（在主畫面也能隨時一鍵切換）。
2. 點右上角 **＋** 輸入你的台股持股與平均成本。
3. 早上開盤前（或隨時測試）點擊主畫面的 **「啟動」動態島**，鎖定螢幕就能看到動態島與鎖定畫面卡片，盤中 09:00–13:30 每 30 秒自動推播更新，13:35 收盤自動結算並保留 1 小時！
