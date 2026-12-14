import { renderHtml, renderPdf, UnsupportedPdfText } from "./render.mjs";
const COMMON = {
  "Cache-Control": "private, no-store, max-age=0",
  "Pragma": "no-cache",
  "X-Content-Type-Options": "nosniff",
  "Referrer-Policy": "no-referrer",
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Expose-Headers": "Content-Disposition, Content-Type",
};
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const RECEIPT = /^RCPT-[0-9A-F]{32}$/;
function error(status, code) {
  return new Response(JSON.stringify({ code }), { status, headers: { ...COMMON, "Content-Type": "application/json; charset=utf-8" } });
}
async function input(req) {
  if (!req.headers.get("content-type")?.toLowerCase().startsWith("application/json") || !req.body) throw new Error("Invalid body");
  const reader = req.body.getReader(), parts = [];
  let size = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      size += value.length;
      if (size > 2048) { await reader.cancel(); throw new Error("Body too large"); }
      parts.push(value);
    }
  } finally { reader.releaseLock(); }
  const bytes = new Uint8Array(size);
  let pos = 0;
  for (const part of parts) { bytes.set(part, pos); pos += part.length; }
  return JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(bytes));
}
export function createHandler({ baseUrl, apiKey, fetchImpl = fetch }) {
  return async (req) => {
    if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: COMMON });
    if (req.method !== "POST") return error(405, "METHOD_NOT_ALLOWED");
    const auth = req.headers.get("authorization");
    if (!auth || !/^Bearer [A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/i.test(auth) || auth.length > 8192) return error(401, "AUTH_REQUIRED");
    let b;
    try { b = await input(req); } catch { return error(400, "INVALID_REQUEST"); }
    if (!b || typeof b !== "object" || Array.isArray(b) || Object.keys(b).some(k => !["institute_id","transaction_id","receipt_number","format"].includes(k)) ||
        typeof b.institute_id !== "string" || !UUID.test(b.institute_id) || (b.transaction_id != null) === (b.receipt_number != null) ||
        (b.transaction_id != null && (typeof b.transaction_id !== "string" || !UUID.test(b.transaction_id))) ||
        (b.receipt_number != null && (typeof b.receipt_number !== "string" || b.receipt_number.length > 80 || !RECEIPT.test(b.receipt_number.trim().toUpperCase()))) ||
        (b.format != null && !["pdf","html"].includes(b.format))) return error(400, "INVALID_REQUEST");
    if (!baseUrl || !apiKey) return error(503, "RECEIPT_UNAVAILABLE");
    let response;
    try {
      response = await fetchImpl(baseUrl.replace(/\/$/, "") + "/rest/v1/rpc/get_payment_receipt_document", {
        method: "POST", redirect: "error", signal: AbortSignal.timeout(10000),
        headers: { authorization: auth, apikey: apiKey, "content-type": "application/json", accept: "application/json" },
        body: JSON.stringify({ target_institute_id: b.institute_id, target_transaction_id: b.transaction_id ?? null, target_receipt_number: b.receipt_number?.trim().toUpperCase() ?? null }),
      });
    } catch { return error(503, "RECEIPT_UNAVAILABLE"); }
    if (!response.ok) {
      let upstream = {};
      try { upstream = (await response.json()) ?? {}; } catch { /* upstream body is never returned */ }
      if (response.status === 401) return error(401, "AUTH_REQUIRED");
      if (response.status === 403 || upstream.code === "42501") return error(403, "ACCESS_DENIED");
      if (upstream.details === "PAYMENT_NOT_FOUND") return error(404, "RECEIPT_NOT_FOUND");
      if (upstream.code === "22023") return error(400, "INVALID_REQUEST");
      if (upstream.details === "RECEIPT_LEDGER_INCONSISTENT") return error(409, "RECEIPT_LEDGER_INCONSISTENT");
      return error(503, "RECEIPT_UNAVAILABLE");
    }
    try {
      const data = await response.json();
      const html = b.format === "html";
      const output = html ? renderHtml(data) : renderPdf(data);
      return new Response(output, { headers: { ...COMMON,
        "Content-Type": html ? "text/html; charset=utf-8" : "application/pdf",
        "Content-Disposition": 'attachment; filename="' + data.receipt_number + (html ? '.html"' : '.pdf"'),
        "Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'; sandbox; base-uri 'none'; form-action 'none'",
      } });
    } catch (e) {
      if (e instanceof UnsupportedPdfText) return error(422, "PDF_TEXT_UNSUPPORTED_USE_HTML");
      return error(503, "RECEIPT_UNAVAILABLE");
    }
  };
}
