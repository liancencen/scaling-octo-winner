// 台股即時報價抓取（主來源：TWSE MIS；備援：Yahoo Finance Chart API）

function parseNum(raw) {
  if (typeof raw === "number") return Number.isFinite(raw) ? raw : 0;
  if (typeof raw !== "string") return 0;
  const s = raw.trim();
  if (!s || s === "-" || s === "--") return 0;
  const n = Number(s);
  return Number.isFinite(n) ? n : 0;
}

function parseFirstPipeNum(raw) {
  if (typeof raw !== "string") return 0;
  for (const part of raw.split("_")) {
    const n = parseNum(part);
    if (n > 0) return n;
  }
  return 0;
}

export function getTaipeiTimeParts(date = new Date()) {
  const fmt = new Intl.DateTimeFormat("en-GB", {
    timeZone: "Asia/Taipei",
    weekday: "short",
    hour: "2-digit",
    minute: "2-digit",
    second: "2-digit",
    hour12: false
  });
  const parts = Object.fromEntries(fmt.formatToParts(date).map((p) => [p.type, p.value]));
  const hour = Number(parts.hour);
  const minute = Number(parts.minute);
  const second = Number(parts.second);
  const isWeekend = parts.weekday === "Sat" || parts.weekday === "Sun";
  return {
    hour,
    minute,
    second,
    minutesOfDay: hour * 60 + minute,
    isWeekend,
    timeString: `${parts.hour}:${parts.minute}:${parts.second}`
  };
}

export function getMarketStatus(date = new Date()) {
  const t = getTaipeiTimeParts(date);
  if (t.isWeekend) return "休市";
  if (t.minutesOfDay < 9 * 60) return "盤前";
  if (t.minutesOfDay <= 13 * 60 + 30) return "盤中";
  return "收盤";
}

async function fetchTwseBatch(channels) {
  if (!channels.length) return {};
  const url = `https://mis.twse.com.tw/stock/api/getStockInfo.jsp?ex_ch=${encodeURIComponent(channels.join("|"))}&json=1&delay=0&_=${Date.now()}`;

  try {
    const res = await fetch(url, {
      headers: {
        "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15",
        "Referer": "https://mis.twse.com.tw/stock/index.jsp"
      }
    });
    if (!res.ok) return {};
    const data = await res.json();
    const list = Array.isArray(data?.msgArray) ? data.msgArray : [];
    const quotes = {};

    for (const item of list) {
      const sym = String(item?.c || "").trim().toUpperCase();
      if (!sym) continue;

      const prevClose = parseNum(item?.y);
      let price = parseNum(item?.z);
      if (price <= 0) {
        const bestBid = parseFirstPipeNum(item?.b);
        const bestAsk = parseFirstPipeNum(item?.a);
        price = bestBid > 0 ? bestBid : (bestAsk > 0 ? bestAsk : prevClose);
      }

      quotes[sym] = {
        symbol: sym,
        name: String(item?.n || sym).trim(),
        market: String(item?.ex || "").toLowerCase() === "otc" ? "OTC" : "TSE",
        currentPrice: price,
        previousClose: prevClose,
        source: "TWSE"
      };
    }
    return quotes;
  } catch {
    return {};
  }
}

async function fetchYahooFallback(symbol, preferredMarket, existingTwse) {
  const suffixes = preferredMarket === "OTC"
    ? [[".TWO", "OTC"], [".TW", "TSE"]]
    : [[".TW", "TSE"], [".TWO", "OTC"]];

  for (const [suffix, market] of suffixes) {
    try {
      const url = `https://query1.finance.yahoo.com/v8/finance/chart/${encodeURIComponent(symbol + suffix)}?interval=1m&range=1d`;
      const res = await fetch(url, {
        headers: { "User-Agent": "Mozilla/5.0" }
      });
      if (!res.ok) continue;
      const json = await res.json();
      const meta = json?.chart?.result?.[0]?.meta;
      const price = parseNum(meta?.regularMarketPrice);
      if (price <= 0) continue;

      let prevClose = parseNum(meta?.chartPreviousClose) || parseNum(meta?.previousClose);
      if (existingTwse?.previousClose > 0) {
        prevClose = existingTwse.previousClose;
      }

      return {
        symbol,
        name: (existingTwse?.name && existingTwse.name !== symbol) ? existingTwse.name : (meta?.shortName || symbol),
        market,
        currentPrice: price,
        previousClose: prevClose,
        source: "Yahoo"
      };
    } catch {
      continue;
    }
  }
  return existingTwse || null;
}

export async function fetchQuotesForHoldings(holdings) {
  if (!Array.isArray(holdings) || holdings.length === 0) return {};

  const uniqueMap = new Map();
  const channels = [];
  for (const h of holdings) {
    const sym = String(h.symbol || "").trim().toUpperCase();
    if (!sym || uniqueMap.has(sym)) continue;
    uniqueMap.set(sym, h);

    const mkt = String(h.market || "AUTO").toUpperCase();
    if (mkt === "TSE") {
      channels.push(`tse_${sym}.tw`);
    } else if (mkt === "OTC") {
      channels.push(`otc_${sym}.tw`);
    } else {
      channels.push(`tse_${sym}.tw`, `otc_${sym}.tw`);
    }
  }

  const result = {};
  for (let i = 0; i < channels.length; i += 30) {
    const batch = channels.slice(i, i + 30);
    const batchQuotes = await fetchTwseBatch(batch);
    for (const [sym, q] of Object.entries(batchQuotes)) {
      if (result[sym]?.currentPrice > 0 && !(q.currentPrice > 0)) continue;
      result[sym] = q;
    }
  }

  for (const [sym, h] of uniqueMap.entries()) {
    if (!result[sym] || !(result[sym].currentPrice > 0)) {
      const fb = await fetchYahooFallback(sym, String(h.market || "AUTO").toUpperCase(), result[sym]);
      if (fb) result[sym] = fb;
    }
  }

  return result;
}
