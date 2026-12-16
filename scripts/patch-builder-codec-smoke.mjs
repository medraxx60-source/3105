import { writeFile } from 'node:fs/promises';
import { webcrypto } from 'node:crypto';
import { create3105Package, makeTestProject } from '../admin/patch-builder-codec.mjs';
if (!globalThis.crypto) globalThis.crypto = webcrypto;
const output = process.argv[2];
if (!output) throw new Error('Informe o caminho de saída do pacote de teste.');
const bytes = await create3105Package(makeTestProject());
await writeFile(output, bytes);
console.log(`Generated ${bytes.length} bytes at ${output}`);
