import Foundation

public enum StockMarket: String, Codable, CaseIterable, Identifiable, Hashable {
    case auto = "AUTO"
    case tse = "TSE"
    case otc = "OTC"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .auto: return "自動偵測"
        case .tse: return "上市 (TSE)"
        case .otc: return "上櫃 (OTC)"
        }
    }
}

public struct StockHolding: Codable, Identifiable, Hashable {
    public var id: UUID
    public var symbol: String
    public var name: String
    public var market: StockMarket
    public var shares: Int
    public var averageCost: Double
    public var isEtf: Bool

    public init(
        id: UUID = UUID(),
        symbol: String,
        name: String = "",
        market: StockMarket = .auto,
        shares: Int,
        averageCost: Double,
        isEtf: Bool = false
    ) {
        self.id = id
        self.symbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.name = name
        self.market = market
        self.shares = max(0, shares)
        self.averageCost = max(0, averageCost)
        self.isEtf = isEtf
    }
}

public struct AppSettings: Codable, Hashable {
    public var refreshSeconds: Int
    public var islandDisplayMode: IslandDisplayMode
    public var hideAmountsInApp: Bool
    public var keepScreenAwake: Bool
    public var includeFeesAndTax: Bool
    public var brokerFeeRate: Double
    public var feeDiscount: Double
    public var pushWorkerUrl: String
    public var pushWorkerSecret: String

    public init(
        refreshSeconds: Int = 10,
        islandDisplayMode: IslandDisplayMode = .amount,
        hideAmountsInApp: Bool = false,
        keepScreenAwake: Bool = false,
        includeFeesAndTax: Bool = true,
        brokerFeeRate: Double = 0.001425,
        feeDiscount: Double = 0.6,
        pushWorkerUrl: String = "",
        pushWorkerSecret: String = ""
    ) {
        self.refreshSeconds = refreshSeconds
        self.islandDisplayMode = islandDisplayMode
        self.hideAmountsInApp = hideAmountsInApp
        self.keepScreenAwake = keepScreenAwake
        self.includeFeesAndTax = includeFeesAndTax
        self.brokerFeeRate = brokerFeeRate
        self.feeDiscount = feeDiscount
        self.pushWorkerUrl = pushWorkerUrl
        self.pushWorkerSecret = pushWorkerSecret
    }
}

public struct PortfolioData: Codable, Hashable {
    public var holdings: [StockHolding]
    public var settings: AppSettings

    public init(holdings: [StockHolding] = [], settings: AppSettings = AppSettings()) {
        self.holdings = holdings
        self.settings = settings
    }
}

public struct StockQuote: Hashable {
    public var symbol: String
    public var name: String
    public var market: StockMarket
    public var currentPrice: Double
    public var previousClose: Double
    public var openPrice: Double
    public var highPrice: Double
    public var lowPrice: Double
    public var quoteTime: String
    public var source: String

    public var isValid: Bool { currentPrice > 0 }
}

public struct HoldingSnapshot: Identifiable, Hashable {
    public var id: UUID { holding.id }
    public var holding: StockHolding
    public var quote: StockQuote?
    public var displayName: String
    public var currentPrice: Double
    public var previousClose: Double
    public var costBasis: Double
    public var marketValue: Double
    public var todayPnL: Double
    public var todayPnLPercent: Double
    public var unrealizedPnL: Double
    public var unrealizedPnLPercent: Double
    public var priceChange: Double
    public var priceChangePercent: Double
    public var hasLiveQuote: Bool

