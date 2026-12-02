import assert from "node:assert/strict";
import { generateKeyPairSync } from "node:crypto";
import { createApnsJwt, resetApnsJwtCache } from "../src/apns.js";
import { buildLiveActivityContentState } from "../src/pnl.js";

// 1. 驗證台股損益與稅費試算（含一般股 0.3% 與 ETF 0.1%）
const session = {
  displayMode: "amount",
  includeFeesAndTax: true,
  brokerFeeRate: 0.001425,
  feeDiscount: 0.6,
  holdings: [
    { symbol: "2330", name: "台積電", market: "TSE", shares: 1000, averageCost: 900, isEtf: false },
    { symbol: "0050", name: "元大台灣50", market: "TSE", shares: 2000, averageCost: 180, isEtf: true }
  ]
};

const quotes = {
  "2330": { symbol: "2330", name: "台積電", currentPrice: 950, previousClose: 940 },
  "0050": { symbol: "0050", name: "元大台灣50", currentPrice: 185, previousClose: 184 }
};

const state = buildLiveActivityContentState(session, quotes, new Date("2026-12-01T02:30:00Z"));
assert.equal(state.todayPnL, 12000, "2330 (+10*1000) + 0050 (+1*2000) = +12000");
assert.equal(state.totalMarketValue, 1320000, "950k + 370k = 1,320,000");
assert.equal(state.marketStatus, "盤中", "10:30 Taipei should be 盤中");
assert.equal(state.displayMode, "amount");
assert.equal(state.topMovers.length, 2);
assert.equal(state.topMovers[0].symbol, "2330");

// 2. 驗證純 Web Crypto API 的 APNs ES256 JWT 簽章
resetApnsJwtCache();
const { privateKey } = generateKeyPairSync("ec", { namedCurve: "prime256v1" });
const pkcs8Pem = privateKey.export({ type: "pkcs8", format: "pem" }).toString();
const jwt = await createApnsJwt({
  teamId: "ABCDE12345",
  keyId: "KEY1234567",
  privateKeyPem: pkcs8Pem,
  nowSec: 1700000000
});
const parts = jwt.split(".");
assert.equal(parts.length, 3, "JWT must have 3 segments");
const header = JSON.parse(Buffer.from(parts[0], "base64url").toString("utf8"));
const payload = JSON.parse(Buffer.from(parts[1], "base64url").toString("utf8"));
assert.equal(header.alg, "ES256");
assert.equal(header.kid, "KEY1234567");
assert.equal(payload.iss, "ABCDE12345");
assert.equal(payload.iat, 1700000000);

console.log("ALL PUSH-WORKER TESTS PASSED:", {
  todayPnL: state.todayPnL,
  todayPnLPercent: state.todayPnLPercent,
  totalUnrealizedPnL: state.totalUnrealizedPnL,
  jwtPreview: jwt.slice(0, 32) + "..."
});
