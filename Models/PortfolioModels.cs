using System;
using System.Collections.Generic;

namespace MyStockWidget.Models;

public sealed class StockHolding
{
    public string Id { get; set; } = Guid.NewGuid().ToString("N");
    public string Symbol { get; set; } = string.Empty;
    public string Name { get; set; } = string.Empty;
    /// <summary>
    /// AUTO, TSE (上市), or OTC (上櫃)
    /// </summary>
    public string Market { get; set; } = "AUTO";
    public decimal Shares { get; set; }
    public decimal AverageCost { get; set; }
    public bool IsEtf { get; set; }

    public static bool GuessIsEtf(string symbol)
    {
        var clean = symbol.Trim();
        return clean.StartsWith("00", StringComparison.OrdinalIgnoreCase);
    }
}

public sealed class AppSettings
{
    public int RefreshIntervalSeconds { get; set; } = 10;
    public double WindowOpacity { get; set; } = 0.94;
    public bool AlwaysOnTop { get; set; } = true;
    public bool IncludeFeeAndTax { get; set; } = false;
    public decimal FeeDiscount { get; set; } = 0.6m;
    public decimal MinFee { get; set; } = 20m;
    public bool PrivacyMode { get; set; } = false;
    public bool IsExpanded { get; set; } = false;
    public double? WindowLeft { get; set; }
    public double? WindowTop { get; set; }
}

public sealed class PortfolioData
{
    public List<StockHolding> Holdings { get; set; } = new();
    public AppSettings Settings { get; set; } = new();
}

public sealed class StockQuote
{
    public string Symbol { get; set; } = string.Empty;
    public string Name { get; set; } = string.Empty;
    public string Market { get; set; } = string.Empty;
    public decimal CurrentPrice { get; set; }
    public decimal PreviousClose { get; set; }
    public decimal? OpenPrice { get; set; }
    public decimal? HighPrice { get; set; }
    public decimal? LowPrice { get; set; }
    public string TradeTime { get; set; } = string.Empty;
    public string Source { get; set; } = string.Empty;
    public bool IsValid { get; set; }
    public string? ErrorMessage { get; set; }
}

public sealed class HoldingSnapshot
{
    public required StockHolding Holding { get; init; }
    public StockQuote? Quote { get; init; }

    public string Symbol => Holding.Symbol;
    public string DisplayName => !string.IsNullOrWhiteSpace(Quote?.Name)
        ? Quote!.Name
        : (!string.IsNullOrWhiteSpace(Holding.Name) ? Holding.Name : Holding.Symbol);

    public bool HasQuote => Quote is { IsValid: true, CurrentPrice: > 0 };
    public decimal CurrentPrice => HasQuote ? Quote!.CurrentPrice : 0m;
    public decimal PreviousClose => HasQuote ? Quote!.PreviousClose : 0m;
    public decimal DayChangePrice => HasQuote && PreviousClose > 0 ? CurrentPrice - PreviousClose : 0m;
    public decimal DayChangePercent => HasQuote && PreviousClose > 0 ? (CurrentPrice - PreviousClose) / PreviousClose * 100m : 0m;

    public decimal MarketValue => HasQuote ? CurrentPrice * Holding.Shares : 0m;
    public decimal CostValue => Holding.AverageCost * Holding.Shares;
    public decimal PreviousValue => HasQuote ? PreviousClose * Holding.Shares : 0m;

    public decimal DayPnl { get; init; }
    public decimal TotalPnl { get; init; }
    public decimal TotalPnlPercent { get; init; }
    public decimal EstimatedFeeAndTax { get; init; }

    public static HoldingSnapshot Calculate(StockHolding holding, StockQuote? quote, AppSettings settings)
    {
        if (quote is not { IsValid: true, CurrentPrice: > 0 })
        {
            return new HoldingSnapshot
            {
                Holding = holding,
                Quote = quote,
                DayPnl = 0m,
                TotalPnl = 0m,
                TotalPnlPercent = 0m,
                EstimatedFeeAndTax = 0m
            };
        }

        var marketValue = quote.CurrentPrice * holding.Shares;
        var costValue = holding.AverageCost * holding.Shares;
        var dayPnl = quote.PreviousClose > 0
            ? (quote.CurrentPrice - quote.PreviousClose) * holding.Shares
            : 0m;

        decimal feeAndTax = 0m;
        decimal baseCost = costValue;
        if (settings.IncludeFeeAndTax && costValue > 0 && marketValue > 0)
        {
            const decimal baseFeeRate = 0.001425m;
            var discount = settings.FeeDiscount <= 0 ? 1m : settings.FeeDiscount;
            var minFee = settings.MinFee < 0 ? 0m : settings.MinFee;

            var buyFee = Math.Max(minFee, Math.Floor(costValue * baseFeeRate * discount));
            var sellFee = Math.Max(minFee, Math.Floor(marketValue * baseFeeRate * discount));
            var taxRate = holding.IsEtf ? 0.001m : 0.003m;
            var sellTax = Math.Floor(marketValue * taxRate);

            feeAndTax = buyFee + sellFee + sellTax;
            baseCost = costValue + buyFee;
        }

        var totalPnl = marketValue - costValue - feeAndTax;
        var totalPnlPct = baseCost > 0 ? (totalPnl / baseCost) * 100m : 0m;

        return new HoldingSnapshot
        {
            Holding = holding,
            Quote = quote,
            DayPnl = dayPnl,
            TotalPnl = totalPnl,
            TotalPnlPercent = totalPnlPct,
            EstimatedFeeAndTax = feeAndTax
        };
    }
}

public sealed class PortfolioSummary
{
    public List<HoldingSnapshot> Items { get; init; } = new();
    public decimal TotalMarketValue { get; init; }
    public decimal TotalCostValue { get; init; }
    public decimal TotalPreviousValue { get; init; }
    public decimal TotalDayPnl { get; init; }
    public decimal TotalDayPnlPercent => TotalPreviousValue > 0 ? (TotalDayPnl / TotalPreviousValue) * 100m : 0m;
    public decimal TotalUnrealizedPnl { get; init; }
    public decimal TotalUnrealizedPnlPercent => TotalCostValue > 0 ? (TotalUnrealizedPnl / TotalCostValue) * 100m : 0m;
    public int QuotedCount { get; init; }
    public int TotalCount => Items.Count;
    public DateTime UpdatedAt { get; init; } = DateTime.Now;
    public string StatusNote { get; init; } = string.Empty;
}
