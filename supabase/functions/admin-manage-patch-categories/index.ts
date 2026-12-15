const cors = {
  "Access-Control-Allow-Origin": "https://3105.pages.dev",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Cache-Control": "no-store",
};
const reply = (status: number, body: unknown) => Response.json(body, { status, headers: cors });
const validId = (value: unknown): value is string =>
  typeof value === "string" && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value);
Deno.serve(async (request: Request) => {
  if (request.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
  if (request.method !== "POST") return reply(405, { error: "method_not_allowed" });
  const authorization = request.headers.get("authorization") ?? "";
  if (!/^Bearer\s+\S+$/i.test(authorization)) return reply(401, { error: "unauthorized" });
  const url = Deno.env.get("SUPABASE_URL"), anon = Deno.env.get("SUPABASE_ANON_KEY");
  const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !anon || !service) return reply(503, { error: "unavailable" });
  try {
    const auth = await fetch(url + "/auth/v1/user", { headers: { apikey: anon, authorization } });
    if (!auth.ok) return reply(401, { error: "unauthorized" });
    const user = await auth.json();
    const roleResponse = await fetch(url + "/rest/v1/rpc/current_admin_role", {
      method: "POST", headers: { apikey: anon, authorization, "Content-Type": "application/json" }, body: "{}",
    });
    const role = roleResponse.ok ? await roleResponse.json().catch(() => null) : null;
    if (role !== "admin" && role !== "superadmin") return reply(403, { error: "forbidden" });
    const raw = await request.text();
    if (raw.length > 4096) return reply(413, { error: "payload_too_large" });
    const input = (() => { try { return JSON.parse(raw); } catch { return null; } })();
    if (!input || typeof input !== "object") return reply(400, { error: "invalid_request" });
    const headers = { apikey: service, authorization: "Bearer " + service, "Content-Type": "application/json" };
    const base = url + "/rest/v1/firesix_patch_categories";
    if (input.action === "list") {
      const response = await fetch(base + "?select=id,name,icon,display_order,is_active,created_at,updated_at&order=display_order.asc,name.asc", { headers });
      if (!response.ok) return reply(503, { error: "unavailable" });
      return reply(200, { categories: await response.json() });
    }
    if (input.action === "save") {
      const name = typeof input.name === "string" ? input.name.trim() : "";
      const icon = typeof input.icon === "string" ? input.icon.trim() : "folder";
      const order = Number.isSafeInteger(input.display_order) ? input.display_order : 0;
      if (name.length < 1 || name.length > 48 || icon.length < 1 || icon.length > 48 ||
          /[\u0000-\u001f\u007f-\u009f]/.test(name + icon)) return reply(400, { error: "invalid_category" });
      const row = { name, icon, display_order: order, is_active: input.is_active !== false, updated_by: user.id, updated_at: new Date().toISOString() };
      const query = new URLSearchParams({ select: "id,name,icon,display_order,is_active,updated_at" });
      if (input.id !== undefined) {
        if (!validId(input.id)) return reply(400, { error: "invalid_category_id" });
        query.set("id", "eq." + input.id);
        const response = await fetch(base + "?" + query, { method: "PATCH", headers: { ...headers, Prefer: "return=representation" }, body: JSON.stringify(row) });
        if (!response.ok) return reply(503, { error: "save_failed" });
        const rows = await response.json();
        if (!rows.length) return reply(404, { error: "category_not_found" });
        return reply(200, { category: rows[0] });
      }
      const response = await fetch(base + "?" + query, { method: "POST", headers: { ...headers, Prefer: "return=representation" }, body: JSON.stringify(row) });
      if (!response.ok) return reply(503, { error: "save_failed" });
      return reply(200, { category: (await response.json())[0] });
    }
    if (input.action === "assign") {
      if (!validId(input.package_id) || (input.category_id !== null && !validId(input.category_id))) return reply(400, { error: "invalid_assignment" });
      const response = await fetch(url + "/rest/v1/licensed_patch_packages?package_id=eq." + input.package_id, {
        method: "PATCH", headers: { ...headers, Prefer: "return=representation" },
        body: JSON.stringify({ category_id: input.category_id }),
      });
      if (!response.ok) return reply(503, { error: "assignment_failed" });
      const rows = await response.json();
      if (!rows.length) return reply(404, { error: "package_not_found" });
      return reply(200, { package_id: input.package_id, category_id: input.category_id });
    }
    return reply(400, { error: "invalid_action" });
  } catch {
    return reply(503, { error: "unavailable" });
  }
});