import { getMarketStatus, getTaipeiTimeParts } from "./quotes.js";

// 與 iOS App (PortfolioModels.swift) 完全一致的台股損益與稅費計算邏輯
export function buildLiveActivityContentState(session, quotes, now = new Date()) {
  const holdings = Array.isArray(session.holdings) ? session.holdings : [];
  const includeFeesAndTax = session.includeFeesAndTax !== false;
  const brokerFeeRate = typeof session.brokerFeeRate === "number" ? session.brokerFeeRate : 0.001425;
  const feeDiscount = typeof session.feeDiscount === "number" ? session.feeDiscount : 0.6;
  const effectiveFeeRate = brokerFeeRate * feeDiscount;

  let totalCost = 0;
  let totalMarketValue = 0;
  let totalPreviousValue = 0;
  let totalTodayPnL = 0;
  let totalUnrealizedPnL = 0;

  const computedItems = [];

  for (const h of holdings) {
    const symbol = String(h.symbol || "").trim().toUpperCase();
    const shares = Math.max(0, Number(h.shares) || 0);
    const avgCost = Math.max(0, Number(h.averageCost) || 0);
    if (!symbol || shares <= 0) continue;

    const quote = quotes[symbol];
    const hasLive = Boolean(quote && quote.currentPrice > 0);
    const currentPrice = hasLive ? quote.currentPrice : avgCost;
    const prevClose = (quote && quote.previousClose > 0) ? quote.previousClose : currentPrice;

    const rawCost = shares * avgCost;
    const marketValue = shares * currentPrice;
    const prevValue = shares * prevClose;

    const buyFee = includeFeesAndTax ? Math.max(20, Math.floor(rawCost * effectiveFeeRate)) : 0;
    const sellFee = includeFeesAndTax ? Math.max(20, Math.floor(marketValue * effectiveFeeRate)) : 0;
    const isEtf = Boolean(h.isEtf) || symbol.startsWith("00");
    const sellTax = includeFeesAndTax ? Math.floor(marketValue * (isEtf ? 0.001 : 0.003)) : 0;

    const costBasis = rawCost + buyFee;
    const netValue = marketValue - sellFee - sellTax;
    const todayPnL = hasLive ? (marketValue - prevValue) : 0;
    const unrealizedPnL = netValue - costBasis;
    const changePercent = (hasLive && prevClose > 0) ? ((currentPrice - prevClose) / prevClose * 100) : 0;

    totalCost += costBasis;
    totalMarketValue += marketValue;
    totalPreviousValue += prevValue;
    totalTodayPnL += todayPnL;
    totalUnrealizedPnL += unrealizedPnL;

    computedItems.push({
      symbol,
      name: (quote?.name && quote.name !== symbol) ? quote.name : (h.name || symbol),
      changePercent: round2(changePercent),
      todayPnL: Math.round(todayPnL)
    });
  }

  const todayPnLPercent = totalPreviousValue > 0 ? (totalTodayPnL / totalPreviousValue * 100) : 0;
  const totalUnrealizedPnLPercent = totalCost > 0 ? (totalUnrealizedPnL / totalCost * 100) : 0;

  const topMovers = computedItems
    .sort((a, b) => Math.abs(b.todayPnL) - Math.abs(a.todayPnL))
    .slice(0, 3);

  const validModes = new Set(["amount", "percent", "masked"]);
  const displayMode = validModes.has(session.displayMode) ? session.displayMode : "amount";

  return {
    todayPnL: Math.round(totalTodayPnL),
    todayPnLPercent: round2(todayPnLPercent),
    totalUnrealizedPnL: Math.round(totalUnrealizedPnL),
    totalUnrealizedPnLPercent: round2(totalUnrealizedPnLPercent),
    totalMarketValue: Math.round(totalMarketValue),
    updatedTime: getTaipeiTimeParts(now).timeString,
    marketStatus: getMarketStatus(now),
    displayMode,
    topMovers
  };
}

function round2(num) {
  return Math.round(num * 100) / 100;
}
