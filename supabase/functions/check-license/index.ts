const reply = (status: number, body: unknown) =>
  Response.json(body, {
    status,
    headers: { "Cache-Control": "no-store" },
  });

async function hash(value: string) {
  const digest = await crypto.subtle.digest(
    "SHA-256",
    new TextEncoder().encode(value),
  );
  return Array.from(new Uint8Array(digest), (byte) =>
    byte.toString(16).padStart(2, "0")
  ).join("");
}

Deno.serve(async (request) => {
  if (request.method !== "POST") {
    return reply(405, { error: "method_not_allowed" });
  }

  try {
    const text = await request.text();
    if (text.length > 2048) {
      return reply(413, { error: "payload_too_large" });
    }

    const body = (() => {
      try {
        return JSON.parse(text);
      } catch {
        return null;
      }
    })();

    const device = body?.device_token;
    if (typeof device !== "string" || !/^[a-f0-9]{64}$/.test(device)) {
      return reply(400, { error: "invalid_device_token" });
    }

    const activate = body?.action === "activate";
    const validate = body?.action === "validate";
    const key = typeof body?.key === "string"
      ? body.key.trim().toUpperCase()
      : "";
    const id = body?.license_id;

    if (
      !(activate && /^3105-[A-F0-9]{48}$/.test(key)) &&
      !(validate && typeof id === "string" &&
        /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(id))
    ) {
      return reply(400, { error: "invalid_request" });
    }

    const url = Deno.env.get("SUPABASE_URL");
    const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!url || !service) {
      return reply(503, { error: "unavailable" });
    }

    const result = await fetch(url + "/rest/v1/rpc/check_license", {
      method: "POST",
      headers: {
        apikey: service,
        authorization: "Bearer " + service,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        p_key_hash: activate ? await hash(key) : null,
        p_license_id: validate ? id : null,
        p_device_hash: await hash(device),
      }),
    });

    if (!result.ok) {
      return reply(503, { error: "unavailable" });
    }

    const state = await result.json();
    return reply(state.status === "active" ? 200 : 403, state);
  } catch {
    return reply(503, { error: "unavailable" });
  }
});
