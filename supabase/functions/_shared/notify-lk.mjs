// Notify.lk v1 transport (send/status contract reviewed from owner-provided docs). Internal library only, not an Edge endpoint.
// Live worker must commit a fresh dispatch fence before calling this function.
// Never log the request, response body, destination, message or credentials.
const ENDPOINT = "https://app.notify.lk/api/v1/send";
const STATUS_ENDPOINT = "https://app.notify.lk/api/v1/status";
const validCredentials = config => typeof config?.userId === "string" && /^\d+$/.test(config.userId) &&
  typeof config.apiKey === "string" && !!config.apiKey && !/\s/.test(config.apiKey);
const result = (outcome, reason) => ({ outcome, reason, providerReference: null });

export async function sendNotifyLkSms({ config, destination, message, transport } = {}) {
  if (config?.enabled !== true) return result("NOT_ATTEMPTED", "DISABLED");
  if (!validCredentials(config) ||
      typeof config.senderId !== "string" || !/^[A-Za-z0-9 ]{1,11}$/.test(config.senderId) ||
      !config.senderId.trim() || typeof transport !== "function") {
    return result("NOT_ATTEMPTED", "INVALID_CONFIG");
  }
  // Existing notification capture supplies E.164; this adapter is Sri Lanka mobile only.
  if (typeof destination !== "string" || !/^\+947\d{8}$/.test(destination) ||
      typeof message !== "string" || !message.trim() || message.length > 621) {
    return result("NOT_ATTEMPTED", "INVALID_MESSAGE");
  }
  // Phase 1 sends plain English SMS; reject unsupported characters without mutation.
  // The provider documents optional Unicode mode but not its limits/cost.
  if (!/^[\x20-\x5f\x61-\x7e\r\n]+$/.test(message)) return result("NOT_ATTEMPTED", "UNSUPPORTED_TEXT");
  const body = new URLSearchParams({
    user_id: config.userId, api_key: config.apiKey, sender_id: config.senderId,
    to: destination.slice(1), message
  });
  try {
    const response = await transport(ENDPOINT, {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded", Accept: "application/json" },
      body,
      redirect: "error",
      signal: AbortSignal.timeout(10000)
    });
    // A timeout, HTTP error, redirect, malformed body or unrecognized status is
    // ambiguous. Never automatically retry a possibly accepted submission.
    if (response.status !== 200) return result("UNKNOWN", "UNCONFIRMED_HTTP");
    const raw = await response.text();
    if (raw.length > 8192) return result("UNKNOWN", "UNCONFIRMED_RESPONSE");
    const data = JSON.parse(raw);
    if (data && data.status === "success" && data.data === "Sent") {
      // Documented acceptance, not proof of handset delivery. Do not invent an ID.
      return result("ACCEPTED", "PROVIDER_ACCEPTANCE");
    }
    return result("UNKNOWN", "UNCONFIRMED_RESPONSE");
  } catch {
    return result("UNKNOWN", "TRANSPORT_OR_RESPONSE_ERROR");
  }
}

// Shared fixed-endpoint transport: the canary and real status use exactly the
// same GET options and query parameter names. Never log its URL.
function requestStatus(userId, apiKey, transport) {
  const url = STATUS_ENDPOINT + "?" + new URLSearchParams({user_id:userId, api_key:apiKey});
  return transport(url, {
    method: "GET", headers: { Accept: "application/json" },
    redirect: "error", cache: "no-store", signal: AbortSignal.timeout(10000)
  });
}

// Deliberately invalid non-secret user ID and key, generated internally.
// No configuration or caller-supplied credential is accepted. Never parse,
// expose or log a provider body; HTTP response only establishes receipt.
export async function runNotifyLkTelemetryCanary({transport}) {
  const canaryId = crypto.randomUUID();
  try {
    const response = await requestStatus(
      "telemetry-canary-user-" + canaryId,
      "telemetry-canary-key-" + canaryId,
      transport
    );
    const code = response.status;
    // Do not read the body or allow it to escape the transport.
    try { await response.body?.cancel(); } catch { /* discard, no retry */ }
    if (Number.isInteger(code) && code >= 100 && code <= 599) {
      return {canaryId, responseReceived:true, httpStatus:code};
    }
  } catch { /* never emit transport errors or the URL */ }
  return {canaryId, responseReceived:false, httpStatus:null};
}

// Read-only preflight. Explicit opt-in independent of SMS enablement so a trusted
// operator can check balance with dispatch disabled. GET requires credentials
// in the URL per provider docs: never log, persist, redirect or cache that URL.
export async function getNotifyLkAccountStatus({ config, transport } = {}) {
  const unknown = reason => ({ outcome: "UNKNOWN", reason, active: null, balance: null });
  if (config?.statusCheckEnabled !== true) return unknown("STATUS_CHECK_DISABLED");
  if (!validCredentials(config) || typeof transport !== "function") return unknown("INVALID_CONFIG");
  try {
    const response = await requestStatus(config.userId, config.apiKey, transport);
    if (response.status !== 200) return unknown("UNCONFIRMED_HTTP");
    const raw = await response.text();
    if (raw.length > 8192) return unknown("UNCONFIRMED_RESPONSE");
    const parsed = JSON.parse(raw);
    const data = parsed?.data;
    if (parsed?.status !== "success" || typeof data?.active !== "boolean" ||
        typeof data.acc_balance !== "number" || !Number.isFinite(data.acc_balance)) {
      return unknown("UNCONFIRMED_RESPONSE");
    }
    // Balance is the provider's reported number, not an SMS count or cost estimate.
    return { outcome: "AVAILABLE", reason: null, active: data.active, balance: data.acc_balance };
  } catch {
    return unknown("TRANSPORT_OR_RESPONSE_ERROR");
  }
}
