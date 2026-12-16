import assert from "node:assert/strict";
import { create3105Package, makeTestProject } from "../../admin/patch-builder-codec.mjs";

const magic = new TextEncoder().encode("3105PATCH\\0");
const plain = await create3105Package(makeTestProject());
assert.deepEqual(plain.slice(0, magic.length), magic, "plain package magic");
const plainXml = new TextDecoder().decode(plain.slice(magic.length));
assert.match(plainXml, /<key>schemaVersion<\\/key><integer>3<\\/integer>/);
assert.match(plainXml, /<key>isPasswordProtected<\\/key><false\\/>/);
assert.match(plainXml, /<key>publicContentKey<\\/key><data>/);
assert.doesNotMatch(plainXml, /FireSiX Patch Builder cross-runtime codec test/);

const protectedPackage = await create3105Package(makeTestProject(), { password: "firesix-test-only", kdfIterations: 100000 });
const protectedXml = new TextDecoder().decode(protectedPackage.slice(magic.length));
assert.match(protectedXml, /<key>isPasswordProtected<\\/key><true\\/>/);
assert.match(protectedXml, /<key>wrappedContentKey<\\/key><data>/);
assert.match(protectedXml, /<key>kdfIterations<\\/key><integer>100000<\\/integer>/);

console.log("3105 codec smoke tests passed (public and password-protected envelopes).");
