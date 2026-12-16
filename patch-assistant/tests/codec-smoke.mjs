import assert from "node:assert/strict";
import { create3105Package, makeTestProject } from "../../admin/patch-builder-codec.mjs";

const magic = new Uint8Array([0x33,0x31,0x30,0x35,0x50,0x41,0x54,0x43,0x48,0x00]);
const plain = await create3105Package(makeTestProject());
assert.deepEqual(plain.slice(0, magic.length), magic, "plain package magic");
const plainXml = new TextDecoder().decode(plain.slice(magic.length));
assert.ok(plainXml.includes("<key>schemaVersion</key><integer>3</integer>"));
assert.ok(plainXml.includes("<key>isPasswordProtected</key><false/>"));
assert.ok(plainXml.includes("<key>publicContentKey</key><data>"));
assert.ok(!plainXml.includes("FireSiX Patch Builder cross-runtime codec test"));

const protectedPackage = await create3105Package(makeTestProject(), { password: "firesix-test-only", kdfIterations: 100000 });
const protectedXml = new TextDecoder().decode(protectedPackage.slice(magic.length));
assert.ok(protectedXml.includes("<key>isPasswordProtected</key><true/>"));
assert.ok(protectedXml.includes("<key>wrappedContentKey</key><data>"));
assert.ok(protectedXml.includes("<key>kdfIterations</key><integer>100000</integer>"));

console.log("3105 codec smoke tests passed (public and password-protected envelopes).");
