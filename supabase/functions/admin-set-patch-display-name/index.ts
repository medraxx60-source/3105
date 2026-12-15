const cors = {
  "Access-Control-Allow-Origin": "https://3105.pages.dev",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Cache-Control": "no-store",
};
const reply = (status: number, body: unknown) =>
  Response.json(body, { status, headers: cors });

async function currentAdminRole(url: string, anon: string, authorization: string): Promise<"admin" | "superadmin" | null> {
  const response = await fetch(url + "/rest/v1/rpc/current_admin_role", {
    method: "POST",
    headers: { apikey: anon, authorization, "Content-Type": "application/json" },
    body: "{}",
  });
  if (!response.ok) return null;
  const role = await response.json().catch(() => null);
  return role === "admin" || role === "superadmin" ? role : null;
}

Deno.serve(async (request: Request) => {
  if (request.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
  if (request.method !== "POST") return reply(405, { error: "method_not_allowed" });

  const authorization = request.headers.get("authorization") ?? "";
  if (!authorization.toLowerCase().startsWith("bearer ") || authorization.slice(7).trim() === "" || authorization.slice(7).includes(" ")) return reply(401, { error: "unauthorized" });
  const url = Deno.env.get("SUPABASE_URL");
  const anon = Deno.env.get("SUPABASE_ANON_KEY");
  const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !anon || !service) return reply(503, { error: "unavailable" });

  try {
    const auth = await fetch(url + "/auth/v1/user", { headers: { apikey: anon, authorization } });
    if (!auth.ok) return reply(401, { error: "unauthorized" });
    if ((await currentAdminRole(url, anon, authorization)) !== "superadmin") return reply(403, { error: "forbidden" });

    const text = await request.text();
    if (text.length > 2048) return reply(413, { error: "payload_too_large" });
    const input = (() => { try { return JSON.parse(text); } catch { return null; } })();
    const packageID = input?.package_id;
    const rawName = input?.display_name;
    if (typeof packageID !== "string" ||
        !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(packageID) ||
        typeof rawName !== "string") return reply(400, { error: "invalid_request" });

    const displayName = rawName.trim();
    if (displayName && (displayName.length > 64 ||
        Array.from(displayName).some(character => {
          const code = character.charCodeAt(0);
          return code < 32 || (code >= 127 && code <= 159);
        }) ||
        displayName.includes("/") || displayName.includes(String.fromCharCode(92)))) {
      return reply(400, { error: "invalid_display_name" });
    }

    const result = await fetch(
      url + "/rest/v1/licensed_patch_packages?package_id=eq." + encodeURIComponent(packageID),
      {
        method: "PATCH",
        headers: {
          apikey: service,
          authorization: "Bearer " + service,
          "Content-Type": "application/json",
          Prefer: "return=representation",
        },
        body: JSON.stringify({ display_name: displayName || null, updated_at: new Date().toISOString() }),
      },
    );
    if (!result.ok) return reply(503, { error: "update_failed" });
    const rows = await result.json();
    if (!Array.isArray(rows) || rows.length === 0) return reply(404, { error: "package_not_found" });
    return reply(200, { updated: true, package_id: packageID, display_name: displayName || null });
  } catch {
    return reply(503, { error: "unavailable" });
  }
});
