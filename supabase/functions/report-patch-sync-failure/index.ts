const cors = {
  "Access-Control-Allow-Origin": "https://3105.pages.dev",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Cache-Control": "no-store",
};
const reply = (status: number, body: unknown) =>
  Response.json(body, { status, headers: cors });
const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
async function hash(value: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return Array.from(new Uint8Array(digest), byte => byte.toString(16).padStart(2, "0")).join("");
}
Deno.serve(async (request: Request) => {
  if (request.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
  if (request.method !== "POST") return reply(405, { error: "method_not_allowed" });
  try {
    const text = await request.text();
    if (text.length > 4096) return reply(413, { error: "payload_too_large" });
    const body = (() => { try { return JSON.parse(text); } catch { return null; } })();
    const device = body?.device_token;
    const licenseID = body?.license_id;
    const packageID = body?.package_id;
    if (typeof device !== "string" || !/^[a-f0-9]{64}$/.test(device) ||
        typeof licenseID !== "string" || !uuid.test(licenseID) ||
        typeof packageID !== "string" || !uuid.test(packageID)) {
      return reply(400, { error: "invalid_request" });
    }
    const url = Deno.env.get("SUPABASE_URL");
    const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!url || !service) return reply(503, { error: "unavailable" });
    const headers = { apikey: service, authorization: "Bearer " + service };
    const stateResponse = await fetch(url + "/rest/v1/rpc/check_license", {
      method: "POST",
      headers: { ...headers, "Content-Type": "application/json" },
      body: JSON.stringify({ p_key_hash: null, p_license_id: licenseID, p_device_hash: await hash(device) }),
    });
    if (!stateResponse.ok) return reply(503, { error: "unavailable" });
    const state = await stateResponse.json();
    if (state?.status !== "active" || state?.license_id?.toLowerCase() !== licenseID.toLowerCase()) {
      return reply(403, { error: state?.status || "invalid_license" });
    }
    const base = url + "/rest/v1/licensed_patch_sync_failures";
    if (body?.resolved === true) {
      const query = new URLSearchParams({ license_id: "eq." + licenseID, package_id: "eq." + packageID });
      const result = await fetch(base + "?" + query, { method: "DELETE", headers });
      if (!result.ok) return reply(503, { error: "unavailable" });
      return reply(200, { ok: true, resolved: true });
    }
    const filename = typeof body?.filename === "string" ? body.filename.trim().slice(0, 255) : "";
    const message = typeof body?.error_message === "string" ? body.error_message.trim().slice(0, 1000) : "";
    const appVersion = typeof body?.app_version === "string" ? body.app_version.trim().slice(0, 40) : null;
    if (!filename || !message) return reply(400, { error: "invalid_failure_details" });
    const result = await fetch(base + "?on_conflict=license_id,package_id", {
      method: "POST",
      headers: { ...headers, "Content-Type": "application/json", Prefer: "resolution=merge-duplicates,return=minimal" },
      body: JSON.stringify({
        license_id: licenseID, package_id: packageID, filename, error_message: message,
        occurrence_count: 1, last_seen_at: new Date().toISOString(), app_version: appVersion,
      }),
    });
    if (!result.ok) return reply(503, { error: "unavailable" });
    return reply(200, { ok: true });
  } catch {
    return reply(503, { error: "unavailable" });
  }
});