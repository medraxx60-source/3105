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
  if (!/^Bearer\s+\S+$/i.test(authorization)) return reply(401, { error: "unauthorized" });

  const url = Deno.env.get("SUPABASE_URL");
  const anon = Deno.env.get("SUPABASE_ANON_KEY");
  const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !anon || !service) return reply(503, { error: "unavailable" });

  try {
    const auth = await fetch(url + "/auth/v1/user", {
      headers: { apikey: anon, authorization },
    });
    if (!auth.ok) return reply(401, { error: "unauthorized" });
    const user = await auth.json();
    if (!(await currentAdminRole(url, anon, authorization))) return reply(403, { error: "forbidden" });

    const text = await request.text();
    if (text.length > 2048) return reply(413, { error: "payload_too_large" });
    const input = (() => { try { return JSON.parse(text); } catch { return null; } })();
    const offset = input?.offset ?? 0;
    if (!Number.isSafeInteger(offset) || offset < 0 || offset > 100000) {
      return reply(400, { error: "invalid_offset" });
    }

    const query = new URLSearchParams({
      select: "package_id,filename,display_name,schema_version,key_fingerprint,is_active,revision,content_sha256,file_size,created_at,updated_at,category_id",
      order: "created_at.desc,package_id.desc",
      limit: "51",
      offset: String(offset),
    });
    const result = await fetch(url + "/rest/v1/licensed_patch_packages?" + query.toString(), {
      headers: { apikey: service, authorization: "Bearer " + service },
    });
    if (!result.ok) return reply(503, { error: "unavailable" });
    const rows = await result.json();
    return reply(200, { rows: rows.slice(0, 50), has_more: rows.length > 50 });
  } catch {
    return reply(503, { error: "unavailable" });
  }
});
