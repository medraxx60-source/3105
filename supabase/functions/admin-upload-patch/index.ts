import { decodePatchEnvelope, parseBinaryPlist, toBase64, toHex } from "../_shared/patch-envelope.ts";

const ADMIN_ID = "762294a1-273c-4d43-9595-2c27d39c0d84";
const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Cache-Control": "no-store",
};
const reply = (status: number, body: unknown) => Response.json(body, { status, headers: cors });

async function sha256(data: Uint8Array): Promise<Uint8Array> {
  return new Uint8Array(await crypto.subtle.digest("SHA-256", data));
}
function equalBytes(a: Uint8Array, b: Uint8Array): boolean {
  return a.length === b.length && a.every((value, index) => value === b[index]);
}
function decodeUUID(value: string): string | null {
  const normalized = value.toUpperCase();
  return /^[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}$/.test(normalized)
    ? normalized
    : null;
}

async function unlockContentKey(
  envelope: ReturnType<typeof decodePatchEnvelope>,
  password: string,
): Promise<Uint8Array> {
  if (!envelope.isPasswordProtected ||
      envelope.schemaVersion < 1 || envelope.schemaVersion > 3 ||
      !envelope.kdfSalt || envelope.kdfSalt.length !== 16 ||
      !envelope.kdfIterations || envelope.kdfIterations < 100000 ||
      envelope.kdfIterations > 1000000 ||
      ((envelope.keyAADVersion ?? envelope.schemaVersion) < 1) ||
      ((envelope.keyAADVersion ?? envelope.schemaVersion) > 3) ||
      !envelope.wrappedContentKey || envelope.wrappedContentKey.length < 28) {
    throw new Error("invalid_envelope");
  }
  const uuid = decodeUUID(envelope.packageID);
  if (!uuid) throw new Error("invalid_package_id");
  const passwordBytes = new TextEncoder().encode(password);
  if (!passwordBytes.length || passwordBytes.length > 1024) throw new Error("invalid_password");
  const material = await crypto.subtle.importKey("raw", passwordBytes, "PBKDF2", false, ["deriveBits"]);
  const wrappingKey = new Uint8Array(await crypto.subtle.deriveBits(
    { name: "PBKDF2", hash: "SHA-256", salt: envelope.kdfSalt, iterations: envelope.kdfIterations },
    material,
    256,
  ));
  const key = await crypto.subtle.importKey("raw", wrappingKey, "AES-GCM", false, ["decrypt"]);
  const aadVersion = envelope.keyAADVersion ?? envelope.schemaVersion;
  const keyAAD = new TextEncoder().encode("3105PATCH/v" + aadVersion + "/key/" + uuid);
  const wrapped = envelope.wrappedContentKey;
  const contentKey = new Uint8Array(await crypto.subtle.decrypt(
    { name: "AES-GCM", iv: wrapped.subarray(0, 12), additionalData: keyAAD, tagLength: 128 },
    key,
    wrapped.subarray(12),
  ));
  if (contentKey.length !== 32 || !equalBytes(await sha256(contentKey), envelope.keyFingerprint)) {
    throw new Error("key_fingerprint_mismatch");
  }
  const contentCryptoKey = await crypto.subtle.importKey("raw", contentKey, "AES-GCM", false, ["decrypt"]);
  const payloadAAD = new TextEncoder().encode(
    "3105PATCH/v" + envelope.schemaVersion + "/payload/" + uuid,
  );
  const payload = envelope.encryptedPayload;
  const plaintext = new Uint8Array(await crypto.subtle.decrypt(
    { name: "AES-GCM", iv: payload.subarray(0, 12), additionalData: payloadAAD, tagLength: 128 },
    contentCryptoKey,
    payload.subarray(12),
  ));
  await validateDecryptedPayload(plaintext, uuid, envelope.schemaVersion);
  return contentKey;
}


