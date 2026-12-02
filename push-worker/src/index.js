import { sendLiveActivityPush } from "./apns.js";
import { buildLiveActivityContentState } from "./pnl.js";
import { fetchQuotesForHoldings, getTaipeiTimeParts } from "./quotes.js";

const SESSION_PREFIX = "session:";
const SESSION_TTL_SECONDS = 36000; // 10 小時後自動過期

function jsonResponse(obj, status = 200) {
  return new Response(JSON.stringify(obj), {
    status,
    headers: {
      "content-type": "application/json; charset=utf-8",
      "cache-control": "no-store"
    }
  });
}

function isAuthorized(request, env) {
  const expected = (env.WORKER_API_SECRET || "").trim();
  if (!expected) return true;
  const auth = request.headers.get("authorization") || "";
  return auth === `Bearer ${expected}`;
}

async function runPushCycle(env, { forceEnd = false } = {}) {
  if (!env.STOCK_SESSIONS) {
    return { pushed: 0, errors: ["KV namespace STOCK_SESSIONS not bound"] };
  }

  const list = await env.STOCK_SESSIONS.list({ prefix: SESSION_PREFIX });
  if (!list.keys.length) {
    return { pushed: 0, errors: [] };
  }

  // 1. 讀取所有有效裝置 session，合併去重所有股票代號一次查報價
  const sessions = [];
  const allHoldings = [];
  for (const key of list.keys) {
    const raw = await env.STOCK_SESSIONS.get(key.name);
    if (!raw) continue;
    try {
      const s = JSON.parse(raw);
      if (s.pushToken && s.bundleId && Array.isArray(s.holdings) && s.holdings.length > 0) {
        sessions.push({ kvKey: key.name, data: s });
        allHoldings.push(...s.holdings);
      }
    } catch {
      continue;
    }
  }

  if (!sessions.length) {
    return { pushed: 0, errors: [] };
  }

  const quotes = await fetchQuotesForHoldings(allHoldings);
  const now = new Date();
  let pushed = 0;
  const errors = [];

  for (const { kvKey, data: session } of sessions) {
    const contentState = buildLiveActivityContentState(session, quotes, now);
    if (forceEnd) {
      contentState.marketStatus = "收盤";
    }

    const result = await sendLiveActivityPush({
      env,
      pushToken: session.pushToken,
      bundleId: session.bundleId,
      contentState,
      event: forceEnd ? "end" : "update",
      // 收盤結束活動後仍保留在鎖定畫面 1 小時方便查看收盤損益
      dismissalDate: forceEnd ? Math.floor(Date.now() / 1000) + 3600 : null
    });

    if (result.ok) {
      pushed++;
      if (forceEnd) {
        await env.STOCK_SESSIONS.delete(kvKey);
      }
    } else {
      errors.push(`${session.deviceId}: HTTP ${result.status} ${result.reason}`);
      if (result.shouldRemoveToken) {
        await env.STOCK_SESSIONS.delete(kvKey);
      }
    }
  }

  return { pushed, errors };
}

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url);

    if (request.method === "GET" && url.pathname === "/api/health") {
      const t = getTaipeiTimeParts();
      return jsonResponse({ ok: true, service: "mystock-push-worker", taipeiTime: t.timeString });
    }

    if (!isAuthorized(request, env)) {
      return jsonResponse({ ok: false, error: "Unauthorized" }, 401);
    }

    if (request.method === "POST" && url.pathname === "/api/register") {
      try {
        const body = await request.json();
        const deviceId = String(body.deviceId || "").trim();
        const pushToken = String(body.pushToken || "").trim();
        const bundleId = String(body.bundleId || "").trim();
        const holdings = Array.isArray(body.holdings) ? body.holdings : [];

        if (!deviceId || !pushToken || !bundleId) {
          return jsonResponse({ ok: false, error: "Missing deviceId, pushToken, or bundleId" }, 400);
        }

        const session = {
          deviceId,
          pushToken,
          bundleId,
          displayMode: body.displayMode || "amount",
          includeFeesAndTax: body.includeFeesAndTax !== false,
          brokerFeeRate: typeof body.brokerFeeRate === "number" ? body.brokerFeeRate : 0.001425,
          feeDiscount: typeof body.feeDiscount === "number" ? body.feeDiscount : 0.6,
          holdings,
          updatedAt: Date.now()
        };

        await env.STOCK_SESSIONS.put(`${SESSION_PREFIX}${deviceId}`, JSON.stringify(session), {
          expirationTtl: SESSION_TTL_SECONDS
        });

        // 註冊完成後立即背景推送一次，讓手機即時驗證推播暢通
        ctx.waitUntil(
          (async () => {
            const quotes = await fetchQuotesForHoldings(holdings);
            const state = buildLiveActivityContentState(session, quotes, new Date());
            await sendLiveActivityPush({ env, pushToken, bundleId, contentState: state, event: "update" });
          })()
        );

        return jsonResponse({ ok: true, registered: true });
      } catch (err) {
        return jsonResponse({ ok: false, error: err.message }, 400);
      }
    }

    if (request.method === "POST" && url.pathname === "/api/stop") {
      try {
        const body = await request.json();
        const deviceId = String(body.deviceId || "").trim();
        if (deviceId && env.STOCK_SESSIONS) {
          await env.STOCK_SESSIONS.delete(`${SESSION_PREFIX}${deviceId}`);
        }
        return jsonResponse({ ok: true, stopped: true });
      } catch (err) {
        return jsonResponse({ ok: false, error: err.message }, 400);
      }
    }

    if (request.method === "POST" && url.pathname === "/api/trigger") {
      const result = await runPushCycle(env, { forceEnd: false });
      return jsonResponse({ ok: true, ...result });
    }

    return jsonResponse({ ok: false, error: "Not Found" }, 404);
  },

  async scheduled(event, env, ctx) {
    const t = getTaipeiTimeParts(new Date());
    if (t.isWeekend) return;

    // 僅在台灣股市盤中 09:00 ~ 13:35 執行
    if (t.minutesOfDay < 9 * 60 || t.minutesOfDay > 13 * 60 + 35) {
      return;
    }

    // 13:35 送出最終收盤狀態並結束即時動態（鎖定畫面仍會保留 1 小時）
    if (t.minutesOfDay >= 13 * 60 + 35) {
      ctx.waitUntil(runPushCycle(env, { forceEnd: true }));
      return;
    }

    const pushTwice = String(env.PUSH_TWICE_PER_MINUTE || "true").toLowerCase() === "true";
    ctx.waitUntil(
      (async () => {
        await runPushCycle(env, { forceEnd: false });
        if (pushTwice && t.minutesOfDay <= 13 * 60 + 31) {
          await sleep(28000);
          await runPushCycle(env, { forceEnd: false });
        }
      })()
    );
  }
};
