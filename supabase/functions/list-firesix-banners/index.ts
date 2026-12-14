const reply = (status: number, body: unknown) =>
  Response.json(body, { status, headers: { "Cache-Control": "public, max-age=60, stale-while-revalidate=300" } });

Deno.serve(async (request: Request) => {
  if (request.method !== "GET") return reply(405, { error: "method_not_allowed" });
  const url = Deno.env.get("SUPABASE_URL");
  const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !service) return reply(503, { error: "unavailable" });
  try {
    const query = new URLSearchParams({
      select: "id,title,alt_text,image_path,display_order",
      is_active: "eq.true",
      order: "display_order.asc,created_at.asc,id.asc",
      limit: "20",
    });
    const response = await fetch(url + "/rest/v1/firesix_banners?" + query, {
      headers: { apikey: service, authorization: "Bearer " + service },
    });
    if (!response.ok) return reply(503, { error: "unavailable" });
    const rows = await response.json();
    const banners = rows.map((row: Record<string, unknown>) => ({
      id: row.id,
      title: row.title,
      alt_text: row.alt_text,
      display_order: row.display_order,
      image_url: url + "/storage/v1/object/public/firesix-banners/" + row.image_path,
    }));
    return reply(200, { banners });
  } catch {
    return reply(503, { error: "unavailable" });
  }
});
