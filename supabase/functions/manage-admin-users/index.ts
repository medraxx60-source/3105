import "jsr:@supabase/functions-js/edge-runtime.d.ts";

const cors = {
  "Access-Control-Allow-Origin": "https://3105.pages.dev",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Cache-Control": "no-store",
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });

const isUUID = (value: unknown): value is string =>
  typeof value === "string" &&
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value);

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);

  const url = Deno.env.get("SUPABASE_URL");
  const anon = Deno.env.get("SUPABASE_ANON_KEY");
  const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const authorization = req.headers.get("Authorization") || "";
  if (!url || !anon || !service) return json({ error: "server_configuration_error" }, 500);
  if (!/^Bearer\s+\S+$/i.test(authorization)) return json({ error: "unauthorized" }, 401);

  const userResponse = await fetch(url + "/auth/v1/user", {
    headers: { apikey: anon, Authorization: authorization },
  });
  if (!userResponse.ok) return json({ error: "unauthorized" }, 401);
  const user = await userResponse.json().catch(() => null);
  if (!isUUID(user?.id)) return json({ error: "unauthorized" }, 401);

  const roleResponse = await fetch(url + "/rest/v1/rpc/current_admin_role", {
    method: "POST",
    headers: { apikey: anon, Authorization: authorization, "Content-Type": "application/json" },
    body: "{}",
  });
  const role = roleResponse.ok ? await roleResponse.json().catch(() => null) : null;
  if (role !== "superadmin") return json({ error: "forbidden" }, 403);

  let input: { action?: string; email?: string; role?: string; user_id?: string };
  try { input = await req.json(); } catch { return json({ error: "invalid_json" }, 400); }

  const rpc = async (payload: Record<string, unknown>) => {
    const response = await fetch(url + "/rest/v1/rpc/manage_admin_user", {
      method: "POST",
      headers: {
        apikey: service,
        Authorization: "Bearer " + service,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ ...payload, p_admin: user.id }),
    });
    const data = await response.json().catch(() => null);
    return { response, data };
  };

  if (input.action === "invite") {
    const email = String(input.email || "").trim().toLowerCase();
    const newRole = input.role === "superadmin" ? "superadmin" : input.role === "admin" ? "admin" : "";
    if (!email || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || !newRole) {
      return json({ error: "invalid_invite" }, 400);
    }

    const inviteResponse = await fetch(url + "/auth/v1/invite", {
      method: "POST",
      headers: {
        apikey: service,
        Authorization: "Bearer " + service,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ email }),
    });
    const invited = await inviteResponse.json().catch(() => null);
    if (!inviteResponse.ok || !invited?.id) {
      return json({
        error: inviteResponse.status === 422 ? "email_already_registered_or_invited" : "invite_failed",
        detail: invited?.msg || invited?.message || null,
      }, inviteResponse.status || 502);
    }

    const { response, data } = await rpc({
      p_action: "add",
      p_user_id: invited.id,
      p_email: email,
      p_role: newRole,
    });
    if (!response.ok) return json({ error: "admin_registration_failed" }, 502);
    return json({ success: true, invited: true, admin: data });
  }

  const actions: Record<string, string> = {
    list: "list",
    activate: "activate",
    deactivate: "deactivate",
    remove: "remove",
  };
  const action = actions[input.action || ""];
  if (!action) return json({ error: "invalid_action" }, 400);
  if (action !== "list" && !isUUID(input.user_id)) return json({ error: "invalid_admin" }, 400);

  const { response, data } = await rpc({
    p_action: action,
    p_user_id: input.user_id || null,
    p_email: null,
    p_role: null,
  });
  if (!response.ok) return json({ error: "admin_operation_failed" }, response.status);
  return json({ success: true, data });
});
