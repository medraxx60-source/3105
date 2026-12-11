import "jsr:@supabase/functions-js/edge-runtime.d.ts";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);

  const url = Deno.env.get("SUPABASE_URL")!;
  const anon = Deno.env.get("SUPABASE_ANON_KEY")!;
  const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const authorization = req.headers.get("Authorization") || "";
  if (!authorization.startsWith("Bearer ")) return json({ error: "unauthorized" }, 401);

  const userResponse = await fetch(url + "/auth/v1/user", {
    headers: { apikey: anon, Authorization: authorization },
  });
  if (!userResponse.ok) return json({ error: "unauthorized" }, 401);

  const roleResponse = await fetch(url + "/rest/v1/rpc/current_admin_role", {
    method: "POST",
    headers: { apikey: anon, Authorization: authorization, "Content-Type": "application/json" },
    body: "{}",
  });
  const role = roleResponse.ok ? await roleResponse.json().catch(() => null) : null;
  if (role !== "superadmin") return json({ error: "forbidden" }, 403);

  let input: { action?: string; email?: string; role?: string; user_id?: string };
  try { input = await req.json(); } catch { return json({ error: "invalid_json" }, 400); }

  const actions: Record<string, string> = {
    list: "list",
    activate: "activate",
    deactivate: "deactivate",
    remove: "remove",
  };

  if (input.action === "invite") {
    const email = String(input.email || "").trim().toLowerCase();
    const newRole = input.role === "superadmin" ? "superadmin" : input.role === "admin" ? "admin" : "";
    if (!email || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || !newRole) {
      return json({ error: "invalid_invite" }, 400);
    }
    if (!service) return json({ error: "server_configuration_error" }, 500);

    const inviteResponse = await fetch(url + "/auth/v1/invite", {
      method: "POST",
      headers: { apikey: service, Authorization: "Bearer " + service, "Content-Type": "application/json" },
      body: JSON.stringify({ email }),
    });
    const invited = await inviteResponse.json().catch(() => null);
    if (!inviteResponse.ok || !invited?.id) {
      return json({ error: inviteResponse.status === 422 ? "email_already_registered_or_invited" : "invite_failed", detail: invited?.msg || invited?.message || null }, inviteResponse.status || 502);
    }

    const registerResponse = await fetch(url + "/rest/v1/rpc/manage_admin_user", {
      method: "POST",
      headers: { apikey: anon, Authorization: authorization, "Content-Type": "application/json" },
      body: JSON.stringify({ p_action: "add", p_user_id: invited.id, p_email: email, p_role: newRole }),
    });
    const registered = await registerResponse.json().catch(() => null);
    if (!registerResponse.ok) return json({ error: "admin_registration_failed", detail: registered }, 502);
    return json({ success: true, invited: true, admin: registered });
  }

  const action = actions[input.action || ""];
  if (!action) return json({ error: "invalid_action" }, 400);
  const rpcResponse = await fetch(url + "/rest/v1/rpc/manage_admin_user", {
    method: "POST",
    headers: { apikey: anon, Authorization: authorization, "Content-Type": "application/json" },
    body: JSON.stringify({
      p_action: action,
      p_user_id: input.user_id || null,
      p_email: null,
      p_role: null,
    }),
  });
  const result = await rpcResponse.json().catch(() => null);
  if (!rpcResponse.ok) return json({ error: "admin_operation_failed", detail: result }, rpcResponse.status);
  return json({ success: true, data: result });
});
