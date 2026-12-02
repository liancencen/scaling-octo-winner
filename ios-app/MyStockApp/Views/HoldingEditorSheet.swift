import SwiftUI

struct HoldingEditorSheet: View {
    @ObservedObject var viewModel: PortfolioViewModel
    let existingHolding: StockHolding?

    @Environment(\.dismiss) private var dismiss

    enum QuantityUnit: String, CaseIterable, Identifiable {
        case lots = "張 (×1000股)"
        case shares = "股 (零股)"
        var id: String { rawValue }
    }

    @State private var symbol: String = ""
    @State private var name: String = ""
    @State private var market: StockMarket = .auto
    @State private var unit: QuantityUnit = .lots
    @State private var quantityText: String = "1"
    @State private var avgCostText: String = ""
    @State private var isEtf: Bool = false

    @State private var isLookingUp: Bool = false
    @State private var lookupMessage: String?
    @State private var showDuplicateAlert: Bool = false
    @State private var pendingHolding: StockHolding?

    private var computedShares: Int {
        guard let qty = Double(quantityText.trimmingCharacters(in: .whitespacesAndNewlines)), qty > 0 else {
            return 0
        }
        switch unit {
        case .lots: return Int((qty * 1000.0).rounded())
        case .shares: return Int(qty.rounded())
        }
    }

    private var computedCost: Double {
        Double(avgCostText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    }

    private var canSave: Bool {
        !symbol.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && computedShares > 0 && computedCost > 0
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("股票代號與名稱") {
                    HStack {
                        TextField("代號（例：2330、0050、6488）", text: $symbol)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .onChange(of: symbol) { _, newValue in
                                let clean = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                                if clean.hasPrefix("00") {
                                    isEtf = true
                                }
                            }

                        Button {
                            Task { await performLookup() }
                        } label: {
                            if isLookingUp {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Text("查詢")
                                    .bold()
                            }
                        }
                        .disabled(symbol.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isLookingUp)
                    }

                    TextField("股票名稱（選填，查詢可自動帶入）", text: $name)

                    if let msg = lookupMessage {
                        Text(msg)
                            .font(.caption)
                            .foregroundStyle(.cyan)
                    }
                }

                Section("庫存數量與平均成本") {
                    Picker("輸入單位", selection: $unit) {
                        ForEach(QuantityUnit.allCases) { u in
                            Text(u.rawValue).tag(u)
                        }
                    }
                    .pickerStyle(.segmented)

                    HStack {
                        Text(unit == .lots ? "持有張數" : "持有股數")
                        Spacer()
                        TextField(unit == .lots ? "例：2" : "例：500", text: $quantityText)
                            .keyboardType(unit == .lots ? .decimalPad : .numberPad)
                            .multilineTextAlignment(.trailing)
                    }

                    HStack {
                        Text("平均成本 (元)")
                        Spacer()
                        TextField("例：950.5", text: $avgCostText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                    }

                    if computedShares > 0 && computedCost > 0 {
                        HStack {
                            Text("換算總股數 / 原始成本")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(computedShares) 股 · NT$ \(StockFormatters.currency(Double(computedShares) * computedCost))")
                                .font(.caption.bold())
                                .monospacedDigit()
                        }
                    }
                }

                Section("市場與稅率設定") {
                    Picker("市場別", selection: $market) {
                        ForEach(StockMarket.allCases) { m in
                            Text(m.label).tag(m)
                        }
                    }

                    Toggle("ETF 標的（證交稅 0.1%，一般股為 0.3%）", isOn: $isEtf)
                }

                if let existing = existingHolding {
                    Section {
                        Button(role: .destructive) {
                            viewModel.deleteHolding(existing)
                            dismiss()
                        } label: {
                            HStack {
                                Spacer()
                                Text("刪除此筆持股")
                                Spacer()
                            }
                        }
                    }
                }
            }
            .navigationTitle(existingHolding == nil ? "新增持股" : "編輯持股")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("儲存") { handleSave() }
                        .disabled(!canSave)
                        .bold()
                }
            }
            .onAppear {
                if let h = existingHolding {
                    symbol = h.symbol
                    name = h.name
                    market = h.market
                    isEtf = h.isEtf || h.symbol.hasPrefix("00")
                    if h.shares >= 1000 && h.shares % 1000 == 0 {
                        unit = .lots
                        quantityText = "\(h.shares / 1000)"
                    } else {
                        unit = .shares
                        quantityText = "\(h.shares)"
                    }
                    avgCostText = String(format: "%.2f", h.averageCost)
                }
            }
            .alert("已有相同股票代號", isPresented: $showDuplicateAlert) {
                Button("加權合併（加碼）") {
                    if let pending = pendingHolding {
                        viewModel.upsertHolding(pending, mergeIfDuplicate: true)
                    }
                    dismiss()
                }
                Button("直接覆蓋", role: .destructive) {
                    if let pending = pendingHolding {
                        viewModel.upsertHolding(pending, mergeIfDuplicate: false)
                    }
                    dismiss()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("庫存中已經有 \(symbol.uppercased())，請問要合併計算加權平均成本，還是直接覆蓋？")
            }
        }
    }

    private func performLookup() async {
        let clean = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !clean.isEmpty else { return }
        isLookingUp = true
        lookupMessage = nil
        defer { isLookingUp = false }

        if let quote = await viewModel.lookupSymbol(clean, market: market) {
            if !quote.name.isEmpty {
                name = quote.name
            }
            if quote.market != .auto {
                market = quote.market
            }
            if avgCostText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && quote.currentPrice > 0 {
                avgCostText = String(format: "%.2f", quote.currentPrice)
            }
            lookupMessage = "已找到 \(quote.name)（現價 \(StockFormatters.price(quote.currentPrice))，來源：\(quote.source)）"
        } else {
            lookupMessage = "查無報價，請確認代號是否正確或手動選擇上市/上櫃"
        }
    }

    private func handleSave() {
        let cleanSym = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let item = StockHolding(
            id: existingHolding?.id ?? UUID(),
            symbol: cleanSym,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            market: market,
            shares: computedShares,
            averageCost: computedCost,
            isEtf: isEtf || cleanSym.hasPrefix("00")
        )

        if existingHolding == nil && viewModel.hasDuplicateSymbol(cleanSym, excludingId: nil) {
            pendingHolding = item
            showDuplicateAlert = true
            return
        }

        viewModel.upsertHolding(item, mergeIfDuplicate: false)
        dismiss()
    }
}
