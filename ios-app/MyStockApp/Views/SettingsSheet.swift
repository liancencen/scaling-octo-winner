import SwiftUI

struct SettingsSheet: View {
    @ObservedObject var viewModel: PortfolioViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var draft: AppSettings = AppSettings()
    @State private var discountText: String = "6"
    @State private var workerTestResult: String?
    @State private var isTestingWorker: Bool = false

    var body: some View {
        NavigationStack {
            Form {
                Section("動態島與看盤顯示設定") {
                    Picker("收合時優先顯示", selection: $draft.islandDisplayMode) {
                        ForEach(IslandDisplayMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }

                    Stepper("前景自動更新：每 \(draft.refreshSeconds) 秒", value: $draft.refreshSeconds, in: 5...60, step: 5)

                    Toggle("看盤時螢幕保持常亮（防休眠）", isOn: $draft.keepScreenAwake)
                }

                Section("交易稅費試算") {
                    Toggle("未實現損益扣除買賣手續費與證交稅", isOn: $draft.includeFeesAndTax)

                    if draft.includeFeesAndTax {
                        HStack {
                            Text("券商手續費折數（例：6 代表 6 折、2.8 代表 2.8 折）")
                                .font(.caption)
                            Spacer()
                            TextField("6", text: $discountText)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 70)
                        }
                    }
                }

                Section {
                    TextField("https://mystock-push.你的帳號.workers.dev", text: $draft.pushWorkerUrl)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    SecureField("API Secret（與 Worker 設定相同）", text: $draft.pushWorkerSecret)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button {
                        Task { await testWorkerConnection() }
                    } label: {
                        HStack {
                            Text("測試推播後端連線")
                            Spacer()
                            if isTestingWorker {
                                ProgressView().controlSize(.small)
                            }
                        }
                    }
                    .disabled(draft.pushWorkerUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isTestingWorker)

                    if let result = workerTestResult {
                        Text(result)
                            .font(.caption)
                            .foregroundStyle(result.contains("成功") ? .green : .orange)
                    }
                } header: {
                    Text("盤中動態島推播後端（Cloudflare Workers）")
                } footer: {
                    Text("填入免費 Cloudflare Worker 網址後，盤中 09:00–13:30 即使鎖屏或滑別的 App，動態島也會每 30 秒自動更新損益。")
                }

                Section("免責聲明") {
                    Text("本 App 僅供個人台股庫存紀錄與損益試算使用，報價來源為公開市場資訊，實際成交價格與稅費請以券商帳務為準。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("儲存") {
                        applyDiscount()
                        viewModel.updateSettings(draft)
                        dismiss()
                    }
                    .bold()
                }
            }
            .onAppear {
                draft = viewModel.portfolio.settings
                discountText = String(format: "%g", draft.feeDiscount * 10.0)
            }
        }
    }

    private func applyDiscount() {
        let trimmed = discountText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let val = Double(trimmed), val > 0, val <= 10 {
            draft.feeDiscount = val / 10.0
        }
    }

    private func testWorkerConnection() async {
        let base = draft.pushWorkerUrl
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/api/health") else {
            workerTestResult = "網址格式不正確"
            return
        }

        isTestingWorker = true
        workerTestResult = nil
        defer { isTestingWorker = false }

        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            if let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                let body = String(data: data, encoding: .utf8) ?? "OK"
                workerTestResult = "連線成功：\(body)"
            } else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? -1
                workerTestResult = "連線失敗 (HTTP \(code))"
            }
        } catch {
            workerTestResult = "無法連線：\(error.localizedDescription)"
        }
    }
}
