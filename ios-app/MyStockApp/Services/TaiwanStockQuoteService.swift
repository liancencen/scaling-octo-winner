import Foundation

actor TaiwanStockQuoteService {
    private let session: URLSession
    private var marketCache: [String: StockMarket] = [:]
    private var cookiePrimedAt: Date = .distantPast

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 20
        config.httpCookieAcceptPolicy = .always
        config.httpShouldSetCookies = true
        config.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148",
            "Accept": "application/json, text/plain, */*"
        ]
        self.session = URLSession(configuration: config)
    }

    func fetchQuotes(for holdings: [StockHolding]) async -> [String: StockQuote] {
        guard !holdings.isEmpty else { return [:] }

        var result: [String: StockQuote] = [:]
        await primeTwseCookieIfNeeded()

        // 1. 準備 TWSE MIS 查詢通道
        var channels: [String] = []
        var uniqueHoldings: [String: StockHolding] = [:]
        for h in holdings {
            let sym = h.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard !sym.isEmpty else { continue }
            uniqueHoldings[sym] = h

            let preferred = h.market != .auto ? h.market : marketCache[sym]
            if preferred == .tse {
                channels.append("tse_\(sym).tw")
            } else if preferred == .otc {
                channels.append("otc_\(sym).tw")
            } else {
                channels.append("tse_\(sym).tw")
                channels.append("otc_\(sym).tw")
            }
        }

        // 分批呼叫 TWSE MIS（每批最多 30 個通道）
        let batchSize = 30
        var idx = 0
        while idx < channels.count {
            let end = min(idx + batchSize, channels.count)
            let batch = Array(channels[idx..<end])
            let batchQuotes = await fetchTwseBatch(channels: batch)
            for (sym, q) in batchQuotes {
                if let existing = result[sym], existing.isValid && !q.isValid {
                    continue
                }
                result[sym] = q
                if q.market != .auto {
                    marketCache[sym] = q.market
                }
            }
            idx = end
        }

        // 2. 對未取得有效現價的標的，使用 Yahoo Finance Chart API 備援
        let missing = uniqueHoldings.values.filter { h in
            guard let existing = result[h.symbol] else { return true }
            return !existing.isValid
        }

        for h in missing {
            let existing = result[h.symbol]
            if let fallback = await fetchYahooFallback(symbol: h.symbol, preferredMarket: h.market, existingTwse: existing) {
                result[h.symbol] = fallback
                if fallback.market != .auto {
                    marketCache[h.symbol] = fallback.market
                }
            }
        }

        return result
    }

    func lookupSingle(symbol: String, market: StockMarket = .auto) async -> StockQuote? {
        let clean = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !clean.isEmpty else { return nil }
        let temp = StockHolding(symbol: clean, market: market, shares: 1000, averageCost: 0)
        let quotes = await fetchQuotes(for: [temp])
        return quotes[clean]
    }

    private func primeTwseCookieIfNeeded() async {
        if Date().timeIntervalSince(cookiePrimedAt) < 900 {
            return
        }
        guard let url = URL(string: "https://mis.twse.com.tw/stock/index.jsp") else { return }
        var req = URLRequest(url: url)
        req.setValue("https://mis.twse.com.tw/stock/index.jsp", forHTTPHeaderField: "Referer")
        _ = try? await session.data(for: req)
        cookiePrimedAt = Date()
    }

    private func fetchTwseBatch(channels: [String]) async -> [String: StockQuote] {
        guard !channels.isEmpty else { return [:] }
        let exCh = channels.joined(separator: "|")
        var comps = URLComponents(string: "https://mis.twse.com.tw/stock/api/getStockInfo.jsp")
        comps?.queryItems = [
            URLQueryItem(name: "ex_ch", value: exCh),
            URLQueryItem(name: "json", value: "1"),
            URLQueryItem(name: "delay", value: "0"),
            URLQueryItem(name: "_", value: "\(Int(Date().timeIntervalSince1970 * 1000))")
        ]
        guard let url = comps?.url else { return [:] }

        var req = URLRequest(url: url)
        req.setValue("https://mis.twse.com.tw/stock/index.jsp", forHTTPHeaderField: "Referer")

        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return [:]
            }
            guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let msgArray = root["msgArray"] as? [[String: Any]] else {
                return [:]
            }

            var quotes: [String: StockQuote] = [:]
            for item in msgArray {
                guard let sym = (item["c"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
                      !sym.isEmpty else { continue }

                let name = (item["n"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? sym
                let ex = (item["ex"] as? String)?.lowercased() ?? ""
                let market: StockMarket = ex == "tse" ? .tse : (ex == "otc" ? .otc : .auto)

                let prevClose = parseDouble(item["y"])
                var price = parseDouble(item["z"])
                if price <= 0 {
                    // 盤中若暫無撮合價，依序嘗試買一價、賣一價、昨收
                    let bestBid = parseFirstPipeDouble(item["b"])
                    let bestAsk = parseFirstPipeDouble(item["a"])
                    if bestBid > 0 {
                        price = bestBid
                    } else if bestAsk > 0 {
                        price = bestAsk
                    } else if prevClose > 0 {
                        price = prevClose
                    }
                }

                let quote = StockQuote(
                    symbol: sym,
                    name: name,
                    market: market,
                    currentPrice: price,
                    previousClose: prevClose,
                    openPrice: parseDouble(item["o"]),
                    highPrice: parseDouble(item["h"]),
                    lowPrice: parseDouble(item["l"]),
                    quoteTime: (item["t"] as? String) ?? "",
                    source: "TWSE"
                )
                quotes[sym] = quote
            }
            return quotes
        } catch {
            return [:]
        }
    }

    private func fetchYahooFallback(symbol: String, preferredMarket: StockMarket, existingTwse: StockQuote?) async -> StockQuote? {
        let suffixes: [(String, StockMarket)]
        switch preferredMarket {
        case .tse:
            suffixes = [(".TW", .tse), (".TWO", .otc)]
        case .otc:
            suffixes = [(".TWO", .otc), (".TW", .tse)]
        case .auto:
            suffixes = [(".TW", .tse), (".TWO", .otc)]
        }

        for (suffix, market) in suffixes {
            let encoded = "\(symbol)\(suffix)".addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "\(symbol)\(suffix)"
            guard let url = URL(string: "https://query1.finance.yahoo.com/v8/finance/chart/\(encoded)?interval=1m&range=1d") else {
                continue
            }
            do {
                let (data, response) = try await session.data(from: url)
                guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                    continue
                }
                guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let chart = root["chart"] as? [String: Any],
                      let results = chart["result"] as? [[String: Any]],
                      let first = results.first,
                      let meta = first["meta"] as? [String: Any] else {
                    continue
                }

                let price = parseDouble(meta["regularMarketPrice"])
                guard price > 0 else { continue }

                var prevClose = parseDouble(meta["chartPreviousClose"])
                if prevClose <= 0 {
                    prevClose = parseDouble(meta["previousClose"])
                }
                if let twsePrev = existingTwse?.previousClose, twsePrev > 0 {
                    prevClose = twsePrev
                }

                let resolvedName: String
                if let twseName = existingTwse?.name, !twseName.isEmpty, twseName != symbol {
                    resolvedName = twseName
                } else if let shortName = meta["shortName"] as? String, !shortName.isEmpty {
                    resolvedName = shortName
                } else {
                    resolvedName = symbol
                }

                return StockQuote(
                    symbol: symbol,
                    name: resolvedName,
                    market: market,
                    currentPrice: price,
                    previousClose: prevClose,
                    openPrice: parseDouble(meta["regularMarketOpen"]),
                    highPrice: parseDouble(meta["regularMarketDayHigh"]),
                    lowPrice: parseDouble(meta["regularMarketDayLow"]),
                    quoteTime: StockFormatters.taipeiTimeString(),
                    source: "Yahoo"
                )
            } catch {
                continue
            }
        }
        return existingTwse
    }

    private func parseDouble(_ raw: Any?) -> Double {
        if let num = raw as? Double { return num }
        if let num = raw as? Int { return Double(num) }
        if let str = raw as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed == "-" || trimmed == "--" { return 0 }
            return Double(trimmed) ?? 0
        }
        return 0
    }

    private func parseFirstPipeDouble(_ raw: Any?) -> Double {
        guard let str = raw as? String else { return 0 }
        for part in str.split(separator: "_") {
            let val = Double(part.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            if val > 0 { return val }
        }
        return 0
    }
}
