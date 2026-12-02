import Combine
import Foundation
import SwiftUI

@MainActor
final class PortfolioViewModel: ObservableObject {
    @Published var portfolio: PortfolioData
    @Published var quotes: [String: StockQuote] = [:]
    @Published var summary: PortfolioSummary
    @Published var isRefreshing: Bool = false
    @Published var statusText: String = "準備就緒"

    let liveActivityManager = LiveActivityManager()

    private let quoteService = TaiwanStockQuoteService()
    private var pollingTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()

    init() {
        let loaded = StorageService.shared.load()
        self.portfolio = loaded
        self.summary = PortfolioSummary.build(holdings: loaded.holdings, quotes: [:], settings: loaded.settings)

        // 轉發 LiveActivityManager 的狀態更新以觸發 View 重繪
        liveActivityManager.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)
    }

    func startPolling() {
        pollingTask?.cancel()
        pollingTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                await self.refreshQuotes()
                let interval = max(5, min(60, self.portfolio.settings.refreshSeconds))
                try? await Task.sleep(nanoseconds: UInt64(interval) * 1_000_000_000)
            }
        }
    }

    func stopPolling() {
        pollingTask?.cancel()
        pollingTask = nil
    }

    func refreshQuotes() async {
        guard !portfolio.holdings.isEmpty else {
            quotes = [:]
            recomputeSummary()
            statusText = "請先新增持股庫存"
            return
        }
        guard !isRefreshing else { return }

        isRefreshing = true
        defer { isRefreshing = false }

        let fetched = await quoteService.fetchQuotes(for: portfolio.holdings)
        quotes = fetched

        // 自動補齊中文股名與市場別
        var changed = false
        for idx in portfolio.holdings.indices {
            let sym = portfolio.holdings[idx].symbol
            if let q = fetched[sym] {
                if (portfolio.holdings[idx].name.isEmpty || portfolio.holdings[idx].name == sym) && !q.name.isEmpty {
                    portfolio.holdings[idx].name = q.name
                    changed = true
                }
                if portfolio.holdings[idx].market == .auto && q.market != .auto {
                    portfolio.holdings[idx].market = q.market
                    changed = true
                }
            }
        }
        if changed {
            StorageService.shared.save(portfolio)
        }

        recomputeSummary()
        statusText = "更新 \(StockFormatters.taipeiTimeString()) (\(summary.liveCount)/\(portfolio.holdings.count))"

        if liveActivityManager.isActivityActive {
            await liveActivityManager.updateLocal(
                summary: summary,
                displayMode: portfolio.settings.islandDisplayMode
            )
        }
    }

    func lookupSymbol(_ symbol: String, market: StockMarket = .auto) async -> StockQuote? {
        await quoteService.lookupSingle(symbol: symbol, market: market)
    }

    func upsertHolding(_ holding: StockHolding, mergeIfDuplicate: Bool) {
        let cleanSymbol = holding.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        var item = holding
        item.symbol = cleanSymbol

        if let existingIndex = portfolio.holdings.firstIndex(where: { $0.id == item.id }) {
            portfolio.holdings[existingIndex] = item
        } else if let dupIndex = portfolio.holdings.firstIndex(where: { $0.symbol == cleanSymbol }), mergeIfDuplicate {
            let old = portfolio.holdings[dupIndex]
            let totalShares = old.shares + item.shares
            let weightedAvg = totalShares > 0
                ? ((Double(old.shares) * old.averageCost) + (Double(item.shares) * item.averageCost)) / Double(totalShares)
                : item.averageCost
            portfolio.holdings[dupIndex].shares = totalShares
            portfolio.holdings[dupIndex].averageCost = weightedAvg
            if !item.name.isEmpty {
                portfolio.holdings[dupIndex].name = item.name
            }
            if item.market != .auto {
                portfolio.holdings[dupIndex].market = item.market
            }
        } else if let dupIndex = portfolio.holdings.firstIndex(where: { $0.symbol == cleanSymbol }) {
            portfolio.holdings[dupIndex] = item
        } else {
            portfolio.holdings.append(item)
        }

        persistAndSync(refresh: true)
    }

    func deleteHoldings(at offsets: IndexSet) {
        portfolio.holdings.remove(atOffsets: offsets)
        persistAndSync(refresh: false)
    }

    func deleteHolding(_ holding: StockHolding) {
        portfolio.holdings.removeAll { $0.id == holding.id }
        persistAndSync(refresh: false)
    }

    func updateSettings(_ newSettings: AppSettings) {
        let intervalChanged = portfolio.settings.refreshSeconds != newSettings.refreshSeconds
        portfolio.settings = newSettings
        persistAndSync(refresh: false)
        if intervalChanged {
            startPolling()
        }
    }

    func cycleIslandDisplayMode() {
        let all = IslandDisplayMode.allCases
        if let idx = all.firstIndex(of: portfolio.settings.islandDisplayMode) {
            let next = all[(idx + 1) % all.count]
            portfolio.settings.islandDisplayMode = next
            persistAndSync(refresh: false)
        }
    }

    func toggleAppPrivacy() {
        portfolio.settings.hideAmountsInApp.toggle()
        StorageService.shared.save(portfolio)
    }

    func toggleDynamicIsland() async {
        if liveActivityManager.isActivityActive {
            await liveActivityManager.stop(summary: summary, settings: portfolio.settings)
        } else {
            if quotes.isEmpty && !portfolio.holdings.isEmpty {
                await refreshQuotes()
            }
            await liveActivityManager.start(
                summary: summary,
                holdings: portfolio.holdings,
                settings: portfolio.settings
            )
        }
    }

    func hasDuplicateSymbol(_ symbol: String, excludingId: UUID?) -> Bool {
        let clean = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return portfolio.holdings.contains { $0.symbol == clean && $0.id != excludingId }
    }

    private func recomputeSummary() {
        summary = PortfolioSummary.build(
            holdings: portfolio.holdings,
            quotes: quotes,
            settings: portfolio.settings
        )
    }

    private func persistAndSync(refresh: Bool) {
        StorageService.shared.save(portfolio)
        recomputeSummary()
        Task {
            if refresh {
                await refreshQuotes()
            } else if liveActivityManager.isActivityActive {
                await liveActivityManager.updateLocal(
                    summary: summary,
                    displayMode: portfolio.settings.islandDisplayMode
                )
            }
            await liveActivityManager.syncConfigToBackend(
                holdings: portfolio.holdings,
                settings: portfolio.settings
            )
        }
    }
}
