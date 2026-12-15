const headers = {
  'Cache-Control': 'no-store, max-age=0',
  'Pragma': 'no-cache',
  'Access-Control-Allow-Origin': 'https://3105.pages.dev',
  'Access-Control-Allow-Headers': 'authorization, apikey, content-type, x-client-info',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};
const reply = (status: number, body: unknown) => Response.json(body, {status, headers});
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

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response(null, {status: 204, headers});
  if (req.method !== 'POST') return reply(405, {error: 'method_not_allowed'});
  const authorization = req.headers.get('authorization') ?? '';
  if (!/^Bearer\s+\S+$/i.test(authorization)) return reply(401, {error: 'unauthorized'});
  const url = Deno.env.get('SUPABASE_URL');
  const anon = Deno.env.get('SUPABASE_ANON_KEY');
  const service = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!url || !anon || !service) return reply(503, {error: 'unavailable'});
  try {
    const auth = await fetch(url + '/auth/v1/user', {headers: {apikey: anon, authorization}});
    if (auth.status === 401 || auth.status === 403) return reply(401, {error: 'unauthorized'});
    if (!auth.ok) return reply(503, {error: 'unavailable'});
    const user = await auth.json();
    if (!(await currentAdminRole(url, anon, authorization))) return reply(403, {error: "forbidden"});
    const body = await req.json().catch(() => null);
    const licenseId = body?.license_id;
    if (typeof licenseId !== 'string' || !/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(licenseId)) {
      return reply(400, {error: 'invalid_id'});
    }
    const result = await fetch(url + '/rest/v1/rpc/get_admin_license_key', {
      method: 'POST',
      headers: {apikey: service, authorization: 'Bearer ' + service, 'Content-Type': 'application/json'},
      body: JSON.stringify({p_license_id: licenseId}),
    });
    if (!result.ok) return reply(503, {error: 'unavailable'});
    const key = await result.json();
    if (typeof key !== 'string') return reply(404, {error: 'key_unavailable'});
    return reply(200, {key});
  } catch {
    return reply(503, {error: 'unavailable'});
  }
});