    public static func calculate(holding: StockHolding, quote: StockQuote?, settings: AppSettings) -> HoldingSnapshot {
        let shares = Double(holding.shares)
        let hasLive = (quote?.isValid == true)
        let currentPrice = hasLive ? (quote?.currentPrice ?? holding.averageCost) : holding.averageCost
        let prevClose: Double
        if let q = quote, q.previousClose > 0 {
            prevClose = q.previousClose
        } else {
            prevClose = currentPrice
        }

        let rawCost = shares * holding.averageCost
        let marketValue = shares * currentPrice
        let prevValue = shares * prevClose

        let effectiveFeeRate = settings.brokerFeeRate * settings.feeDiscount
        let buyFee = settings.includeFeesAndTax ? max(20.0, floor(rawCost * effectiveFeeRate)) : 0.0
        let sellFee = settings.includeFeesAndTax ? max(20.0, floor(marketValue * effectiveFeeRate)) : 0.0
        let isEtf = holding.isEtf || holding.symbol.hasPrefix("00")
        let taxRate = isEtf ? 0.001 : 0.003
        let sellTax = settings.includeFeesAndTax ? floor(marketValue * taxRate) : 0.0

        let totalCost = rawCost + buyFee
        let netMarketValue = marketValue - sellFee - sellTax

        let todayPnL = hasLive ? (marketValue - prevValue) : 0.0
        let todayPct = (hasLive && prevValue > 0) ? (todayPnL / prevValue * 100.0) : 0.0

        let unrealizedPnL = netMarketValue - totalCost
        let unrealizedPct = totalCost > 0 ? (unrealizedPnL / totalCost * 100.0) : 0.0

        let priceChange = hasLive ? (currentPrice - prevClose) : 0.0
        let priceChangePct = (hasLive && prevClose > 0) ? (priceChange / prevClose * 100.0) : 0.0

        let resolvedName: String
        if let qName = quote?.name, !qName.isEmpty {
            resolvedName = qName
        } else if !holding.name.isEmpty {
            resolvedName = holding.name
        } else {
            resolvedName = holding.symbol
        }

        return HoldingSnapshot(
            holding: holding,
            quote: quote,
            displayName: resolvedName,
            currentPrice: currentPrice,
            previousClose: prevClose,
            costBasis: totalCost,
            marketValue: marketValue,
            todayPnL: todayPnL,
            todayPnLPercent: todayPct,
            unrealizedPnL: unrealizedPnL,
            unrealizedPnLPercent: unrealizedPct,
            priceChange: priceChange,
            priceChangePercent: priceChangePct,
            hasLiveQuote: hasLive
        )
    }
}

public struct PortfolioSummary: Hashable {
    public var items: [HoldingSnapshot]
    public var totalCost: Double
    public var totalMarketValue: Double
    public var totalPreviousValue: Double
    public var todayPnL: Double
    public var todayPnLPercent: Double
    public var totalUnrealizedPnL: Double
    public var totalUnrealizedPnLPercent: Double
    public var liveCount: Int
    public var updatedAt: Date

    public static func build(holdings: [StockHolding], quotes: [String: StockQuote], settings: AppSettings) -> PortfolioSummary {
        let items = holdings.map { holding in
            HoldingSnapshot.calculate(holding: holding, quote: quotes[holding.symbol], settings: settings)
        }
        let totalCost = items.reduce(0) { $0 + $1.costBasis }
        let totalMV = items.reduce(0) { $0 + $1.marketValue }
        let totalPrev = items.reduce(0) { $0 + Double($1.holding.shares) * $1.previousClose }
        let todayPnL = items.reduce(0) { $0 + $1.todayPnL }
        let todayPct = totalPrev > 0 ? (todayPnL / totalPrev * 100.0) : 0.0
        let totalUnrealized = items.reduce(0) { $0 + $1.unrealizedPnL }
        let totalUnrealizedPct = totalCost > 0 ? (totalUnrealized / totalCost * 100.0) : 0.0
        let liveCount = items.filter { $0.hasLiveQuote }.count

        return PortfolioSummary(
            items: items,
            totalCost: totalCost,
            totalMarketValue: totalMV,
            totalPreviousValue: totalPrev,
            todayPnL: todayPnL,
            todayPnLPercent: todayPct,
            totalUnrealizedPnL: totalUnrealized,
            totalUnrealizedPnLPercent: totalUnrealizedPct,
            liveCount: liveCount,
            updatedAt: Date()
        )
    }

    public func toLiveActivityState(displayMode: IslandDisplayMode) -> StockLiveActivityAttributes.ContentState {
        let sortedTop = items
            .sorted { abs($0.todayPnL) > abs($1.todayPnL) }
            .prefix(3)
            .map {
                TopHoldingState(
                    symbol: $0.holding.symbol,
                    name: $0.displayName,
                    changePercent: $0.priceChangePercent,
                    todayPnL: $0.todayPnL
                )
            }

        return StockLiveActivityAttributes.ContentState(
            todayPnL: todayPnL,
            todayPnLPercent: todayPnLPercent,
            totalUnrealizedPnL: totalUnrealizedPnL,
            totalUnrealizedPnLPercent: totalUnrealizedPnLPercent,
            totalMarketValue: totalMarketValue,
            updatedTime: StockFormatters.taipeiTimeString(from: updatedAt),
            marketStatus: StockFormatters.taiwanMarketStatus(for: updatedAt),
            displayMode: displayMode,
            topMovers: Array(sortedTop)
        )
    }
}
