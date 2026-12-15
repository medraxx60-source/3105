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
    const auth = await fetch(url + "/auth/v1/user", { headers: { apikey: anon, authorization } });
    if (!auth.ok) return reply(401, { error: "unauthorized" });
    const user = await auth.json();
    if (!(await currentAdminRole(url, anon, authorization))) return reply(403, { error: "forbidden" });
    const text = await request.text();
    if (text.length > 1024) return reply(413, { error: "payload_too_large" });
    const input = (() => { try { return JSON.parse(text); } catch { return null; } })();
    const offset = input?.offset ?? 0;
    if (!Number.isSafeInteger(offset) || offset < 0 || offset > 100000) {
      return reply(400, { error: "invalid_offset" });
    }
    const isUUID = (value: unknown) =>
      typeof value === "string" && /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(value);
    const isDate = (value: unknown) => {
      if (typeof value !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;
      const parsed = new Date(value + "T00:00:00.000Z");
      return !Number.isNaN(parsed.valueOf()) && parsed.toISOString().slice(0, 10) === value;
    };
    if (input?.license_id != null && input.license_id !== "" && !isUUID(input.license_id)) {
      return reply(400, { error: "invalid_license_id" });
    }
    if (input?.package_id != null && input.package_id !== "" && !isUUID(input.package_id)) {
      return reply(400, { error: "invalid_package_id" });
    }
    if (input?.from != null && input.from !== "" && !isDate(input.from)) {
      return reply(400, { error: "invalid_from_date" });
    }
    if (input?.to != null && input.to !== "" && !isDate(input.to)) {
      return reply(400, { error: "invalid_to_date" });
    }
    if (input?.from && input?.to && input.from > input.to) {
      return reply(400, { error: "invalid_date_range" });
    }
    const query = new URLSearchParams({
      select: "id,license_id,package_id,filename,error_message,app_version,occurrence_count,first_seen_at,last_seen_at",
      order: "last_seen_at.desc,id.desc", limit: "51", offset: String(offset),
    });
    if (input?.license_id) query.set("license_id", "eq." + input.license_id);
    if (input?.package_id) query.set("package_id", "eq." + input.package_id);
    if (input?.from) query.set("last_seen_at", "gte." + input.from + "T00:00:00.000Z");
    if (input?.to) query.append("last_seen_at", "lte." + input.to + "T23:59:59.999Z");
    const result = await fetch(url + "/rest/v1/licensed_patch_sync_failures?" + query, {
      headers: { apikey: service, authorization: "Bearer " + service },
    });
    if (!result.ok) return reply(503, { error: "unavailable" });
    const rows = await result.json();
    return reply(200, { rows: rows.slice(0, 50), has_more: rows.length > 50 });
  } catch {
    return reply(503, { error: "unavailable" });
  }
});