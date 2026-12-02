import ActivityKit
import Foundation

public enum IslandDisplayMode: String, Codable, CaseIterable, Identifiable, Hashable {
    case amount
    case percent
    case masked

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .amount: return "今日損益金額"
        case .percent: return "今日漲跌幅 %"
        case .masked: return "隱私遮罩"
        }
    }

    public var shortLabel: String {
        switch self {
        case .amount: return "金額"
        case .percent: return "百分比"
        case .masked: return "遮罩"
        }
    }
}

public struct TopHoldingState: Codable, Hashable, Identifiable {
    public var id: String { symbol }
    public var symbol: String
    public var name: String
    public var changePercent: Double
    public var todayPnL: Double

    public init(symbol: String, name: String, changePercent: Double, todayPnL: Double) {
        self.symbol = symbol
        self.name = name
        self.changePercent = changePercent
        self.todayPnL = todayPnL
    }
}

public struct StockLiveActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public var todayPnL: Double
        public var todayPnLPercent: Double
        public var totalUnrealizedPnL: Double
        public var totalUnrealizedPnLPercent: Double
        public var totalMarketValue: Double
        public var updatedTime: String
        public var marketStatus: String
        public var displayMode: IslandDisplayMode
        public var topMovers: [TopHoldingState]

        public init(
            todayPnL: Double,
            todayPnLPercent: Double,
            totalUnrealizedPnL: Double,
            totalUnrealizedPnLPercent: Double,
            totalMarketValue: Double,
            updatedTime: String,
            marketStatus: String,
            displayMode: IslandDisplayMode,
            topMovers: [TopHoldingState]
        ) {
            self.todayPnL = todayPnL
            self.todayPnLPercent = todayPnLPercent
            self.totalUnrealizedPnL = totalUnrealizedPnL
            self.totalUnrealizedPnLPercent = totalUnrealizedPnLPercent
            self.totalMarketValue = totalMarketValue
            self.updatedTime = updatedTime
            self.marketStatus = marketStatus
            self.displayMode = displayMode
            self.topMovers = topMovers
        }
    }

    public var portfolioName: String

    public init(portfolioName: String = "台股即時損益") {
        self.portfolioName = portfolioName
    }
}
