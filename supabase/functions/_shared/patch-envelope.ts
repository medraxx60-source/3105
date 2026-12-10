export type PatchEnvelope = {
  schemaVersion: number;
  packageID: string;
  isPasswordProtected: boolean;
  keyAADVersion?: number;
  kdfSalt?: Uint8Array;
  kdfIterations?: number;
  wrappedContentKey?: Uint8Array;
  publicContentKey?: Uint8Array;
  keyFingerprint: Uint8Array;
  encryptedPayload: Uint8Array;
};

function readInteger(bytes: Uint8Array, offset: number, length: number): number {
  if (length < 1 || length > 8 || offset < 0 || offset + length > bytes.length) {
    throw new Error("invalid_integer");
  }
  let value = 0;
  for (let i = 0; i < length; i++) value = value * 256 + bytes[offset + i];
  if (!Number.isSafeInteger(value)) throw new Error("integer_too_large");
  return value;
}

function readLength(bytes: Uint8Array, info: number, offset: number): [number, number] {
  if (info < 15) return [info, offset];
  const marker = bytes[offset];
  if (marker === undefined || (marker >> 4) !== 1) throw new Error("invalid_length");
  const size = 1 << (marker & 15);
  const value = readInteger(bytes, offset + 1, size);
  return [value, offset + 1 + size];
}

function decodeText(bytes: Uint8Array, start: number, count: number, utf16: boolean): string {
  const byteCount = utf16 ? count * 2 : count;
  if (start < 0 || start + byteCount > bytes.length) throw new Error("invalid_string");
  if (!utf16) return new TextDecoder("ascii").decode(bytes.subarray(start, start + byteCount));
  let result = "";
  for (let i = 0; i < count; i++) result += String.fromCharCode(readInteger(bytes, start + i * 2, 2));
  return result;
}

export function parseBinaryPlist(bytes: Uint8Array): Record<string, unknown> {
  if (bytes.length < 40 || new TextDecoder().decode(bytes.subarray(0, 8)) !== "bplist00") {
    throw new Error("invalid_plist");
  }
  const trailer = bytes.length - 32;
  const offsetSize = bytes[trailer + 6];
  const refSize = bytes[trailer + 7];
  const objectCount = readInteger(bytes, trailer + 8, 8);
  const topObject = readInteger(bytes, trailer + 16, 8);
  const offsetTable = readInteger(bytes, trailer + 24, 8);
  if (offsetSize < 1 || offsetSize > 8 || refSize < 1 || refSize > 8 ||
      objectCount < 1 || objectCount > 100000 || topObject >= objectCount ||
      offsetTable < 8 || offsetTable > trailer ||
      objectCount > Math.floor((trailer - offsetTable) / offsetSize) ||
      offsetTable + objectCount * offsetSize !== trailer) {
    throw new Error("invalid_plist_table");
  }
  const offsets: number[] = [];
  for (let i = 0; i < objectCount; i++) {
    const offset = readInteger(bytes, offsetTable + i * offsetSize, offsetSize);
    if (offset < 8 || offset >= offsetTable) throw new Error("invalid_object_offset");
    offsets.push(offset);
  }
  const cache = new Map<number, unknown>();
  const active = new Set<number>();
  const parseObject = (index: number, depth = 0): unknown => {
    if (!Number.isInteger(index) || index < 0 || index >= offsets.length) throw new Error("invalid_object_ref");
    if (cache.has(index)) return cache.get(index);
    if (active.has(index) || depth > 128) throw new Error("cyclic_or_deep_plist");
    active.add(index);
    try {
      let pos = offsets[index];
      const marker = bytes[pos++];
      if (marker === undefined || pos > offsetTable) throw new Error("invalid_object");
      const kind = marker >> 4;
      const info = marker & 15;
      let value: unknown;
      if (kind === 0) {
        if (info === 8) value = false;
        else if (info === 9) value = true;
        else if (info === 0) value = null;
        else throw new Error("unsupported_simple");
      } else if (kind === 1) {
        const length = 1 << info;
        if (length > 6 || pos + length > offsetTable) throw new Error("integer_too_large");
        value = readInteger(bytes, pos, length);
      } else if (kind === 3 && info === 3) {
        if (pos + 8 > offsetTable) throw new Error("invalid_date");
        const seconds = new DataView(bytes.buffer, bytes.byteOffset + pos, 8).getFloat64(0, false);
        const millis = Date.UTC(2001, 0, 1) + seconds * 1000;
        if (!Number.isFinite(seconds) || !Number.isFinite(millis)) throw new Error("invalid_date");
        value = new Date(millis);
      } else if (kind === 4) {
        const [count, dataStart] = readLength(bytes, info, pos);
        if (!Number.isSafeInteger(count) || dataStart > offsetTable || count > offsetTable - dataStart) throw new Error("invalid_data");
        value = bytes.slice(dataStart, dataStart + count);
      } else if (kind === 5 || kind === 6) {
        const [count, dataStart] = readLength(bytes, info, pos);
        const byteCount = kind === 6 ? count * 2 : count;
        if (!Number.isSafeInteger(byteCount) || dataStart > offsetTable || byteCount > offsetTable - dataStart) throw new Error("invalid_string");
        if (kind === 5) {
          const raw = bytes.subarray(dataStart, dataStart + count);
          if (raw.some(byte => byte > 0x7f)) throw new Error("invalid_ascii");
          value = new TextDecoder("ascii", { fatal: true }).decode(raw);
        } else {
          value = new TextDecoder("utf-16be", { fatal: true }).decode(bytes.subarray(dataStart, dataStart + byteCount));
        }
      } else if (kind === 10 || kind === 13) {
        const [count, refsStart] = readLength(bytes, info, pos);
        if (!Number.isSafeInteger(count) || count > 100000 || refsStart > offsetTable) throw new Error("container_too_large");
        const refsCount = kind === 13 ? count * 2 : count;
        if (!Number.isSafeInteger(refsCount) || refsCount > Math.floor((offsetTable - refsStart) / refSize)) throw new Error("invalid_container_refs");
        const readRef = (at: number) => {
          const ref = readInteger(bytes, at, refSize);
          if (ref >= objectCount) throw new Error("invalid_object_ref");
          return ref;
        };
        if (kind === 10) {
          const items: unknown[] = [];
          for (let i = 0; i < count; i++) items.push(parseObject(readRef(refsStart + i * refSize), depth + 1));
          value = items;
        } else {
          const result: Record<string, unknown> = Object.create(null);
          const valuesStart = refsStart + count * refSize;
          for (let i = 0; i < count; i++) {
            const key = parseObject(readRef(refsStart + i * refSize), depth + 1);
            if (typeof key !== "string" || Object.prototype.hasOwnProperty.call(result, key)) throw new Error("invalid_dictionary_key");
            result[key] = parseObject(readRef(valuesStart + i * refSize), depth + 1);
          }
          value = result;
        }
      } else {
        throw new Error("unsupported_plist_type");
      }
      cache.set(index, value);
      return value;
    } finally {
      active.delete(index);
    }
  };
  const root = parseObject(topObject);
  if (!root || typeof root !== "object" || Array.isArray(root) || root instanceof Uint8Array || root instanceof Date) {
    throw new Error("invalid_plist_root");
  }
  return root as Record<string, unknown>;
}

