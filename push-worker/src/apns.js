// 純 Web Crypto API 實作 Apple APNs ES256 (.p8) JWT 簽章與 Live Activity 推播

let cachedJwt = null;
let cachedJwtIssuedAt = 0;

function base64UrlEncodeBytes(bytes) {
  let binary = "";
  for (let i = 0; i < bytes.length; i++) {
    binary += String.fromCharCode(bytes[i]);
  }
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function base64UrlEncodeJson(obj) {
  const bytes = new TextEncoder().encode(JSON.stringify(obj));
  return base64UrlEncodeBytes(bytes);
}

function pemToArrayBuffer(pem) {
  const cleaned = pem
    .replace(/-----BEGIN PRIVATE KEY-----/g, "")
    .replace(/-----END PRIVATE KEY-----/g, "")
    .replace(/\\n/g, "")
    .replace(/\s+/g, "");
  const binary = atob(cleaned);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes.buffer;
}

export async function createApnsJwt({ teamId, keyId, privateKeyPem, nowSec = Math.floor(Date.now() / 1000) }) {
  // Apple 建議每個 token 重複使用 20~50 分鐘
  if (cachedJwt && nowSec - cachedJwtIssuedAt < 2700) {
    return cachedJwt;
  }

  const header = base64UrlEncodeJson({ alg: "ES256", kid: keyId });
  const payload = base64UrlEncodeJson({ iss: teamId, iat: nowSec });
  const signingInput = `${header}.${payload}`;

  const cryptoKey = await crypto.subtle.importKey(
    "pkcs8",
    pemToArrayBuffer(privateKeyPem),
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"]
  );

  const signatureBuffer = await crypto.subtle.sign(
    { name: "ECDSA", hash: "SHA-256" },
    cryptoKey,
    new TextEncoder().encode(signingInput)
  );

  // Web Crypto ECDSA 輸出為 IEEE P1363 (r||s 64 bytes)，即 JWT ES256 標準格式
  const signatureB64Url = base64UrlEncodeBytes(new Uint8Array(signatureBuffer));
  const jwt = `${signingInput}.${signatureB64Url}`;

  cachedJwt = jwt;
  cachedJwtIssuedAt = nowSec;
  return jwt;
}

export function resetApnsJwtCache() {
  cachedJwt = null;
  cachedJwtIssuedAt = 0;
}

export async function sendLiveActivityPush({
  env,
  pushToken,
  bundleId,
  contentState,
  event = "update",
  dismissalDate = null
}) {
  const teamId = env.APNS_TEAM_ID;
  const keyId = env.APNS_KEY_ID;
  const privateKeyPem = env.APNS_PRIVATE_KEY;

  if (!teamId || !keyId || !privateKeyPem) {
    return { ok: false, status: 500, reason: "Missing APNs secrets (APNS_TEAM_ID / APNS_KEY_ID / APNS_PRIVATE_KEY)" };
  }

  const jwt = await createApnsJwt({ teamId, keyId, privateKeyPem });
  const host = (env.APNS_ENV || "production").toLowerCase() === "sandbox"
    ? "https://api.sandbox.push.apple.com"
    : "https://api.push.apple.com";

  const nowSec = Math.floor(Date.now() / 1000);
  const aps = {
    timestamp: nowSec,
    event,
    "content-state": contentState
  };

  if (event === "end" && dismissalDate) {
    aps["dismissal-date"] = dismissalDate;
  }

  const response = await fetch(`${host}/3/device/${pushToken}`, {
    method: "POST",
    headers: {
      "authorization": `bearer ${jwt}`,
      "apns-topic": `${bundleId}.push-type.liveactivity`,
      "apns-push-type": "liveactivity",
      "apns-priority": "10",
      "content-type": "application/json"
    },
    body: JSON.stringify({ aps })
  });

  if (response.ok) {
    return { ok: true, status: response.status };
  }

  let reason = "";
  try {
    const errJson = await response.json();
    reason = errJson.reason || JSON.stringify(errJson);
  } catch {
    reason = await response.text();
  }

  const shouldRemoveToken = response.status === 410 || reason === "BadDeviceToken" || reason === "Unregistered";
  return { ok: false, status: response.status, reason, shouldRemoveToken };
}
