import SwiftUI

struct ContentView: View {
    @ObservedObject var viewModel: PortfolioViewModel

    @State private var showingAddSheet = false
    @State private var editingHolding: StockHolding?
    @State private var showingSettings = false

    private var isMasked: Bool {
        viewModel.portfolio.settings.hideAmountsInApp
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    summaryHeroCard
                    dynamicIslandCard
                    holdingsSection
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .background(Color(red: 0.05, green: 0.07, blue: 0.11).ignoresSafeArea())
            .refreshable {
                await viewModel.refreshQuotes()
            }
            .navigationTitle("台股即時損益")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        viewModel.toggleAppPrivacy()
                    } label: {
                        Image(systemName: isMasked ? "eye.slash.fill" : "eye.fill")
                            .foregroundStyle(.secondary)
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        Task { await viewModel.refreshQuotes() }
                    } label: {
                        if viewModel.isRefreshing {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }

                    Button {
                        showingSettings = true
                    } label: {
                        Image(systemName: "gearshape.fill")
                    }

                    Button {
                        showingAddSheet = true
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.title3)
                    }
                }
            }
            .sheet(isPresented: $showingAddSheet) {
                HoldingEditorSheet(viewModel: viewModel, existingHolding: nil)
            }
            .sheet(item: $editingHolding) { holding in
                HoldingEditorSheet(viewModel: viewModel, existingHolding: holding)
            }
            .sheet(isPresented: $showingSettings) {
                SettingsSheet(viewModel: viewModel)
            }
        }
    }

    // MARK: - Summary Hero Card

    private var summaryHeroCard: some View {
        let s = viewModel.summary
        let todayColor = StockFormatters.pnlColor(s.todayPnL)
        let totalColor = StockFormatters.pnlColor(s.totalUnrealizedPnL)

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                HStack(spacing: 6) {
                    Circle()
                        .fill(s.liveCount > 0 ? Color.green : Color.gray)
                        .frame(width: 8, height: 8)
                    Text(StockFormatters.taiwanMarketStatus())
                        .font(.caption.bold())
                        .foregroundStyle(.white.opacity(0.9))
                    Text("·")
                        .foregroundStyle(.secondary)
                    Text(viewModel.statusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if viewModel.portfolio.settings.includeFeesAndTax {
                    Text("含稅費試算")
                        .font(.caption2)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.08), in: Capsule())
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("今日損益")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(StockFormatters.signedCurrency(s.todayPnL, masked: isMasked))
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(isMasked ? .primary : todayColor)
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)

                    Text(StockFormatters.signedPercent(s.todayPnLPercent, masked: isMasked))
                        .font(.headline.bold())
                        .monospacedDigit()
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background((isMasked ? Color.gray : todayColor).opacity(0.18), in: Capsule())
                        .foregroundStyle(isMasked ? .secondary : todayColor)
                }
            }

            Divider().overlay(Color.white.opacity(0.1))

            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("總未實現損益")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        Text(StockFormatters.signedCurrency(s.totalUnrealizedPnL, masked: isMasked))
                            .font(.headline.bold())
                            .monospacedDigit()
                            .foregroundStyle(isMasked ? .primary : totalColor)
                        Text(StockFormatters.signedPercent(s.totalUnrealizedPnLPercent, masked: isMasked))
                            .font(.caption.bold())
                            .monospacedDigit()
                            .foregroundStyle(isMasked ? .secondary : totalColor)
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 4) {
                    Text("總市值")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(StockFormatters.currency(s.totalMarketValue, masked: isMasked))
                        .font(.headline.bold())
                        .monospacedDigit()
                        .foregroundStyle(.white)
                }
            }
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color(red: 0.10, green: 0.13, blue: 0.20))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(Color.white.opacity(0.08), lineWidth: 1)
                )
        )
    }

    // MARK: - Dynamic Island Control Card

    private var dynamicIslandCard: some View {
        let manager = viewModel.liveActivityManager
        let modeBinding = Binding<IslandDisplayMode>(
            get: { viewModel.portfolio.settings.islandDisplayMode },
            set: { newMode in
                var updated = viewModel.portfolio.settings
                updated.islandDisplayMode = newMode
                viewModel.updateSettings(updated)
            }
        )

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "platter.filled.top.iphone")
                        .foregroundStyle(manager.isActivityActive ? Color.cyan : Color.secondary)
                    Text("動態島即時監控")
                        .font(.headline)
                }

                Spacer()

                Button {
                    Task { await viewModel.toggleDynamicIsland() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: manager.isActivityActive ? "stop.fill" : "play.fill")
                        Text(manager.isActivityActive ? "停止" : "啟動")
                            .font(.subheadline.bold())
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(
                        manager.isActivityActive ? Color.red.opacity(0.85) : Color.blue,
                        in: Capsule()
                    )
                    .foregroundStyle(.white)
                }
                .disabled(viewModel.portfolio.holdings.isEmpty)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("收合顯示內容")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Picker("收合顯示內容", selection: modeBinding) {
                    ForEach(IslandDisplayMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }

            HStack(spacing: 6) {
                Image(systemName: manager.isActivityActive ? "antenna.radiowaves.left.and.right" : "info.circle")
                    .font(.caption)
                    .foregroundStyle(manager.isActivityActive ? .cyan : .secondary)
                Text(manager.lastError ?? manager.backendSyncStatus)
                    .font(.caption)
                    .foregroundStyle(manager.lastError != nil ? .orange : .secondary)
                    .lineLimit(2)
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(red: 0.09, green: 0.12, blue: 0.18))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(
                            manager.isActivityActive ? Color.cyan.opacity(0.45) : Color.white.opacity(0.08),
                            lineWidth: 1
                        )
                )
        )
    }

    // MARK: - Holdings Section

    private var holdingsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("持股明細 (\(viewModel.summary.items.count))")
                    .font(.headline)
                Spacer()
                Button {
                    showingAddSheet = true
                } label: {
                    Label("新增持股", systemImage: "plus")
                        .font(.caption.bold())
                }
            }
            .padding(.horizontal, 4)

            if viewModel.summary.items.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "chart.line.uptrend.xyaxis")
                        .font(.system(size: 36))
                        .foregroundStyle(.secondary)
                    Text("尚未新增任何台股庫存")
                        .font(.subheadline.bold())
                    Text("點擊右上角「＋」輸入股票代號、股數與成本，即可開始追蹤即時損益並啟動動態島。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("新增第一檔股票") {
                        showingAddSheet = true
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
                .padding(.horizontal, 20)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color(red: 0.09, green: 0.12, blue: 0.18))
                )
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(viewModel.summary.items) { item in
                        holdingRow(item)
                            .onTapGesture {
                                editingHolding = item.holding
                            }
                            .contextMenu {
                                Button {
                                    editingHolding = item.holding
                                } label: {
                                    Label("編輯持股", systemImage: "pencil")
                                }
                                Button(role: .destructive) {
                                    viewModel.deleteHolding(item.holding)
                                } label: {
                                    Label("刪除", systemImage: "trash")
                                }
                            }
                    }
                }
            }
        }
    }

    private func holdingRow(_ item: HoldingSnapshot) -> some View {
        let todayColor = StockFormatters.pnlColor(item.todayPnL)
        let totalColor = StockFormatters.pnlColor(item.unrealizedPnL)

        return VStack(spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(item.displayName)
                            .font(.headline)
                            .foregroundStyle(.white)
                        Text(item.holding.symbol)
                            .font(.caption.monospaced())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
                            .foregroundStyle(.secondary)
                    }
                    Text("\(StockFormatters.sharesLabel(item.holding.shares)) · 均價 \(StockFormatters.price(item.holding.averageCost))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 3) {
                    Text(StockFormatters.price(item.currentPrice))
                        .font(.headline.bold())
                        .monospacedDigit()
                        .foregroundStyle(item.hasLiveQuote ? todayColor : .secondary)

                    Text(item.hasLiveQuote ? StockFormatters.signedPercent(item.priceChangePercent) : "無報價")
                        .font(.caption.bold())
                        .monospacedDigit()
                        .foregroundStyle(item.hasLiveQuote ? todayColor : .secondary)
                }
            }

            Divider().overlay(Color.white.opacity(0.06))

            HStack {
                HStack(spacing: 4) {
                    Text("今日")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(StockFormatters.signedCurrency(item.todayPnL, masked: isMasked))
                        .font(.subheadline.bold())
                        .monospacedDigit()
                        .foregroundStyle(isMasked ? .primary : todayColor)
                }

                Spacer()

                HStack(spacing: 4) {
                    Text("未實現")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(StockFormatters.signedCurrency(item.unrealizedPnL, masked: isMasked))
                        .font(.subheadline.bold())
                        .monospacedDigit()
                        .foregroundStyle(isMasked ? .primary : totalColor)
                    Text("(\(StockFormatters.signedPercent(item.unrealizedPnLPercent, masked: isMasked)))")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(isMasked ? .secondary : totalColor)
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(red: 0.10, green: 0.13, blue: 0.20))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.white.opacity(0.06), lineWidth: 1)
                )
        )
    }
}
