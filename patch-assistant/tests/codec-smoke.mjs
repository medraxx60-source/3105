import assert from "node:assert/strict";
import { webcrypto } from "node:crypto";
import { create3105Package, makeTestProject } from "../../admin/patch-builder-codec.mjs";

if (!globalThis.crypto) globalThis.crypto = webcrypto;
const encoder = new TextEncoder();
const magic = encoder.encode("3105PATCH\0");

function readUInt(bytes, offset, length) {
  assert.ok(length >= 1 && length <= 8 && offset >= 0 && offset + length <= bytes.length);
  let value = 0;
  for (let i = 0; i < length; i++) value = value * 256 + bytes[offset + i];
  assert.ok(Number.isSafeInteger(value));
  return value;
}
function readLength(bytes, info, offset) {
  if (info < 15) return [info, offset];
  const marker = bytes[offset];
  assert.equal(marker >> 4, 1);
  const size = 1 << (marker & 15);
  return [readUInt(bytes, offset + 1, size), offset + 1 + size];
}
function parseBinaryPlist(bytes) {
  assert.equal(new TextDecoder().decode(bytes.subarray(0, 8)), "bplist00");
  const trailer = bytes.length - 32;
  const offsetSize = bytes[trailer + 6], refSize = bytes[trailer + 7];
  const objectCount = readUInt(bytes, trailer + 8, 8);
  const topObject = readUInt(bytes, trailer + 16, 8);
  const offsetTable = readUInt(bytes, trailer + 24, 8);
  assert.ok(objectCount > 0 && objectCount < 100000 && topObject < objectCount);
  const offsets = Array.from({ length: objectCount }, (_, i) => readUInt(bytes, offsetTable + i * offsetSize, offsetSize));
  const cache = new Map(), active = new Set();
  function parse(index, depth = 0) {
    assert.ok(index >= 0 && index < offsets.length && depth <= 128 && !active.has(index));
    if (cache.has(index)) return cache.get(index);
    active.add(index);
    try {
      let pos = offsets[index], marker = bytes[pos++], kind = marker >> 4, info = marker & 15, value;
      if (kind === 0) value = info === 8 ? false : info === 9 ? true : null;
      else if (kind === 1) value = readUInt(bytes, pos, 1 << info);
      else if (kind === 3 && info === 3) {
        const seconds = new DataView(bytes.buffer, bytes.byteOffset + pos, 8).getFloat64(0, false);
        value = new Date(Date.UTC(2001, 0, 1) + seconds * 1000);
      } else if (kind === 4) {
        const [count, start] = readLength(bytes, info, pos);
        value = bytes.slice(start, start + count);
      } else if (kind === 5 || kind === 6) {
        const [count, start] = readLength(bytes, info, pos);
        if (kind === 5) value = new TextDecoder("ascii", { fatal: true }).decode(bytes.subarray(start, start + count));
        else {
          let s = "";
          for (let i = 0; i < count; i++) s += String.fromCharCode(readUInt(bytes, start + i * 2, 2));
          value = s;
        }
      } else if (kind === 10 || kind === 13) {
        const [count, start] = readLength(bytes, info, pos);
        const getRef = at => readUInt(bytes, at, refSize);
        if (kind === 10) value = Array.from({ length: count }, (_, i) => parse(getRef(start + i * refSize), depth + 1));
        else {
          value = Object.create(null);
          const valuesStart = start + count * refSize;
          for (let i = 0; i < count; i++) {
            const key = parse(getRef(start + i * refSize), depth + 1);
            assert.equal(typeof key, "string");
            assert.equal(Object.hasOwn(value, key), false);
            value[key] = parse(getRef(valuesStart + i * refSize), depth + 1);
          }
        }
      } else throw new Error("Unsupported binary plist object " + kind);
      cache.set(index, value);
      return value;
    } finally { active.delete(index); }
  }
  return parse(topObject);
}
async function openGcm(sealed, key, aad) {
  const cryptoKey = await webcrypto.subtle.importKey("raw", key, { name: "AES-GCM" }, false, ["decrypt"]);
  return new Uint8Array(await webcrypto.subtle.decrypt({
    name: "AES-GCM", iv: sealed.slice(0, 12), additionalData: aad, tagLength: 128
  }, cryptoKey, sealed.slice(12)));
}
async function verifyPackage(packageBytes, password = null) {
  assert.deepEqual(packageBytes.slice(0, magic.length), magic);
  const envelope = parseBinaryPlist(packageBytes.slice(magic.length));
  assert.equal(envelope.schemaVersion, 3);
  assert.equal(envelope.isPasswordProtected, typeof password === "string");
  let contentKey;
  if (envelope.isPasswordProtected) {
    const material = await webcrypto.subtle.importKey("raw", encoder.encode(password), "PBKDF2", false, ["deriveBits"]);
    const wrappingKey = new Uint8Array(await webcrypto.subtle.deriveBits({
      name: "PBKDF2", hash: "SHA-256", salt: envelope.kdfSalt, iterations: envelope.kdfIterations
    }, material, 256));
    contentKey = await openGcm(envelope.wrappedContentKey, wrappingKey,
      encoder.encode("3105PATCH/v3/key/" + envelope.packageID));
  } else contentKey = envelope.publicContentKey;
  assert.deepEqual(new Uint8Array(await webcrypto.subtle.digest("SHA-256", contentKey)), envelope.keyFingerprint);
  const payloadBytes = await openGcm(envelope.encryptedPayload, contentKey,
    encoder.encode("3105PATCH/v3/payload/" + envelope.packageID));
  const payload = parseBinaryPlist(payloadBytes);
  assert.equal(payload.project.id, envelope.packageID);
  assert.ok(payload.project.createdAt instanceof Date);
  assert.ok(payload.project.updatedAt instanceof Date);
  assert.equal(payload.replacementDigests && Object.keys(payload.replacementDigests).length, payload.project.rules.length);
  for (const rule of payload.project.rules) {
    const digest = new Uint8Array(await webcrypto.subtle.digest("SHA-256", rule.replacementData));
    assert.deepEqual(digest, payload.replacementDigests[rule.id]);
  }
  return { envelope, payload };
}

