const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Cache-Control": "no-store",
};
const reply = (status: number, body: unknown) => Response.json(body, { status, headers: cors });
const validUUID = (value: unknown): value is string =>
  typeof value === "string" && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value);
const validOrder = (value: unknown): value is number =>
  Number.isSafeInteger(value) && (value as number) >= -2147483648 && (value as number) <= 2147483647;

async function authenticatedAdmin(url: string, anon: string, authorization: string): Promise<string | null> {
  const auth = await fetch(url + "/auth/v1/user", { headers: { apikey: anon, authorization } });
  if (!auth.ok) return null;
  const user = await auth.json().catch(() => null);
  if (typeof user?.id !== "string" || !/^[0-9a-f-]{36}$/i.test(user.id)) return null;
  const role = await fetch(url + "/rest/v1/rpc/current_admin_role", {
    method: "POST",
    headers: { apikey: anon, authorization, "Content-Type": "application/json" },
    body: "{}",
  });
  if (!role.ok) return null;
  const value = await role.json().catch(() => null);
  return value === "admin" || value === "superadmin" ? user.id : null;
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
    const adminUserID = await authenticatedAdmin(url, anon, authorization);
    if (!adminUserID) return reply(403, { error: "forbidden" });
    const text = await request.text();
    if (text.length > 8 * 1024 * 1024) return reply(413, { error: "payload_too_large" });
    const input = (() => { try { return JSON.parse(text); } catch { return null; } })();
    const action = input?.action;
    const headers = { apikey: service, authorization: "Bearer " + service };
    const tableURL = url + "/rest/v1/firesix_banners";
    if (action === "list") {
      const query = new URLSearchParams({ select: "id,title,alt_text,image_path,display_order,is_active,created_at,updated_at", order: "display_order.asc,created_at.asc,id.asc" });
      const response = await fetch(tableURL + "?" + query, { headers });
      if (!response.ok) return reply(503, { error: "list_failed" });
      return reply(200, { banners: await response.json() });
    }
    if (action === "upload") {
      const file = input?.file;
      if (!file || typeof file.name !== "string" || typeof file.type !== "string" ||
          typeof file.base64 !== "string" || file.base64.length > 7 * 1024 * 1024) {
        return reply(400, { error: "invalid_file" });
      }
      const allowed = new Set(["image/jpeg", "image/png", "image/webp"]);
      if (!allowed.has(file.type)) return reply(400, { error: "unsupported_image_type" });
      // Reject malformed/non-canonical base64 before decoding and enforce the
      // bucket's 5 MiB limit against the actual decoded bytes.
      if (!/^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/.test(file.base64)) {
        return reply(400, { error: "invalid_file_encoding" });
      }
      let binary: Uint8Array;
      try { binary = Uint8Array.from(atob(file.base64), c => c.charCodeAt(0)); }
      catch { return reply(400, { error: "invalid_file_encoding" }); }
      if (!binary.length || binary.length > 5 * 1024 * 1024) return reply(400, { error: "invalid_file_size" });

      // Validate the actual file signature; the browser-supplied MIME type is not trusted.
      const isJPEG = binary.length >= 3 && binary[0] === 0xff && binary[1] === 0xd8 && binary[2] === 0xff;
      const isPNG = binary.length >= 8 &&
        binary[0] === 0x89 && binary[1] === 0x50 && binary[2] === 0x4e && binary[3] === 0x47 &&
        binary[4] === 0x0d && binary[5] === 0x0a && binary[6] === 0x1a && binary[7] === 0x0a;
      const isWebP = binary.length >= 12 &&
        String.fromCharCode(...binary.subarray(0, 4)) === "RIFF" &&
        String.fromCharCode(...binary.subarray(8, 12)) === "WEBP";
      if ((file.type === "image/jpeg" && !isJPEG) ||
          (file.type === "image/png" && !isPNG) ||
          (file.type === "image/webp" && !isWebP)) {
        return reply(400, { error: "image_signature_mismatch" });
      }
      const extension = file.type === "image/jpeg" ? "jpg" : file.type === "image/png" ? "png" : "webp";
      const id = crypto.randomUUID();
      const path = "banners/" + id + "/banner." + extension;
      const storage = await fetch(url + "/storage/v1/object/firesix-banners/" + path, {
        method: "POST",
        headers: { ...headers, "Content-Type": file.type, "x-upsert": "false" },
        body: binary,
      });
      if (!storage.ok) return reply(503, { error: "storage_upload_failed" });
      if (input.title !== undefined && (typeof input.title !== "string" || input.title.length > 120)) {
        await fetch(url + "/storage/v1/object/firesix-banners", {
          method: "DELETE", headers: { ...headers, "Content-Type": "application/json" },
          body: JSON.stringify({ prefixes: [path] }),
        });
        return reply(400, { error: "invalid_title" });
      }
      if (input.alt_text !== undefined && (typeof input.alt_text !== "string" || input.alt_text.length > 240)) {
        await fetch(url + "/storage/v1/object/firesix-banners", {
          method: "DELETE", headers: { ...headers, "Content-Type": "application/json" },
          body: JSON.stringify({ prefixes: [path] }),
        });
        return reply(400, { error: "invalid_alt_text" });
      }
      if (input.display_order !== undefined && !validOrder(input.display_order)) {
        await fetch(url + "/storage/v1/object/firesix-banners", {
          method: "DELETE", headers: { ...headers, "Content-Type": "application/json" },
          body: JSON.stringify({ prefixes: [path] }),
        });
        return reply(400, { error: "invalid_order" });
      }
      const row = {
        id, title: input.title ?? "",
        alt_text: input.alt_text ?? "",
        image_path: path,
        display_order: input.display_order ?? 0,
        is_active: typeof input.is_active === "boolean" ? input.is_active : true,
        updated_by: adminUserID,
      };
      const saved = await fetch(tableURL, {
        method: "POST",
        headers: { ...headers, "Content-Type": "application/json", Prefer: "return=representation" },
        body: JSON.stringify(row),
      });
      if (!saved.ok) {
        const cleanup = await fetch(url + "/storage/v1/object/firesix-banners", {
          method: "DELETE", headers: { ...headers, "Content-Type": "application/json" },
          body: JSON.stringify({ prefixes: [path] }),
        });
        return reply(503, { error: "metadata_save_failed", storage_cleanup_pending: !cleanup.ok });
      }
      return reply(200, { banner: (await saved.json())[0] });
    }
    if (action === "update") {
      if (!validUUID(input?.id)) return reply(400, { error: "invalid_id" });
      const patch: Record<string, unknown> = { updated_at: new Date().toISOString() };
      if (typeof input.title === "string" && input.title.length <= 120) patch.title = input.title;
      else if (input.title !== undefined) return reply(400, { error: "invalid_title" });
      if (typeof input.alt_text === "string" && input.alt_text.length <= 240) patch.alt_text = input.alt_text;
      else if (input.alt_text !== undefined) return reply(400, { error: "invalid_alt_text" });
      if (validOrder(input.display_order)) patch.display_order = input.display_order;
      else if (input.display_order !== undefined) return reply(400, { error: "invalid_order" });
      if (typeof input.is_active === "boolean") patch.is_active = input.is_active;
      else if (input.is_active !== undefined) return reply(400, { error: "invalid_status" });
      const response = await fetch(tableURL + "?id=eq." + input.id, {
        method: "PATCH",
        headers: { ...headers, "Content-Type": "application/json", Prefer: "return=representation" },
        body: JSON.stringify(patch),
      });
      if (!response.ok) return reply(503, { error: "update_failed" });
      const rows = await response.json();
      return rows.length ? reply(200, { banner: rows[0] }) : reply(404, { error: "not_found" });
    }
    if (action === "delete") {
      if (!validUUID(input?.id)) return reply(400, { error: "invalid_id" });
      const lookup = await fetch(tableURL + "?select=image_path&id=eq." + input.id, { headers });
      if (!lookup.ok) return reply(503, { error: "lookup_failed" });
      const rows = await lookup.json();
      if (!rows.length) return reply(404, { error: "not_found" });
      const removed = await fetch(tableURL + "?id=eq." + input.id, {
        method: "DELETE", headers: { ...headers, Prefer: "return=minimal" },
      });
      if (!removed.ok) return reply(503, { error: "delete_failed" });
      const storage = await fetch(url + "/storage/v1/object/firesix-banners", {
        method: "DELETE", headers: { ...headers, "Content-Type": "application/json" },
        body: JSON.stringify({ prefixes: [rows[0].image_path] }),
      });
      if (!storage.ok) return reply(200, { deleted: true, storage_cleanup_pending: true });
      return reply(200, { deleted: true, storage_cleanup_pending: false });
    }
    return reply(400, { error: "invalid_action" });
  } catch {
    return reply(503, { error: "unavailable" });
  }
});