export function decodePatchEnvelope(file: Uint8Array): PatchEnvelope {
  const magic = new TextEncoder().encode("3105PATCH\u0000");
  if (file.length <= magic.length || magic.some((byte, index) => file[index] !== byte)) {
    throw new Error("invalid_package_magic");
  }
  const p = parseBinaryPlist(file.subarray(magic.length));
  const needNumber = (key: string): number => {
    const value = p[key];
    if (typeof value !== "number" || !Number.isSafeInteger(value)) throw new Error("invalid_" + key);
    return value;
  };
  const needString = (key: string): string => {
    const value = p[key];
    if (typeof value !== "string") throw new Error("invalid_" + key);
    return value;
  };
  const needBytes = (key: string): Uint8Array => {
    const value = p[key];
    if (!(value instanceof Uint8Array)) throw new Error("invalid_" + key);
    return value;
  };
  const protectedFlag = p.isPasswordProtected;
  if (typeof protectedFlag !== "boolean") throw new Error("invalid_protection_flag");
  const schemaVersion = needNumber("schemaVersion");
  const keyAADVersion = p.keyAADVersion == null ? undefined : needNumber("keyAADVersion");
  const kdfSalt = p.kdfSalt == null ? undefined : needBytes("kdfSalt");
  const kdfIterations = p.kdfIterations == null ? undefined : needNumber("kdfIterations");
  const wrappedContentKey = p.wrappedContentKey == null ? undefined : needBytes("wrappedContentKey");
  const publicContentKey = p.publicContentKey == null ? undefined : needBytes("publicContentKey");
  const keyFingerprint = needBytes("keyFingerprint");
  const encryptedPayload = needBytes("encryptedPayload");
  if (schemaVersion < 1 || schemaVersion > 3 || keyFingerprint.length !== 32 || encryptedPayload.length < 28) {
    throw new Error("invalid_envelope");
  }
  if (protectedFlag) {
    if (publicContentKey !== undefined || (keyAADVersion ?? schemaVersion) < 1 ||
        (keyAADVersion ?? schemaVersion) > 3 || kdfSalt?.length !== 16 ||
        !kdfIterations || kdfIterations < 100000 || kdfIterations > 1000000 ||
        !wrappedContentKey || wrappedContentKey.length < 28) throw new Error("invalid_protected_envelope");
  } else if (kdfSalt !== undefined || kdfIterations !== undefined ||
      wrappedContentKey !== undefined || publicContentKey?.length !== 32) {
    throw new Error("invalid_public_envelope");
  }
  return {
    schemaVersion,
    packageID: needString("packageID"),
    isPasswordProtected: protectedFlag,
    keyAADVersion,
    kdfSalt,
    kdfIterations,
    wrappedContentKey,
    publicContentKey,
    keyFingerprint,
    encryptedPayload,
  };
}

export function toBase64(bytes: Uint8Array): string {
  let binary = "";
  for (let offset = 0; offset < bytes.length; offset += 0x8000) {
    binary += String.fromCharCode(...bytes.subarray(offset, Math.min(offset + 0x8000, bytes.length)));
  }
  return btoa(binary);
}

export function fromBase64(value: string): Uint8Array {
  const binary = atob(value);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
  return bytes;
}

export function toHex(bytes: Uint8Array): string {
  return Array.from(bytes, byte => byte.toString(16).padStart(2, "0")).join("");
}