const plainBytes = await create3105Package(makeTestProject());
const plain = await verifyPackage(plainBytes);
assert.equal(plain.envelope.isPasswordProtected, false);
assert.equal(plain.payload.project.bundleIdentifiers[0], "com.firesix.patchtest");
assert.equal(plain.payload.project.rules[0].relativePath, "Assets/patch-builder-smoke-test.txt");

const multiBundleProject = makeTestProject();
multiBundleProject.bundleIdentifiers.push("com.example.game");
multiBundleProject.rules.push({
  id: "A3F9B8C1-7D2E-4A6B-9C0D-1E2F3A4B5C6D",
  bundleID: "com.example.game",
  relativePath: "Data/StreamingAssets/config.bytes",
  replacementFilename: "config.bytes",
  replacementData: encoder.encode("second app container")
});
const multiBundle = await verifyPackage(await create3105Package(multiBundleProject));
assert.equal(multiBundle.payload.project.rules.length, 2);
assert.ok(multiBundle.payload.project.bundleIdentifiers.includes("com.example.game"));

const invalidPathProject = makeTestProject();
invalidPathProject.rules[0].relativePath = "../outside.bin";
await assert.rejects(() => create3105Package(invalidPathProject), /Caminho relativo inseguro/);
const invalidUUIDProject = makeTestProject();
invalidUUIDProject.rules[0].id = "not-a-uuid";
await assert.rejects(() => create3105Package(invalidUUIDProject), /UUID válido/);

const protectedBytes = await create3105Package(makeTestProject(), {
  password: "firesix-test-only", kdfIterations: 100000
});
await verifyPackage(protectedBytes, "firesix-test-only");
await assert.rejects(() => verifyPackage(protectedBytes, "wrong-password"));

const tampered = protectedBytes.slice();
tampered[tampered.length - 1] ^= 1;
await assert.rejects(() => verifyPackage(tampered, "firesix-test-only"));

console.log("PASS: binary plist + AES-GCM codec tests (public, protected, wrong password, tamper, multi-Bundle-ID and path validation).");
