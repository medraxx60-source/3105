const reply = (status: number, body: unknown) =>
  Response.json(body, { status, headers: { "Cache-Control": "no-store" } });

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
        typeof licenseID !== "string" ||
        !/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(licenseID) ||
        (packageID !== undefined && (typeof packageID !== "string" ||
          !/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(packageID)))) {
      return reply(400, { error: "invalid_request" });
    }
    const url = Deno.env.get("SUPABASE_URL");
    const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!url || !service) return reply(503, { error: "unavailable" });

    const stateResponse = await fetch(url + "/rest/v1/rpc/check_license", {
      method: "POST",
      headers: {
        apikey: service,
        authorization: "Bearer " + service,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ p_key_hash: null, p_license_id: licenseID, p_device_hash: await hash(device) }),
    });
    if (!stateResponse.ok) return reply(503, { error: "unavailable" });
    const state = await stateResponse.json();
    if (state?.status !== "active" || state?.license_id?.toLowerCase() !== licenseID.toLowerCase()) {
      return reply(403, { error: state?.status || "invalid_license" });
    }

    const manifestFields = "package_id,filename,display_name,schema_version,key_fingerprint,revision,content_sha256,file_size,created_at,updated_at,category_id";
    const fields = packageID
      ? manifestFields + ",package_data_base64,content_key_base64"
      : manifestFields;
    const params = new URLSearchParams({
      select: fields,
      is_active: "eq.true",
      order: "created_at.desc",
      limit: packageID ? "1" : "100",
    });
    if (packageID) params.set("package_id", "eq." + packageID);
    const packagesResponse = await fetch(
      url + "/rest/v1/licensed_patch_packages?" + params.toString(),
      { headers: { apikey: service, authorization: "Bearer " + service } },
    );
    if (!packagesResponse.ok) return reply(503, { error: "unavailable" });
    const packages = await packagesResponse.json();
    let revokedPackages: Array<{ package_id: string; reason: string }> = [];
    if (!packageID) {
      const revokedResponse = await fetch(
        url + "/rest/v1/rpc/revoked_patch_ids_for_sync",
        { headers: { apikey: service, authorization: "Bearer " + service } },
      );
      if (!revokedResponse.ok) return reply(503, { error: "unavailable" });
      const allRevoked = await revokedResponse.json();
      if (!Array.isArray(allRevoked)) return reply(503, { error: "unavailable" });
      const ackQuery = new URLSearchParams({
        select: "package_id",
        license_id: "eq." + licenseID,
        device_hash: "eq." + await hash(device),
      });
      const ackResponse = await fetch(
        url + "/rest/v1/licensed_patch_removal_acks?" + ackQuery.toString(),
        { headers: { apikey: service, authorization: "Bearer " + service } },
      );
      if (!ackResponse.ok) return reply(503, { error: "unavailable" });
      const acknowledgements = await ackResponse.json();
      if (!Array.isArray(acknowledgements)) return reply(503, { error: "unavailable" });
      const acknowledgedIDs = new Set(acknowledgements.map((row: { package_id: string }) => row.package_id.toLowerCase()));
      revokedPackages = allRevoked.filter((row: { package_id?: unknown; reason?: unknown }) =>
        typeof row?.package_id === "string" &&
        (row.reason === "disabled" || row.reason === "removed") &&
        !acknowledgedIDs.has(row.package_id.toLowerCase())
      );
    }
    const categoriesResponse = await fetch(
      url + "/rest/v1/firesix_patch_categories?select=id,name,icon,display_order,is_active&is_active=eq.true&order=display_order.asc,name.asc",
      { headers: { apikey: service, authorization: "Bearer " + service } },
    );
    if (!categoriesResponse.ok) return reply(503, { error: "unavailable" });
    const categories = await categoriesResponse.json();
    if (!Array.isArray(categories)) return reply(503, { error: "unavailable" });
    return reply(200, { packages, revoked_packages: revokedPackages, categories });
  } catch {
    return reply(503, { error: "unavailable" });
  }
});
