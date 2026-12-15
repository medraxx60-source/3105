const allowedStages = new Set([
  "catalog_request_started",
  "catalog_non_http_response",
  "catalog_http_response",
  "catalog_decode_failed",
  "catalog_decoded",
  "catalog_request_failed",
  "image_request_started",
  "image_non_http_response",
  "image_http_response",
  "image_decode_failed",
  "image_loaded",
  "image_download_failed",
]);

Deno.serve(async (request: Request) => {
  if (request.method !== "POST") {
    return Response.json({ error: "method_not_allowed" }, { status: 405 });
  }
  try {
    const text = await request.text();
    if (text.length > 2048) {
      return Response.json({ error: "payload_too_large" }, { status: 413 });
    }
    const body = (() => { try { return JSON.parse(text); } catch { return null; } })();
    if (!body || typeof body !== "object" || Array.isArray(body)) {
      return Response.json({ error: "invalid_payload" }, { status: 400 });
    }
    const stage = typeof body.stage === "string" ? body.stage : "";
    const detail = typeof body.detail === "string" ? body.detail.slice(0, 240) : "";
    const app = typeof body.app === "string" ? body.app.slice(0, 32) : "unknown";
    if (!allowedStages.has(stage)) {
      return Response.json({ error: "invalid_stage" }, { status: 400 });
    }
    console.log(JSON.stringify({
      event: "firesix_banner_diagnostic",
      stage,
      detail,
      app,
      received_at: new Date().toISOString(),
    }));
    return Response.json({ ok: true }, { status: 202 });
  } catch {
    return Response.json({ error: "invalid_json" }, { status: 400 });
  }
});