import { decodePatchEnvelope, parseBinaryPlist, toBase64, toHex } from "./patch-envelope.ts";

const cors = {
  "Access-Control-Allow-Origin": "https://3105.pages.dev",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Cache-Control": "no-store",
};
const reply = (status: number, body: unknown) => Response.json(body, { status, headers: cors });

function toArrayBuffer(data: Uint8Array): ArrayBuffer {
  const copy = new Uint8Array(data.byteLength);
  copy.set(data);
  return copy.buffer;
}

async function sha256(data: Uint8Array): Promise<Uint8Array> {
  return new Uint8Array(await crypto.subtle.digest("SHA-256", toArrayBuffer(data)));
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
): Promise<{ contentKey: Uint8Array; report: Record<string, unknown> }> {
  const uuid = decodeUUID(envelope.packageID);
  if (!uuid) throw new Error("invalid_package_id");
  let contentKey: Uint8Array;
  if (envelope.isPasswordProtected) {
    if (!password || !envelope.kdfSalt || !envelope.kdfIterations || !envelope.wrappedContentKey) {
      throw new Error("password_required");
    }
    const passwordBytes = new TextEncoder().encode(password);
    if (passwordBytes.length > 1024) throw new Error("password_too_long");
    const material = await crypto.subtle.importKey("raw", toArrayBuffer(passwordBytes), "PBKDF2", false, ["deriveBits"]);
    const wrappingKey = new Uint8Array(await crypto.subtle.deriveBits(
      { name: "PBKDF2", hash: "SHA-256", salt: toArrayBuffer(envelope.kdfSalt), iterations: envelope.kdfIterations },
      material,
      256,
    ));
    const key = await crypto.subtle.importKey("raw", toArrayBuffer(wrappingKey), "AES-GCM", false, ["decrypt"]);
    const aadVersion = envelope.keyAADVersion ?? envelope.schemaVersion;
    const keyAAD = new TextEncoder().encode("3105PATCH/v" + aadVersion + "/key/" + uuid);
    const wrapped = envelope.wrappedContentKey;
    contentKey = new Uint8Array(await crypto.subtle.decrypt(
      { name: "AES-GCM", iv: toArrayBuffer(wrapped.subarray(0, 12)), additionalData: toArrayBuffer(keyAAD), tagLength: 128 },
      key,
      toArrayBuffer(wrapped.subarray(12)),
    ));
  } else {
    // The IPA uses the embedded publicContentKey and does not require a password
    // for unprotected packages, even if a password field happens to be populated.
    if (!envelope.publicContentKey) throw new Error("missing_public_content_key");
    contentKey = envelope.publicContentKey;
  }
  if (contentKey.length !== 32 || !equalBytes(await sha256(contentKey), envelope.keyFingerprint)) {
    throw new Error("key_fingerprint_mismatch");
  }
  const contentCryptoKey = await crypto.subtle.importKey("raw", toArrayBuffer(contentKey), "AES-GCM", false, ["decrypt"]);
  const payloadAAD = new TextEncoder().encode(
    "3105PATCH/v" + envelope.schemaVersion + "/payload/" + uuid,
  );
  const payload = envelope.encryptedPayload;
  const plaintext = new Uint8Array(await crypto.subtle.decrypt(
    { name: "AES-GCM", iv: toArrayBuffer(payload.subarray(0, 12)), additionalData: toArrayBuffer(payloadAAD), tagLength: 128 },
    contentCryptoKey,
    toArrayBuffer(payload.subarray(12)),
  ));
  const report = await validateDecryptedPayload(plaintext, uuid, envelope.schemaVersion);
  return { contentKey, report };
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return !!value && typeof value === "object" && !Array.isArray(value) && !(value instanceof Uint8Array) && !(value instanceof Date);
}
function validUUID(value: unknown): value is string {
  return typeof value === "string" &&
    /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value);
}
function validBundleID(value: unknown): value is string {
  if (typeof value !== "string" || !value || value.trim() !== value ||
      /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value) ||
      new TextEncoder().encode(value).length > 255 || value.includes("/") || value.includes("\\") ||
      /[\u0000-\u001f\u007f-\u009f]/.test(value)) return false;
  const parts = value.split(".");
  return parts.length >= 2 && parts.every(part =>
    !!part && /^[A-Za-z0-9-]+$/.test(part) && !part.startsWith("-") && !part.endsWith("-")
  );
}
function validRelativePath(value: unknown): value is string {
  if (typeof value !== "string" || !value || value.trim() !== value ||
      new TextEncoder().encode(value).length > 4096 || value.startsWith("/") ||
      value.includes("\\") || value.includes("//") || /[\u0000-\u001f\u007f-\u009f]/.test(value)) return false;
  return value.split("/").every(part => !!part && part !== "." && part !== "..");
}
async function validateDecryptedPayload(plaintext: Uint8Array, packageID: string, schemaVersion: number): Promise<Record<string, unknown>> {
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
  const declaredAppGroups = project.appGroups == null ? [] : project.appGroups;
  const declaredAppGroupIdentifiers = project.appGroupIdentifiers == null
    ? []
    : project.appGroupIdentifiers;
  const declaredSystemAppGroupIdentifiers = project.systemAppGroupIdentifiers == null
    ? []
    : project.systemAppGroupIdentifiers;
  const appGroups = Array.isArray(declaredAppGroups) &&
      Array.isArray(declaredAppGroupIdentifiers) &&
      Array.isArray(declaredSystemAppGroupIdentifiers)
    ? [...new Set([...declaredAppGroups, ...declaredAppGroupIdentifiers])]
    : null;
  const directories = project.directories == null ? [] : project.directories;

  if (typeof project.id !== "string" || project.id.toLowerCase() !== packageID.toLowerCase() ||
      typeof project.name !== "string" || !project.name.trim() ||
      new TextEncoder().encode(project.name).length > 120 ||
      typeof author !== "string" || new TextEncoder().encode(author).length > 160 ||
      /[\u0000-\u001f\u007f-\u009f]/.test(author) ||
      typeof isPrivate !== "boolean" ||
      (isPrivate && schemaVersion < 3) ||
      !(project.createdAt instanceof Date) || !(project.updatedAt instanceof Date) ||
      !Array.isArray(bundleIdentifiers) ||
      !Array.isArray(appGroups) ||
      !Array.isArray(directories) || !Array.isArray(project.rules)) {
    throw new Error("invalid_project_payload");
  }
  // System App Groups use a distinct container identity and are not routed
  // through the ordinary App Group resolver until that path is implemented.
  if (!Array.isArray(declaredSystemAppGroupIdentifiers)) {
    throw new Error("invalid_project_payload");
  }
  if (declaredSystemAppGroupIdentifiers.length > 0) {
    throw new Error("unsupported_system_app_group");
  }
  const bundles = new Set<string>();
  for (const id of bundleIdentifiers) {
    if (!validBundleID(id) || bundles.has(id)) throw new Error("invalid_bundle_identifier");
    bundles.add(id);
  }
  const appGroupIDs = new Set<string>();
  for (const groupID of appGroups) {
    if (!validBundleID(groupID) || !String(groupID).startsWith("group.") || appGroupIDs.has(groupID)) {
      throw new Error("invalid_app_group_identifier");
    }
    appGroupIDs.add(groupID);
  }
  const directoryIDs = new Set<string>();
  const directoryTargets = new Set<string>();
  for (const directory of directories) {
    const suppliedKind = directory && isRecord(directory) ? (directory.containerKind ?? "app") : "app";
    if (!isRecord(directory) || !validUUID(directory.id) ||
        !validBundleID(directory.bundleID) || !validRelativePath(directory.relativePath) ||
        !["app", "application", "appGroup", "app_group", "app-group"].includes(String(suppliedKind)) ||
        directoryIDs.has(directory.id.toUpperCase())) throw new Error("invalid_project_directory");
    const isAppGroup = ["appGroup", "app_group", "app-group"].includes(String(suppliedKind)) ||
      appGroupIDs.has(directory.bundleID);
    if (isAppGroup && !String(directory.bundleID).startsWith("group.")) throw new Error("invalid_app_group_identifier");
    if (bundles.size && !bundles.has(directory.bundleID) && !isAppGroup) throw new Error("directory_bundle_mismatch");
    directoryIDs.add(directory.id.toUpperCase());
    const target = (isAppGroup ? "appGroup" : "app") + "\0" + directory.bundleID + "\0" + directory.relativePath;
    if (directoryTargets.has(target)) throw new Error("duplicate_directory_target");
    directoryTargets.add(target);
  }
  const settings = project.settings;
  // Schema 9 writers encode an empty settings catalog as [] rather than
  // omitting the key or serializing an empty { schemaVersion, fields } object.
  if (settings != null && !(Array.isArray(settings) && settings.length === 0)) {
    if (!isRecord(settings) || settings.schemaVersion !== 1 ||
        !Array.isArray(settings.fields) || settings.fields.length > 128) {
      throw new Error("invalid_project_settings");
    }
    const settingIDs = new Set<string>();
    for (const field of settings.fields) {
      if (!isRecord(field) || typeof field.id !== "string" ||
          !/^[A-Za-z0-9_.-]{1,128}$/.test(field.id) ||
          new TextEncoder().encode(field.id).length > 128 ||
          typeof field.label !== "string" || !field.label ||
          new TextEncoder().encode(field.label).length > 256 ||
          !["string", "boolean", "integer", "double", "date", "data"].includes(String(field.type)) ||
          (field.encoding != null && !["utf8", "base64"].includes(String(field.encoding))) ||
          (field.multiline != null && typeof field.multiline !== "boolean") ||
          (field.canRemove != null && typeof field.canRemove !== "boolean") ||
          (field.options != null && (!Array.isArray(field.options) || field.options.length > 128)) ||
          settingIDs.has(field.id)) {
        throw new Error("invalid_project_setting_field");
      }
      if (Object.prototype.hasOwnProperty.call(field, "default")) {
        const value = field.default;
        const validDefault =
          (field.type === "string" && typeof value === "string") ||
          (field.type === "boolean" && typeof value === "boolean") ||
          (field.type === "integer" && typeof value === "number" && Number.isSafeInteger(value)) ||
          (field.type === "double" && typeof value === "number" && Number.isFinite(value)) ||
          (field.type === "date" && (value instanceof Date || (typeof value === "string" && Number.isFinite(Date.parse(value))))) ||
          (field.type === "data" && (typeof value === "string" || value instanceof Uint8Array));
        if (!validDefault) throw new Error("invalid_project_setting_default");
      }
      if (Array.isArray(field.options)) {
        for (const option of field.options) {
          if (!isRecord(option) || typeof option.label !== "string" || !option.label ||
              new TextEncoder().encode(option.label).length > 256 ||
              !Object.prototype.hasOwnProperty.call(option, "value")) {
            throw new Error("invalid_project_setting_option");
          }
          const value = option.value;
          const validOptionValue =
            (field.type === "string" && typeof value === "string") ||
            (field.type === "boolean" && typeof value === "boolean") ||
            (field.type === "integer" && typeof value === "number" && Number.isSafeInteger(value)) ||
            (field.type === "double" && typeof value === "number" && Number.isFinite(value)) ||
            (field.type === "date" && (value instanceof Date ||
              (typeof value === "string" && Number.isFinite(Date.parse(value))))) ||
            (field.type === "data" && (typeof value === "string" || value instanceof Uint8Array));
          if (!validOptionValue) throw new Error("invalid_project_setting_option");
        }
      }
      settingIDs.add(field.id);
    }
  }
  const ruleIDs = new Set<string>();
  const targets = new Set<string>();
  for (const rule of project.rules) {
    if (!isRecord(rule)) throw new Error("invalid_project_rule");
    const ruleID = rule.id;
    if (!validUUID(ruleID) ||
        !validBundleID(rule.bundleID) || !validRelativePath(rule.relativePath) ||
        ruleIDs.has(ruleID.toUpperCase())) {
      throw new Error("invalid_project_rule");
    }
    // Legacy schemas use replacementData; schema 9 stores these bytes as bytes.
    const replacementData = rule.replacementData ?? rule.bytes;
    const replacementFilename = rule.replacementFilename ??
      rule.relativePath.split("/").at(-1);
    const operation = rule.operation ?? "replace";
    const containerKind = rule.containerKind ?? "app";
    if (!(replacementData instanceof Uint8Array) ||
        typeof replacementFilename !== "string" || !replacementFilename ||
        new TextEncoder().encode(replacementFilename).length > 255 ||
        replacementFilename.includes("/") || replacementFilename.includes("\\") ||
        Array.from(replacementFilename).some(character => {
          const code = character.charCodeAt(0);
          return code < 32 || (code >= 127 && code <= 159);
        }) ||
        !["replace", "mergePlist", "mergeJson"].includes(String(operation)) ||
        !["app", "application", "appGroup", "app_group", "app-group"].includes(String(containerKind))) {
      throw new Error("invalid_project_rule");
    }
    const isAppGroup = ["appGroup", "app_group", "app-group"].includes(String(containerKind)) ||
      appGroupIDs.has(rule.bundleID);
    if (isAppGroup && !String(rule.bundleID).startsWith("group.")) throw new Error("invalid_app_group_identifier");
    if (bundles.size && !bundles.has(rule.bundleID) && !isAppGroup) {
      throw new Error("rule_bundle_mismatch");
    }
    const target = (isAppGroup ? "appGroup" : "app") + "\0" + rule.bundleID + "\0" + rule.relativePath;
    if (targets.has(target) || directoryTargets.has(target)) throw new Error("duplicate_rule_target");
    ruleIDs.add(ruleID.toUpperCase());
    targets.add(target);
    const digest = digests[ruleID.toUpperCase()] ?? digests[ruleID] ??
      Object.entries(digests).find(([key]) => key.toLowerCase() === ruleID.toLowerCase())?.[1];
    if (!(digest instanceof Uint8Array) || !equalBytes(await sha256(replacementData), digest)) {
      throw new Error("replacement_digest_mismatch");
    }
  }
  const allBundles = new Set([...bundles, ...appGroupIDs, ...directories.map((x: Record<string, unknown>) => x.bundleID), ...project.rules.map((x: Record<string, unknown>) => x.bundleID)]);
  if (!allBundles.size || Object.keys(digests).length !== project.rules.length) {
    throw new Error("invalid_project_contents");
  }
  if (author.trim() !== author) throw new Error("invalid_project_author");
  return {
    projectName: project.name,
    author,
    isPrivate,
    bundleIdentifierCount: allBundles.size,
    directoryCount: directories.length,
    ruleCount: project.rules.length,
    replacementBytes: project.rules.reduce((total: number, rule: Record<string, unknown>) => {
      const data = (rule.replacementData ?? rule.bytes) as Uint8Array;
      return total + data.byteLength;
    }, 0),
    integrity: "verified",
  };
}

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
  if (!/^Bearer [^\s]+$/i.test(authorization)) return reply(401, { error: "unauthorized" });
  const url = Deno.env.get("SUPABASE_URL");
  const anon = Deno.env.get("SUPABASE_ANON_KEY");
  const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !anon || !service) return reply(503, { error: "unavailable" });

  let stage = "authentication";
  try {
    const auth = await fetch(url + "/auth/v1/user", {
      headers: { apikey: anon, authorization },
    });
    if (!auth.ok) return reply(401, { error: "unauthorized" });
    const user = await auth.json();
    const adminRole = await currentAdminRole(url, anon, authorization);
    if (!adminRole) return reply(403, { error: "forbidden" });

    stage = "upload_form";
    const form = await request.formData();
    const file = form.get("file");
    const passwordValue = form.get("password");
    const password = typeof passwordValue === "string" ? passwordValue : "";
    const mode = form.get("mode");
    const rawDisplayName = form.get("display_name");
    const displayName = typeof rawDisplayName === "string" ? rawDisplayName.trim() : "";

    // Re-read an already staged object through the private service-role path.
    // The caller must still be an authenticated admin; the password is never persisted.
    if (mode === "inspect-staged") {
      stage = "staging_read";
      const rawPackageID = form.get("package_id");
      const requestedPackageID = typeof rawPackageID === "string" ? decodeUUID(rawPackageID) : null;
      if (!requestedPackageID) return reply(400, { error: "invalid_package_id" });
      if (passwordValue !== null && typeof passwordValue !== "string") {
        return reply(400, { error: "invalid_password" });
      }
      // Staging objects are namespaced by the uploading admin. Resolve by
      // package ID instead of assuming the inspecting admin uploaded the file.
      const listing = await fetch(url + "/storage/v1/object/list/firesix-patch-staging", {
        method: "POST",
        headers: {
          apikey: service,
          authorization: "Bearer " + service,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          prefix: requestedPackageID + "/",
          limit: 100,
          offset: 0,
          sortBy: { column: "name", order: "asc" },
        }),
      });
      if (!listing.ok) return reply(503, { error: "staging_lookup_failed" });
      const listedObjects = await listing.json().catch(() => null);
      if (!Array.isArray(listedObjects) || listedObjects.length >= 100) {
        return reply(409, { error: "staged_package_lookup_ambiguous" });
      }
      // Uploads are stored under the authenticated uploader's UUID, not
      // the original client filename. Accept only that exact safe basename.
      const stagedNames = listedObjects
        .filter((entry: unknown) => isRecord(entry) &&
          typeof entry.name === "string" &&
          /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\\.(?:3105|3106)$/i.test(entry.name))
        .map((entry: Record<string, unknown>) => entry.name as string);
      if (stagedNames.length === 0) {
        return reply(404, { error: "staged_package_not_found" });
      }
      if (stagedNames.length !== 1) {
        return reply(409, { error: "staged_package_lookup_ambiguous" });
      }
      const actualPath = requestedPackageID + "/" + stagedNames[0];
      const stored = await fetch(url + "/storage/v1/object/firesix-patch-staging/" + actualPath, {
        headers: { apikey: service, authorization: "Bearer " + service },
      });
      if (!stored.ok) return reply(404, { error: "staged_package_not_found" });
      const stagedBytes = new Uint8Array(await stored.arrayBuffer());
      if (stagedBytes.length < 40 || stagedBytes.length > 25 * 1024 * 1024) {
        return reply(400, { error: "invalid_package_size" });
      }
      let stagedEnvelope: ReturnType<typeof decodePatchEnvelope>;
      try {
        stagedEnvelope = decodePatchEnvelope(stagedBytes);
      } catch {
        return reply(400, { error: "invalid_package_format" });
      }
      if (decodeUUID(stagedEnvelope.packageID) !== requestedPackageID) {
        return reply(409, { error: "staged_package_identity_mismatch" });
      }
      try {
        const unlocked = await unlockContentKey(stagedEnvelope, password);
        return reply(200, {
          inspected: true,
          package_id: requestedPackageID,
          staging_path: actualPath,
          file_size: stagedBytes.byteLength,
          schema_version: stagedEnvelope.schemaVersion,
          password_protected: stagedEnvelope.isPasswordProtected,
          key_fingerprint_verified: true,
          payload_integrity: "verified",
          content_sha256: toHex(await sha256(stagedBytes)),
          ...unlocked.report,
        });
      } catch (error) {
        const reason = error instanceof Error ? error.message : "invalid_package";
        const safeReasons = new Set(["password_required", "password_too_long", "key_fingerprint_mismatch",
          "invalid_package_id", "invalid_project_payload", "invalid_project_author",
          "invalid_project_contents", "invalid_bundle_identifier", "invalid_project_directory",
          "directory_bundle_mismatch", "duplicate_directory_target", "invalid_project_rule",
          "rule_bundle_mismatch", "duplicate_rule_target", "replacement_digest_mismatch",
          "unsupported_system_app_group"]);
        return reply(400, { error: safeReasons.has(reason) ? reason : "package_password_or_integrity_invalid" });
      }
    }
    if (rawDisplayName !== null && typeof rawDisplayName !== "string") {
      return reply(400, { error: "invalid_display_name" });
    }
    if (displayName && (displayName.length > 64 ||
        Array.from(displayName).some(character => {
          const code = character.charCodeAt(0);
          return code < 32 || (code >= 127 && code <= 159);
        }) ||
        displayName.includes("/") || displayName.includes(String.fromCharCode(92)))) {
      return reply(400, { error: "invalid_display_name" });
    }
    if (displayName && adminRole !== "superadmin") return reply(403, { error: "forbidden" });
    if (!(file instanceof File) || (passwordValue !== null && typeof passwordValue !== "string") ||
        !/\.(?:3105|3106)$/i.test(file.name)) {
      return reply(400, { error: "invalid_upload" });
    }
    if (file.size < 40) return reply(400, { error: "invalid_package_size" });
    if (file.size > 25 * 1024 * 1024) return reply(413, { error: "invalid_package_size" });
    stage = "package_decode";
    const bytes = new Uint8Array(await file.arrayBuffer());
    let envelope: ReturnType<typeof decodePatchEnvelope>;
    try {
      envelope = decodePatchEnvelope(bytes);
    } catch {
      return reply(400, { error: "invalid_package_format" });
    }
    const packageID = decodeUUID(envelope.packageID);
    if (!packageID) return reply(400, { error: "invalid_package_id" });
    const stagingPath = `${packageID}/${user.id}${file.name.toLowerCase().endsWith(".3106") ? ".3106" : ".3105"}`;

    let unlocked: { contentKey: Uint8Array; report: Record<string, unknown> };
    try {
      unlocked = await unlockContentKey(envelope, password);
    } catch (error) {
      const reason = error instanceof Error ? error.message : "invalid_package";
      const safeReasons = new Set(["password_required", "password_too_long", "key_fingerprint_mismatch",
        "invalid_package_id", "unexpected_password_or_missing_key", "invalid_project_payload",
        "invalid_project_author", "invalid_project_contents", "invalid_bundle_identifier",
        "invalid_project_directory", "directory_bundle_mismatch", "duplicate_directory_target",
        "invalid_project_rule", "rule_bundle_mismatch", "duplicate_rule_target", "replacement_digest_mismatch",
        "unsupported_system_app_group"]);
      return reply(400, { error: safeReasons.has(reason) ? reason : "package_password_or_integrity_invalid" });
    }
    if (mode === "analyze") {
      stage = "staging_upload";
      const storageHeaders = {
        apikey: service,
        authorization: "Bearer " + service,
        "Content-Type": "application/octet-stream",
        "x-upsert": "true",
      };
      const stored = await fetch(url + "/storage/v1/object/firesix-patch-staging/" + stagingPath, {
        method: "POST",
        headers: storageHeaders,
        body: toArrayBuffer(bytes),
      });
      if (!stored.ok) return reply(503, { error: "staging_storage_failed" });
      const signed = await fetch(url + "/storage/v1/object/sign/firesix-patch-staging/" + stagingPath, {
        method: "POST",
        headers: { apikey: service, authorization: "Bearer " + service, "Content-Type": "application/json" },
        body: JSON.stringify({ expiresIn: 86400 }),
      });
      if (!signed.ok) return reply(503, { error: "staging_link_failed" });
      const signedBody = await signed.json().catch(() => null);
      if (typeof signedBody?.signedURL !== "string" || !signedBody.signedURL) {
        return reply(503, { error: "staging_link_failed" });
      }
      const stagingDownloadURL = signedBody.signedURL.startsWith("http")
        ? signedBody.signedURL
        : url + (signedBody.signedURL.startsWith("/") ? signedBody.signedURL : "/" + signedBody.signedURL);
      return reply(200, {
        analyzed: true,
        package_id: packageID,
        filename: file.name,
        file_size: file.size,
        schema_version: envelope.schemaVersion,
        password_protected: envelope.isPasswordProtected,
        key_fingerprint_verified: true,
        payload_integrity: "verified",
        staging_download_url: stagingDownloadURL,
        staging_expires_at: new Date(Date.now() + 86400 * 1000).toISOString(),
        content_sha256: toHex(await sha256(bytes)),
        ...unlocked.report,
      });
    }
    if (mode !== "publish") return reply(400, { error: "invalid_mode" });
    stage = "database_registration";
    const contentKey = unlocked.contentKey;
    const contentHash = await sha256(bytes);
    const contentHashHex = toHex(contentHash);
    const row = {
      package_id: packageID,
      filename: file.name,
      ...(displayName ? { display_name: displayName } : {}),
      schema_version: envelope.schemaVersion,
      key_fingerprint: toHex(envelope.keyFingerprint),
      package_data_base64: toBase64(bytes),
      content_key_base64: toBase64(contentKey),
      content_sha256: contentHashHex,
      file_size: bytes.byteLength,
      is_active: true,
      uploaded_by: user.id,
    };
    const query = new URLSearchParams({
      on_conflict: "package_id",
      select: "package_id,filename,display_name,revision,content_sha256,file_size,updated_at",
    });
    const result = await fetch(url + "/rest/v1/licensed_patch_packages?" + query.toString(), {
      method: "POST",
      headers: {
        apikey: service,
        authorization: "Bearer " + service,
        "Content-Type": "application/json",
        Prefer: "resolution=merge-duplicates,return=representation",
      },
      body: JSON.stringify(row),
    });
    if (!result.ok) {
      let diagnosticCode = "database_rejected_request";
      try {
        const databaseError = await result.json();
        if (databaseError?.code === "23514" &&
            typeof databaseError.message === "string" &&
            /licensed_patch_packages_schema_version_check/i.test(databaseError.message)) {
          return reply(409, { error: "schema_version_not_supported" });
        }
        if (typeof databaseError?.code === "string" && /^[A-Z0-9]{2,10}$/.test(databaseError.code)) {
          diagnosticCode = databaseError.code;
        }
      } catch {
        // Do not expose raw database response content.
      }
      return reply(503, { error: "registration_failed", diagnostic_code: diagnosticCode });
    }
    const rows = await result.json();
    const saved = Array.isArray(rows) ? rows[0] : null;
    if (!saved || saved.package_id?.toLowerCase() !== packageID.toLowerCase()) {
      return reply(503, { error: "registration_confirmation_failed" });
    }
    await fetch(url + "/storage/v1/object/firesix-patch-staging/" + stagingPath, {
      method: "DELETE",
      headers: { apikey: service, authorization: "Bearer " + service },
    });
    return reply(200, {
      package_id: packageID,
      filename: file.name,
      display_name: (saved.display_name ?? displayName) || null,
      registered: true,
      updated: Number(saved.revision) > 1,
      revision: saved.revision,
      content_sha256: saved.content_sha256,
      file_size: saved.file_size,
      updated_at: saved.updated_at,
    });
  } catch {
    // Diagnostic stage is safe to expose; exception text may contain sensitive request data.
    return reply(stage === "package_decode" || stage === "upload_form" ? 400 : 500, {
      error: stage === "package_decode" ? "invalid_package_format" : "processing_failed",
      diagnostic_code: stage,
    });
  }
});
