using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using MyStockWidget.Models;

namespace MyStockWidget.Services;

public sealed class TaiwanStockQuoteService : IDisposable
{
    private readonly HttpClient _twseClient;
    private readonly HttpClient _yahooClient;
    private readonly ConcurrentDictionary<string, string> _resolvedMarketCache = new(StringComparer.OrdinalIgnoreCase);
    private readonly ConcurrentDictionary<string, StockQuote> _lastGoodQuotes = new(StringComparer.OrdinalIgnoreCase);
    private readonly SemaphoreSlim _cookieInitLock = new(1, 1);
    private DateTime _lastCookiePrimeUtc = DateTime.MinValue;

    public TaiwanStockQuoteService()
    {
        var twseHandler = new HttpClientHandler
        {
            UseCookies = true,
            CookieContainer = new CookieContainer(),
            AutomaticDecompression = DecompressionMethods.All
        };

        _twseClient = new HttpClient(twseHandler)
        {
            Timeout = TimeSpan.FromSeconds(10)
        };
        _twseClient.DefaultRequestHeaders.UserAgent.ParseAdd(
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36");
        _twseClient.DefaultRequestHeaders.Referrer = new Uri("https://mis.twse.com.tw/stock/index.jsp");
        _twseClient.DefaultRequestHeaders.Accept.ParseAdd("application/json, text/javascript, */*; q=0.01");

        var yahooHandler = new HttpClientHandler
        {
            AutomaticDecompression = DecompressionMethods.All
        };
        _yahooClient = new HttpClient(yahooHandler)
        {
            Timeout = TimeSpan.FromSeconds(10)
        };
        _yahooClient.DefaultRequestHeaders.UserAgent.ParseAdd(
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36");
    }

    public async Task<Dictionary<string, StockQuote>> FetchQuotesAsync(
        IEnumerable<StockHolding> holdings,
        CancellationToken cancellationToken = default)
    {
        var uniqueHoldings = holdings
            .Where(h => !string.IsNullOrWhiteSpace(h.Symbol))
            .GroupBy(h => h.Symbol.Trim().ToUpperInvariant(), StringComparer.OrdinalIgnoreCase)
            .Select(g => g.First())
            .ToList();

        var result = new Dictionary<string, StockQuote>(StringComparer.OrdinalIgnoreCase);
        if (uniqueHoldings.Count == 0)
        {
            return result;
        }

        // 1. Primary source: TWSE MIS real-time API
        var twseQuotes = await FetchFromTwseMisAsync(uniqueHoldings, cancellationToken);
        foreach (var kv in twseQuotes)
        {
            result[kv.Key] = kv.Value;
        }

        // 2. Fallback: for any symbol missing a valid price (e.g. TWSE z == "-" or network hiccup), query Yahoo Finance
        var needFallback = uniqueHoldings
            .Where(h => !result.TryGetValue(h.Symbol, out var q) || !q.IsValid || q.CurrentPrice <= 0)
            .ToList();

        if (needFallback.Count > 0)
        {
            var tasks = needFallback.Select(h => FetchSingleFromYahooAsync(h, result.GetValueOrDefault(h.Symbol), cancellationToken));
            var fallbackResults = await Task.WhenAll(tasks);

            foreach (var fb in fallbackResults)
            {
                if (fb is null) continue;
                if (fb.IsValid && fb.CurrentPrice > 0)
                {
                    result[fb.Symbol] = fb;
                }
                else if (!result.ContainsKey(fb.Symbol))
                {
                    result[fb.Symbol] = fb;
                }
            }
        }

        // 3. Final safety net: if still missing price for an item that had a previous good quote in this session, reuse it
        foreach (var h in uniqueHoldings)
        {
            if (result.TryGetValue(h.Symbol, out var q) && q.IsValid && q.CurrentPrice > 0)
            {
                _lastGoodQuotes[h.Symbol] = q;
            }
            else if (_lastGoodQuotes.TryGetValue(h.Symbol, out var cached))
            {
                result[h.Symbol] = cached;
            }
        }

        return result;
    }

    public async Task<StockQuote?> LookupSingleAsync(string symbol, string market = "AUTO", CancellationToken cancellationToken = default)
    {
        var clean = (symbol ?? string.Empty).Trim().ToUpperInvariant();
        if (string.IsNullOrEmpty(clean))
        {
            return null;
        }

        var probe = new StockHolding
        {
            Symbol = clean,
            Market = string.IsNullOrWhiteSpace(market) ? "AUTO" : market.Trim().ToUpperInvariant()
        };

        var quotes = await FetchQuotesAsync(new[] { probe }, cancellationToken);
        return quotes.GetValueOrDefault(clean);
    }

    private async Task EnsureTwseCookiesAsync(CancellationToken cancellationToken)
    {
        if ((DateTime.UtcNow - _lastCookiePrimeUtc) < TimeSpan.FromMinutes(20))
        {
            return;
        }

        await _cookieInitLock.WaitAsync(cancellationToken);
        try
        {
            if ((DateTime.UtcNow - _lastCookiePrimeUtc) < TimeSpan.FromMinutes(20))
            {
                return;
            }

            using var resp = await _twseClient.GetAsync("https://mis.twse.com.tw/stock/index.jsp", cancellationToken);
            _lastCookiePrimeUtc = DateTime.UtcNow;
        }
        catch
        {
            // Ignore prime failure; API call will still be attempted or fall back to Yahoo
        }
        finally
        {
            _cookieInitLock.Release();
        }
    }

    private async Task<Dictionary<string, StockQuote>> FetchFromTwseMisAsync(
        List<StockHolding> holdings,
        CancellationToken cancellationToken)
    {
        var results = new Dictionary<string, StockQuote>(StringComparer.OrdinalIgnoreCase);

        try
        {
            await EnsureTwseCookiesAsync(cancellationToken);

            var channels = new List<string>();
            foreach (var h in holdings)
            {
                var market = h.Market?.ToUpperInvariant() ?? "AUTO";
                if (market == "TSE")
                {
                    channels.Add($"tse_{h.Symbol}.tw");
                }
                else if (market == "OTC")
                {
                    channels.Add($"otc_{h.Symbol}.tw");
                }
                else if (_resolvedMarketCache.TryGetValue(h.Symbol, out var cachedMarket))
                {
                    channels.Add($"{cachedMarket}_{h.Symbol}.tw");
                }
                else
                {
                    channels.Add($"tse_{h.Symbol}.tw");
                    channels.Add($"otc_{h.Symbol}.tw");
                }
            }

            const int batchSize = 30;
            for (var i = 0; i < channels.Count; i += batchSize)
            {
                var batch = channels.Skip(i).Take(batchSize);
                var exCh = string.Join("|", batch);
                var ts = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
                var url = $"https://mis.twse.com.tw/stock/api/getStockInfo.jsp?ex_ch={Uri.EscapeDataString(exCh)}&json=1&delay=0&_={ts}";

                using var resp = await _twseClient.GetAsync(url, cancellationToken);
                if (!resp.IsSuccessStatusCode)
                {
                    continue;
                }

                await using var stream = await resp.Content.ReadAsStreamAsync(cancellationToken);
                using var doc = await JsonDocument.ParseAsync(stream, cancellationToken: cancellationToken);

                if (!doc.RootElement.TryGetProperty("msgArray", out var msgArray) || msgArray.ValueKind != JsonValueKind.Array)
                {
                    continue;
                }

                foreach (var item in msgArray.EnumerateArray())
                {
                    var code = GetString(item, "c").ToUpperInvariant();
                    if (string.IsNullOrWhiteSpace(code)) continue;

                    var ex = GetString(item, "ex").ToLowerInvariant();
                    var name = GetString(item, "n");
                    var tradeTime = GetString(item, "t");
                    var prevClose = ParseDecimal(GetString(item, "y"));
                    var lastPrice = ParseDecimal(GetString(item, "z"));
                    var openPrice = ParseNullableDecimal(GetString(item, "o"));
                    var highPrice = ParseNullableDecimal(GetString(item, "h"));
                    var lowPrice = ParseNullableDecimal(GetString(item, "l"));

                    if (ex is "tse" or "otc")
                    {
                        _resolvedMarketCache[code] = ex;
                    }

                    // If z is "-" (common during pre-market / odd ticks), check if we have last valid price or valid best bid/ask
                    var hasDirectTrade = lastPrice > 0;
                    decimal effectivePrice = lastPrice;
                    if (!hasDirectTrade && _lastGoodQuotes.TryGetValue(code, out var prevGood) && prevGood.CurrentPrice > 0)
                    {
                        effectivePrice = prevGood.CurrentPrice;
                    }

                    var candidate = new StockQuote
                    {
                        Symbol = code,
                        Name = name,
                        Market = ex.ToUpperInvariant(),
                        CurrentPrice = effectivePrice,
                        PreviousClose = prevClose,
                        OpenPrice = openPrice,
                        HighPrice = highPrice,
                        LowPrice = lowPrice,
                        TradeTime = tradeTime,
                        Source = "TWSE",
                        IsValid = hasDirectTrade && prevClose > 0
                    };

                    // Keep the entry that has valid data if both tse & otc were queried
                    if (!results.TryGetValue(code, out var existing) || (!existing.IsValid && (candidate.IsValid || !string.IsNullOrEmpty(candidate.Name))))
                    {
                        results[code] = candidate;
                    }
                }
            }
        }
        catch
        {
            // Fallback will handle missing quotes
        }

        return results;
    }

    private async Task<StockQuote?> FetchSingleFromYahooAsync(
        StockHolding holding,
        StockQuote? partialTwse,
        CancellationToken cancellationToken)
    {
        var suffixes = ResolveYahooSuffixes(holding, partialTwse);

        foreach (var suffix in suffixes)
        {
            try
            {
                var url = $"https://query1.finance.yahoo.com/v8/finance/chart/{Uri.EscapeDataString(holding.Symbol + suffix)}?interval=1m&range=1d";
                using var resp = await _yahooClient.GetAsync(url, cancellationToken);
                if (!resp.IsSuccessStatusCode)
                {
                    continue;
                }

                await using var stream = await resp.Content.ReadAsStreamAsync(cancellationToken);
                using var doc = await JsonDocument.ParseAsync(stream, cancellationToken: cancellationToken);

                if (!doc.RootElement.TryGetProperty("chart", out var chart) ||
                    !chart.TryGetProperty("result", out var resultArr) ||
                    resultArr.ValueKind != JsonValueKind.Array ||
                    resultArr.GetArrayLength() == 0)
                {
                    continue;
                }

                var first = resultArr[0];
                if (!first.TryGetProperty("meta", out var meta))
                {
                    continue;
                }

                var price = GetJsonDecimal(meta, "regularMarketPrice");
                var prevClose = GetJsonDecimal(meta, "chartPreviousClose");
                if (prevClose <= 0)
                {
                    prevClose = GetJsonDecimal(meta, "previousClose");
                }

                // Prefer TWSE previous close if available (exact Taiwan exchange ref price)
                if (partialTwse is { PreviousClose: > 0 })
                {
                    prevClose = partialTwse.PreviousClose;
                }

                if (price <= 0)
                {
                    continue;
                }

                var market = suffix == ".TWO" ? "OTC" : "TSE";
                _resolvedMarketCache[holding.Symbol] = market.ToLowerInvariant();

                var yahooName = GetString(meta, "shortName");
                if (string.IsNullOrWhiteSpace(yahooName))
                {
                    yahooName = GetString(meta, "longName");
                }

                var displayName = !string.IsNullOrWhiteSpace(partialTwse?.Name)
                    ? partialTwse!.Name
                    : (!string.IsNullOrWhiteSpace(holding.Name) ? holding.Name : yahooName);

                var tradeTime = partialTwse?.TradeTime ?? string.Empty;
                if (string.IsNullOrWhiteSpace(tradeTime) && meta.TryGetProperty("regularMarketTime", out var rmt) && rmt.TryGetInt64(out var unixSec))
                {
                    tradeTime = DateTimeOffset.FromUnixTimeSeconds(unixSec).ToLocalTime().ToString("HH:mm:ss");
                }

                return new StockQuote
                {
                    Symbol = holding.Symbol,
                    Name = displayName,
                    Market = market,
                    CurrentPrice = price,
                    PreviousClose = prevClose > 0 ? prevClose : price,
                    OpenPrice = partialTwse?.OpenPrice ?? GetNullableJsonDecimal(meta, "regularMarketOpen"),
                    HighPrice = GetNullableJsonDecimal(meta, "regularMarketDayHigh"),
                    LowPrice = GetNullableJsonDecimal(meta, "regularMarketDayLow"),
                    TradeTime = tradeTime,
                    Source = "Yahoo",
                    IsValid = true
                };
            }
            catch
            {
                // Try next suffix
            }
        }

        // If TWSE at least gave us previous close (e.g., before first trade of the day), use previous close as fallback price
        if (partialTwse is { PreviousClose: > 0 })
        {
            return new StockQuote
            {
                Symbol = partialTwse.Symbol,
                Name = partialTwse.Name,
                Market = partialTwse.Market,
                CurrentPrice = partialTwse.CurrentPrice > 0 ? partialTwse.CurrentPrice : partialTwse.PreviousClose,
                PreviousClose = partialTwse.PreviousClose,
                TradeTime = partialTwse.TradeTime,
                Source = "TWSE(參考價)",
                IsValid = true
            };
        }

        return new StockQuote
        {
            Symbol = holding.Symbol,
            Name = holding.Name,
            IsValid = false,
            ErrorMessage = "無法取得報價"
        };
    }

    private string[] ResolveYahooSuffixes(StockHolding holding, StockQuote? partialTwse)
    {
        var market = !string.IsNullOrWhiteSpace(partialTwse?.Market)
            ? partialTwse!.Market.ToUpperInvariant()
            : holding.Market?.ToUpperInvariant() ?? "AUTO";

        if (market == "TSE") return new[] { ".TW", ".TWO" };
        if (market == "OTC") return new[] { ".TWO", ".TW" };

        if (_resolvedMarketCache.TryGetValue(holding.Symbol, out var cached))
        {
            return cached == "otc" ? new[] { ".TWO", ".TW" } : new[] { ".TW", ".TWO" };
        }

        return new[] { ".TW", ".TWO" };
    }

    private static string GetString(JsonElement el, string prop)
    {
        if (!el.TryGetProperty(prop, out var val)) return string.Empty;
        return val.ValueKind == JsonValueKind.String ? (val.GetString() ?? string.Empty).Trim() : val.ToString();
    }

    private static decimal ParseDecimal(string text)
    {
        if (string.IsNullOrWhiteSpace(text) || text == "-") return 0m;
        return decimal.TryParse(text, NumberStyles.Any, CultureInfo.InvariantCulture, out var d) ? d : 0m;
    }

    private static decimal? ParseNullableDecimal(string text)
    {
        var d = ParseDecimal(text);
        return d > 0 ? d : null;
    }

    private static decimal GetJsonDecimal(JsonElement el, string prop)
    {
        if (!el.TryGetProperty(prop, out var val)) return 0m;
        if (val.ValueKind == JsonValueKind.Number && val.TryGetDecimal(out var d)) return d;
        if (val.ValueKind == JsonValueKind.String) return ParseDecimal(val.GetString() ?? string.Empty);
        return 0m;
    }

    private static decimal? GetNullableJsonDecimal(JsonElement el, string prop)
    {
        var d = GetJsonDecimal(el, prop);
        return d > 0 ? d : null;
    }

    public void Dispose()
    {
        _twseClient.Dispose();
        _yahooClient.Dispose();
        _cookieInitLock.Dispose();
    }
}
