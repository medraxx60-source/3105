const headers = {
  'Cache-Control': 'no-store, max-age=0',
  'Pragma': 'no-cache',
  'Access-Control-Allow-Origin': 'https://3105.pages.dev',
  'Access-Control-Allow-Headers': 'authorization, apikey, content-type, x-client-info',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};
const reply = (status: number, body: unknown) => Response.json(body, { status, headers });
const hex = (bytes: Uint8Array) => Array.from(bytes, b => b.toString(16).padStart(2, '0')).join('');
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
  if (!/^Bearer \S+$/i.test(authorization)) return reply(401, {error: 'unauthorized'});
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
    const days = body?.duration_days;
    const count = body?.count ?? 1;
    if (![1, 3, 7].includes(days) || !Number.isInteger(count) || count < 1 || count > 100) {
      return reply(400, {error: 'invalid_duration_or_count'});
    }
    const keys = await Promise.all(Array.from({length: count}, async () => {
      const key = '3105-' + hex(crypto.getRandomValues(new Uint8Array(24))).toUpperCase();
      const hash = hex(new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(key))));
      return {key, hash};
    }));
    const result = await fetch(url + '/rest/v1/rpc/issue_licenses_with_keys', {
      method: 'POST',
      headers: {apikey: service, authorization: 'Bearer ' + service, 'Content-Type': 'application/json'},
      body: JSON.stringify({
        p_hashes: keys.map(entry => entry.hash),
        p_keys: keys.map(entry => entry.key),
        p_days: days,
        p_admin: user.id,
      }),
    });
    if (!result.ok) return reply(500, {error: 'issuance_failed'});
    const rows: {key_hash: string; license_id: string}[] = await result.json();
    if (!Array.isArray(rows) || rows.length !== keys.length) return reply(500, {error: 'issuance_failed'});
    const ids = new Map(rows.map(row => [row.key_hash, row.license_id]));
    return reply(201, {licenses: keys.map(({key, hash}) => ({id: ids.get(hash), key, duration_days: days}))});
  } catch {
    return reply(503, {error: 'unavailable'});
  }
});