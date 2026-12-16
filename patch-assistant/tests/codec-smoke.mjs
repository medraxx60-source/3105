import assert from "node:assert/strict";
import { webcrypto } from "node:crypto";
import { create3105Package, makeTestProject } from "../../admin/patch-builder-codec.mjs";

const encoder = new TextEncoder();
const magic = new Uint8Array([0x33,0x31,0x30,0x35,0x50,0x41,0x54,0x43,0x48,0x00]);
const bytes = (xml, key, tag = "data") => {
  const escaped = key.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const match = xml.match(new RegExp("<key>" + escaped + "</key><" + tag + ">([\\s\\S]*?)</" + tag + ">"));
  assert.ok(match, "missing plist field: " + key);
  return tag === "data" ? new Uint8Array(Buffer.from(match[1], "base64")) : match[1];
};
const text = (xml, key) => {
  const escaped = key.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const m = xml.match(new RegExp("<key>" + escaped + "</key><string>([\\s\\S]*?)</string>"));
  assert.ok(m, "missing plist string: " + key);
  return m[1];
};
async function openGcm(sealed, key, aad) {
  const cryptoKey = await webcrypto.subtle.importKey("raw", key, { name: "AES-GCM" }, false, ["decrypt"]);
  return new Uint8Array(await webcrypto.subtle.decrypt({
    name: "AES-GCM", iv: sealed.slice(0, 12), additionalData: aad, tagLength: 128
  }, cryptoKey, sealed.slice(12)));
}
async function verifyPackage(packageBytes, password = null) {
  assert.deepEqual(packageBytes.slice(0, magic.length), magic);
  const envelopeXml = new TextDecoder().decode(packageBytes.slice(magic.length));
  assert.match(envelopeXml, /<key>schemaVersion<\/key><integer>3<\/integer>/);
  const packageID = text(envelopeXml, "packageID");
  const protectedFlag = envelopeXml.includes("<key>isPasswordProtected</key><true/>");
  let contentKey;
  if (protectedFlag) {
    assert.equal(typeof password, "string");
    const salt = bytes(envelopeXml, "kdfSalt");
    const iterationsMatch = envelopeXml.match(/<key>kdfIterations<\/key><integer>(\d+)<\/integer>/);
    assert.ok(iterationsMatch);
    const material = await webcrypto.subtle.importKey("raw", encoder.encode(password), "PBKDF2", false, ["deriveBits"]);
    const wrappingKey = new Uint8Array(await webcrypto.subtle.deriveBits({
      name: "PBKDF2", hash: "SHA-256", salt, iterations: Number(iterationsMatch[1])
    }, material, 256));
    contentKey = await openGcm(bytes(envelopeXml, "wrappedContentKey"), wrappingKey,
      encoder.encode("3105PATCH/v3/key/" + packageID));
  } else {
    contentKey = bytes(envelopeXml, "publicContentKey");
  }
  assert.deepEqual(new Uint8Array(await webcrypto.subtle.digest("SHA-256", contentKey)), bytes(envelopeXml, "keyFingerprint"));
  const payload = await openGcm(bytes(envelopeXml, "encryptedPayload"), contentKey,
    encoder.encode("3105PATCH/v3/payload/" + packageID));
  const payloadXml = new TextDecoder().decode(payload);
  assert.match(payloadXml, /<key>project<\/key><dict>/);
  assert.match(payloadXml, /patch-builder-smoke-test\.txt/);
  assert.match(payloadXml, /<key>replacementDigests<\/key><dict>/);
  return { envelopeXml, payloadXml, protectedFlag };
}

const plain = await create3105Package(makeTestProject());
const plainResult = await verifyPackage(plain);
assert.equal(plainResult.protectedFlag, false);

const multiBundleProject = makeTestProject();
multiBundleProject.bundleIdentifiers.push("com.example.game");
multiBundleProject.rules.push({
  id: "A3F9B8C1-7D2E-4A6B-9C0D-1E2F3A4B5C6D",
  bundleID: "com.example.game",
  relativePath: "Data/StreamingAssets/config.bytes",
  replacementFilename: "config.bytes",
  replacementData: encoder.encode("second app container")
});
const multiBundleBytes = await create3105Package(multiBundleProject);
const multiBundleResult = await verifyPackage(multiBundleBytes);
assert.match(multiBundleResult.payloadXml, /com\.example\.game/);
assert.match(multiBundleResult.payloadXml, /Data\/StreamingAssets\/config\.bytes/);

const invalidPathProject = makeTestProject();
invalidPathProject.rules[0].relativePath = "../outside.bin";
await assert.rejects(() => create3105Package(invalidPathProject), /Caminho relativo inseguro/);
const invalidUUIDProject = makeTestProject();
invalidUUIDProject.rules[0].id = "not-a-uuid";
await assert.rejects(() => create3105Package(invalidUUIDProject), /UUID válido/);

const multiBundleProject = makeTestProject();
multiBundleProject.bundleIdentifiers.push("com.example.game");
multiBundleProject.rules.push({
  id: "A3F9B8C1-7D2E-4A6B-9C0D-1E2F3A4B5C6D",
  bundleID: "com.example.game",
  relativePath: "Data/StreamingAssets/config.bytes",
  replacementFilename: "config.bytes",
  replacementData: encoder.encode("second app container")
});
const multiBundleBytes = await create3105Package(multiBundleProject);
const multiBundleResult = await verifyPackage(multiBundleBytes);
assert.match(multiBundleResult.payloadXml, /com\.example\.game/);
assert.match(multiBundleResult.payloadXml, /Data\/StreamingAssets\/config\.bytes/);

const invalidPathProject = makeTestProject();
invalidPathProject.rules[0].relativePath = "../outside.bin";
await assert.rejects(() => create3105Package(invalidPathProject), /Caminho relativo inseguro/);
const invalidUUIDProject = makeTestProject();
invalidUUIDProject.rules[0].id = "not-a-uuid";
await assert.rejects(() => create3105Package(invalidUUIDProject), /UUID válido/);

const protectedPackage = await create3105Package(makeTestProject(), {
  password: "firesix-test-only", kdfIterations: 100000
});
const protectedResult = await verifyPackage(protectedPackage, "firesix-test-only");
assert.equal(protectedResult.protectedFlag, true);
await assert.rejects(() => verifyPackage(protectedPackage, "wrong-password"));

const protectedXml = new TextDecoder().decode(protectedPackage.slice(magic.length));
const encryptedMarker = "<key>encryptedPayload</key><data>";
const encryptedStart = protectedXml.indexOf(encryptedMarker) + encryptedMarker.length;
assert.ok(encryptedStart >= encryptedMarker.length);
const changedBase64 = protectedXml[encryptedStart] === "A" ? "B" : "A";
const corruptedBody = encoder.encode(protectedXml.slice(0, encryptedStart) + changedBase64 + protectedXml.slice(encryptedStart + 1));
const corrupted = new Uint8Array(magic.length + corruptedBody.length);
corrupted.set(magic);
corrupted.set(corruptedBody, magic.length);
await assert.rejects(() => verifyPackage(corrupted, "firesix-test-only"));

console.log("3105 cross-runtime crypto tests passed: public, password-protected, wrong-password and tamper cases.");
