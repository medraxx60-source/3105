const reply = (status: number, body: unknown) =>
  Response.json(body, { status, headers: { "Cache-Control": "no-store" } });
const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

async function hash(value: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return Array.from(new Uint8Array(digest), byte => byte.toString(16).padStart(2, "0")).join("");
}

Deno.serve(async (request: Request) => {
  if (request.method !== "POST") return reply(405, { error: "method_not_allowed" });
  try {
    const text = await request.text();
    if (text.length > 2048) return reply(413, { error: "payload_too_large" });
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
    const deviceHash = await hash(device);
    const stateResponse = await fetch(url + "/rest/v1/rpc/check_license", {
      method: "POST",
      headers: { ...headers, "Content-Type": "application/json" },
      body: JSON.stringify({ p_key_hash: null, p_license_id: licenseID, p_device_hash: deviceHash }),
    });
    if (!stateResponse.ok) return reply(503, { error: "unavailable" });
    const state = await stateResponse.json();
    if (state?.status !== "active" || state?.license_id?.toLowerCase() !== licenseID.toLowerCase()) {
      return reply(403, { error: state?.status || "invalid_license" });
    }

    const tombstoneQuery = new URLSearchParams({ select: "package_id", package_id: "eq." + packageID });
    const tombstoneResponse = await fetch(
      url + "/rest/v1/removed_patch_ids?" + tombstoneQuery.toString(),
      { headers },
    );
    if (!tombstoneResponse.ok) return reply(503, { error: "unavailable" });
    const tombstones = await tombstoneResponse.json();
    const inactiveQuery = new URLSearchParams({ select: "package_id", package_id: "eq." + packageID, is_active: "eq.false" });
    const inactiveResponse = await fetch(
      url + "/rest/v1/licensed_patch_packages?" + inactiveQuery.toString(),
      { headers },
    );
    if (!inactiveResponse.ok) return reply(503, { error: "unavailable" });
    const inactive = await inactiveResponse.json();
    if ((!Array.isArray(tombstones) || tombstones.length === 0) &&
        (!Array.isArray(inactive) || inactive.length === 0)) {
      return reply(409, { error: "package_not_revoked" });
    }

    const ackResponse = await fetch(url + "/rest/v1/licensed_patch_removal_acks?on_conflict=license_id,device_hash,package_id", {
      method: "POST",
      headers: { ...headers, "Content-Type": "application/json", Prefer: "resolution=merge-duplicates,return=minimal" },
      body: JSON.stringify({ license_id: licenseID, device_hash: deviceHash, package_id: packageID }),
    });
    if (!ackResponse.ok) return reply(503, { error: "unavailable" });
    return reply(200, { ok: true, acknowledged: true });
  } catch {
    return reply(503, { error: "unavailable" });
  }
});
