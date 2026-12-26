// Provisional Notify.lk v1 transport. Internal library only, not an Edge endpoint.
// Live worker must commit a fresh dispatch fence before calling this function.
// Never log the request, response body, destination, message or credentials.
const ENDPOINT = "https://app.notify.lk/api/v1/send";
const result = (outcome, reason) => ({ outcome, reason, providerReference: null });

export async function sendNotifyLkSms({ config, destination, message, transport } = {}) {
  if (config?.enabled !== true) return result("NOT_ATTEMPTED", "DISABLED");
  if (typeof config.userId !== "string" || !/^\d+$/.test(config.userId) ||
      typeof config.apiKey !== "string" || !config.apiKey || /\s/.test(config.apiKey) ||
      typeof config.senderId !== "string" || !/^[A-Za-z0-9 ]{1,11}$/.test(config.senderId) ||
      !config.senderId.trim() || typeof transport !== "function") {
    return result("NOT_ATTEMPTED", "INVALID_CONFIG");
  }
  // Existing notification capture supplies E.164; this adapter is Sri Lanka mobile only.
  if (typeof destination !== "string" || !/^\+947\d{8}$/.test(destination) ||
      typeof message !== "string" || !message.trim() || message.length > 480) {
    return result("NOT_ATTEMPTED", "INVALID_MESSAGE");
  }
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
    if (data && data.status === "success") {
      // Provisional acceptance, not proof of handset delivery. Do not invent an ID.
      return result("ACCEPTED", "PROVIDER_ACCEPTANCE");
    }
    return result("UNKNOWN", "UNCONFIRMED_RESPONSE");
  } catch {
    return result("UNKNOWN", "TRANSPORT_OR_RESPONSE_ERROR");
  }
}
