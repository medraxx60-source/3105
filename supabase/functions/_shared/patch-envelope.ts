export type PatchEnvelope = {
  schemaVersion: number;
  packageID: string;
  isPasswordProtected: boolean;
  keyAADVersion?: number;
  kdfSalt?: Uint8Array;
  kdfIterations?: number;
  wrappedContentKey?: Uint8Array;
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
  if (!offsetSize || !refSize || objectCount < 1 || objectCount > 100000 ||
      offsetTable >= trailer || topObject >= objectCount) throw new Error("invalid_plist_table");
  const offsets: number[] = [];
  for (let i = 0; i < objectCount; i++) {
    offsets.push(readInteger(bytes, offsetTable + i * offsetSize, offsetSize));
  }
  const cache = new Map<number, unknown>();
  const parseObject = (index: number): unknown => {
    if (cache.has(index)) return cache.get(index);
    if (index < 0 || index >= offsets.length) throw new Error("invalid_object_ref");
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
      value = readInteger(bytes, pos, 1 << info);
    } else if (kind === 3 && info === 3) {
      if (pos + 8 > offsetTable) throw new Error("invalid_date");
      const seconds = new DataView(bytes.buffer, bytes.byteOffset + pos, 8).getFloat64(0, false);
      if (!Number.isFinite(seconds)) throw new Error("invalid_date");
      value = new Date(Date.UTC(2001, 0, 1) + seconds * 1000);
    } else if (kind === 4) {
      const [count, start] = readLength(bytes, info, pos);
      if (start + count > offsetTable) throw new Error("invalid_data");
      value = bytes.slice(start, start + count);
    } else if (kind === 5 || kind === 6) {
      const [count, start] = readLength(bytes, info, pos);
      value = decodeText(bytes, start, count, kind === 6);
    } else if (kind === 10 || kind === 13) {
      const [count, start] = readLength(bytes, info, pos);
      if (count > 100000) throw new Error("container_too_large");
      if (kind === 10) {
        const items = [];
        for (let i = 0; i < count; i++) items.push(parseObject(readInteger(bytes, start + i * refSize, refSize)));
        value = items;
      } else {
        const result: Record<string, unknown> = {};
        const valuesStart = start + count * refSize;
        for (let i = 0; i < count; i++) {
          const key = parseObject(readInteger(bytes, start + i * refSize, refSize));
          if (typeof key !== "string") throw new Error("invalid_dictionary_key");
          result[key] = parseObject(readInteger(bytes, valuesStart + i * refSize, refSize));
        }
        value = result;
      }
    } else {
      throw new Error("unsupported_plist_type");
    }
    cache.set(index, value);
    return value;
  };
  const root = parseObject(topObject);
  if (!root || typeof root !== "object" || Array.isArray(root) || root instanceof Uint8Array) {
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
  return {
    schemaVersion: needNumber("schemaVersion"),
    packageID: needString("packageID"),
    isPasswordProtected: protectedFlag,
    keyAADVersion: typeof p.keyAADVersion === "number" ? p.keyAADVersion : undefined,
    kdfSalt: p.kdfSalt instanceof Uint8Array ? p.kdfSalt : undefined,
    kdfIterations: typeof p.kdfIterations === "number" ? p.kdfIterations : undefined,
    wrappedContentKey: p.wrappedContentKey instanceof Uint8Array ? p.wrappedContentKey : undefined,
    keyFingerprint: needBytes("keyFingerprint"),
    encryptedPayload: needBytes("encryptedPayload"),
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