function isRecord(value: unknown): value is Record<string, unknown> {
  return !!value && typeof value === "object" && !Array.isArray(value) && !(value instanceof Uint8Array) && !(value instanceof Date);
}
function validBundleID(value: unknown): value is string {
  if (typeof value !== "string" || !value || value.trim() !== value ||
      new TextEncoder().encode(value).length > 255 || value.includes("/") || value.includes("\\") ||
      /[\u0000-\u001f\u007f]/.test(value)) return false;
  const parts = value.split(".");
  return parts.length >= 2 && parts.every(part =>
    !!part && /^[A-Za-z0-9-]+$/.test(part) && !part.startsWith("-") && !part.endsWith("-")
  );
}
function validRelativePath(value: unknown): value is string {
  if (typeof value !== "string" || !value || value.trim() !== value ||
      new TextEncoder().encode(value).length > 4096 || value.startsWith("/") ||
      value.includes("\\") || value.includes("//") || /[\u0000-\u001f\u007f]/.test(value)) return false;
  return value.split("/").every(part => !!part && part !== "." && part !== "..");
}
async function validateDecryptedPayload(plaintext: Uint8Array, packageID: string, schemaVersion: number): Promise<void> {
  const payload = parseBinaryPlist(plaintext);
  const project = payload.project;
  const digests = payload.replacementDigests;
  if (!isRecord(project) || !isRecord(digests)) {
    throw new Error("invalid_project_payload");
  }

  // Match PatchProject.init(from:) in the iOS app:
  // decodeIfPresent treats both a missing key and plist null as absent,
  // then supplies the same legacy-compatible default.
  const author = project.author == null ? "" : project.author;
  const isPrivate = project.isPrivate == null ? false : project.isPrivate;
  const bundleIdentifiers = project.bundleIdentifiers == null ? [] : project.bundleIdentifiers;
  const directories = project.directories == null ? [] : project.directories;

  if (typeof project.id !== "string" || project.id.toLowerCase() !== packageID.toLowerCase() ||
      typeof project.name !== "string" || !project.name.trim() ||
      new TextEncoder().encode(project.name).length > 120 ||
      typeof author !== "string" || new TextEncoder().encode(author).length > 160 ||
      /[\u0000-\u001f\u007f]/.test(author) ||
      typeof isPrivate !== "boolean" ||
      (isPrivate && schemaVersion < 3) ||
      !(project.createdAt instanceof Date) || !(project.updatedAt instanceof Date) ||
      !Array.isArray(bundleIdentifiers) ||
      !Array.isArray(directories) || !Array.isArray(project.rules)) {
    throw new Error("invalid_project_payload");
  }
  const bundles = new Set<string>();
  for (const id of bundleIdentifiers) {
    if (!validBundleID(id) || bundles.has(id)) throw new Error("invalid_bundle_identifier");
    bundles.add(id);
  }
  const directoryIDs = new Set<string>();
  const directoryTargets = new Set<string>();
  for (const directory of directories) {
    if (!isRecord(directory) || typeof directory.id !== "string" ||
        !/^[0-9a-f-]{36}$/i.test(directory.id) ||
        !validBundleID(directory.bundleID) || !validRelativePath(directory.relativePath) ||
        directoryIDs.has(directory.id)) throw new Error("invalid_project_directory");
    if (bundles.size && !bundles.has(directory.bundleID)) throw new Error("directory_bundle_mismatch");
    directoryIDs.add(directory.id);
    const target = directory.bundleID + "\0" + directory.relativePath;
    if (directoryTargets.has(target)) throw new Error("duplicate_directory_target");
    directoryTargets.add(target);
  }
  const ruleIDs = new Set<string>();
  const targets = new Set<string>();
  for (const rule of project.rules) {
    if (!isRecord(rule) || typeof rule.id !== "string" ||
        !/^[0-9a-f-]{36}$/i.test(rule.id) ||
        !validBundleID(rule.bundleID) || !validRelativePath(rule.relativePath) ||
        typeof rule.replacementFilename !== "string" || !rule.replacementFilename ||
        new TextEncoder().encode(rule.replacementFilename).length > 255 ||
        rule.replacementFilename.includes("/") || rule.replacementFilename.includes("\\") ||
        /[\u0000-\u001f\u007f]/.test(rule.replacementFilename) ||
        !(rule.replacementData instanceof Uint8Array) || ruleIDs.has(rule.id)) {
      throw new Error("invalid_project_rule");
    }
    if (bundles.size && !bundles.has(rule.bundleID)) throw new Error("rule_bundle_mismatch");
    const target = rule.bundleID + "\0" + rule.relativePath;
    if (targets.has(target) || directoryTargets.has(target)) throw new Error("duplicate_rule_target");
    ruleIDs.add(rule.id);
    targets.add(target);
    const digest = digests[rule.id.toUpperCase()];
    if (!(digest instanceof Uint8Array) || !equalBytes(await sha256(rule.replacementData), digest)) {
      throw new Error("replacement_digest_mismatch");
    }
  }
  const allBundles = new Set([...bundles, ...directories.map((x: Record<string, unknown>) => x.bundleID), ...project.rules.map((x: Record<string, unknown>) => x.bundleID)]);
  if (!allBundles.size || Object.keys(digests).length !== project.rules.length ||
      (isPrivate && (project.rules.length + directories.length === 0))) {
    throw new Error("invalid_project_contents");
  }
}

Deno.serve(async (request: Request) => {
  if (request.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
  if (request.method !== "POST") return reply(405, { error: "method_not_allowed" });

  const authorization = request.headers.get("authorization") ?? "";
  if (!/^Bearer [^\s]+$/i.test(authorization)) return reply(401, { error: "unauthorized" });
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
    if (user?.id !== ADMIN_ID) return reply(403, { error: "forbidden" });

    const form = await request.formData();
    const file = form.get("file");
    const password = form.get("password");
    if (!(file instanceof File) || typeof password !== "string" ||
        !file.name.toLowerCase().endsWith(".3105")) {
      return reply(400, { error: "invalid_upload" });
    }
    if (file.size < 40 || file.size > 5 * 1024 * 1024) {
      return reply(413, { error: "package_size_limit" });
    }
    const bytes = new Uint8Array(await file.arrayBuffer());
    const envelope = decodePatchEnvelope(bytes);
    const packageID = decodeUUID(envelope.packageID);
    if (!packageID) return reply(400, { error: "invalid_package_id" });

    let contentKey: Uint8Array;
    try {
      contentKey = await unlockContentKey(envelope, password);
    } catch {
      return reply(400, { error: "package_password_or_integrity_invalid" });
    }

    const row = {
      package_id: packageID,
      filename: file.name,
      schema_version: envelope.schemaVersion,
      key_fingerprint: toHex(envelope.keyFingerprint),
      package_data_base64: toBase64(bytes),
      content_key_base64: toBase64(contentKey),
      is_active: true,
      uploaded_by: user.id,
    };
    const result = await fetch(url + "/rest/v1/licensed_patch_packages", {
      method: "POST",
      headers: {
        apikey: service,
        authorization: "Bearer " + service,
        "Content-Type": "application/json",
        Prefer: "return=minimal",
      },
      body: JSON.stringify(row),
    });
    if (result.status === 409) return reply(409, { error: "package_already_registered" });
    if (!result.ok) return reply(503, { error: "registration_failed" });
    return reply(201, { package_id: packageID, filename: file.name, registered: true });
  } catch {
    return reply(400, { error: "invalid_package_or_request" });
  }
});
