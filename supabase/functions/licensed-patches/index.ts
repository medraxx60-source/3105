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

    const fields = packageID
      ? "package_id,filename,schema_version,key_fingerprint,package_data_base64,content_key_base64"
      : "package_id,filename,schema_version,key_fingerprint";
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
    let revokedPackageIDs: string[] = [];
    if (!packageID) {
      const revokedResponse = await fetch(
        url + "/rest/v1/licensed_patch_packages?select=package_id&is_active=eq.false&order=created_at.desc&limit=500",
        { headers: { apikey: service, authorization: "Bearer " + service } },
      );
      if (!revokedResponse.ok) return reply(503, { error: "unavailable" });
      const revokedRows = await revokedResponse.json();
      revokedPackageIDs = revokedRows
        .map((row: { package_id?: unknown }) => row.package_id)
        .filter((id: unknown): id is string => typeof id === "string");
    }
    return reply(200, { packages, revoked_package_ids: revokedPackageIDs });
  } catch {
    return reply(503, { error: "unavailable" });
  }
});
