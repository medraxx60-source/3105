const MAX_FILE_SIZE = 100 * 1024 * 1024;
const $ = (id) => document.getElementById(id);
const input = $("file-input");
const zone = $("drop-zone");
const status = $("status");
const panel = $("analysis-panel");
let currentFile = null;

function setStatus(message, kind = "") {
  status.textContent = message;
  status.className = "notice" + (kind ? " " + kind : "");
}
function formatSize(bytes) {
  if (bytes < 1024) return bytes + " B";
  if (bytes < 1024 ** 2) return (bytes / 1024).toFixed(1) + " KB";
  return (bytes / 1024 ** 2).toFixed(2) + " MB";
}
function u16(view, offset) { return view.getUint16(offset, true); }
function u32(view, offset) { return view.getUint32(offset, true); }


const PATCH_MAGIC=new TextEncoder().encode("3105PATCH\\0");
function b64(s){const x=atob(s.replace(/\\s/g,""));return Uint8Array.from(x,c=>c.charCodeAt(0));}
function plist(n){const t=n.tagName;if(t==="dict"){const o={},c=[...n.children];for(let i=0;i<c.length;i+=2){if(c[i]?.tagName!=="key"||!c[i+1])throw Error("Dicionário plist inválido.");o[c[i].textContent]=plist(c[i+1]);}return o;}if(t==="array")return [...n.children].map(plist);if(t==="data")return b64(n.textContent||"");if(t==="string"||t==="date")return n.textContent||"";if(t==="integer"){const v=Number(n.textContent);if(!Number.isSafeInteger(v))throw Error("Inteiro plist inválido.");return v;}if(t==="true")return true;if(t==="false")return false;throw Error("Tipo plist inválido: "+t);}
function parsePlist(bytes){const d=new DOMParser().parseFromString(new TextDecoder("utf-8",{fatal:true}).decode(bytes),"application/xml");if(d.querySelector("parsererror")||d.documentElement?.tagName!=="plist"||d.documentElement.children.length!==1)throw Error("XML plist inválido.");return plist(d.documentElement.children[0]);}
async function sha(bytes){return new Uint8Array(await crypto.subtle.digest("SHA-256",bytes));}
function eq(a,b){if(!(a instanceof Uint8Array)||!(b instanceof Uint8Array)||a.length!==b.length)return false;let x=0;for(let i=0;i<a.length;i++)x|=a[i]^b[i];return x===0;}
async function decryptGCM(data,keyBytes,aad){if(!(data instanceof Uint8Array)||data.length<28)throw Error("Bloco AES-GCM truncado.");const k=await crypto.subtle.importKey("raw",keyBytes,{name:"AES-GCM"},false,["decrypt"]);return new Uint8Array(await crypto.subtle.decrypt({name:"AES-GCM",iv:data.slice(0,12),additionalData:aad,tagLength:128},k,data.slice(12)));}
async function passwordKey(p,salt,iterations){if(!(salt instanceof Uint8Array)||salt.length!==16||!Number.isInteger(iterations)||iterations<100000||iterations>1000000||new TextEncoder().encode(p).length>1024)throw Error("Parâmetros PBKDF2 inválidos.");const m=await crypto.subtle.importKey("raw",new TextEncoder().encode(p),"PBKDF2",false,["deriveBits"]);return new Uint8Array(await crypto.subtle.deriveBits({name:"PBKDF2",hash:"SHA-256",salt,iterations},m,256));}
async function inspect3105(file){if(file.size<80||file.size>MAX_FILE_SIZE)throw Error("Tamanho .3105 inválido.");const bytes=new Uint8Array(await file.arrayBuffer());if(!eq(bytes.slice(0,10),PATCH_MAGIC))throw Error("Assinatura .3105 inválida.");const e=parsePlist(bytes.slice(10));if(e?.schemaVersion!==3||typeof e.packageID!=="string"||typeof e.isPasswordProtected!=="boolean"||!(e.encryptedPayload instanceof Uint8Array)||!(e.keyFingerprint instanceof Uint8Array))throw Error("Envelope incompatível: schema 3 esperado.");let key;if(e.isPasswordProtected){if(e.keyAADVersion!==3||!(e.wrappedContentKey instanceof Uint8Array))throw Error("Campos de senha inválidos.");const p=window.prompt("Pacote protegido. Digite a senha para validar:");if(p===null)throw Error("Validação cancelada.");const wk=await passwordKey(p,e.kdfSalt,e.kdfIterations);key=await decryptGCM(e.wrappedContentKey,wk,new TextEncoder().encode("3105PATCH/v3/key/"+e.packageID));}else{if(!(e.publicContentKey instanceof Uint8Array)||e.publicContentKey.length!==32)throw Error("Chave pública inválida.");key=e.publicContentKey;}if(!eq(await sha(key),e.keyFingerprint))throw Error("Fingerprint inválido: pacote adulterado ou corrompido.");const payload=parsePlist(await decryptGCM(e.encryptedPayload,key,new TextEncoder().encode("3105PATCH/v3/payload/"+e.packageID)));const p=payload?.project;if(!p||typeof p.name!=="string"||!Array.isArray(p.bundleIdentifiers)||!Array.isArray(p.rules)||!p.rules.length||!payload.replacementDigests)throw Error("Payload não corresponde a um projeto 3105 válido.");for(const r of p.rules){if(!r||typeof r.id!=="string"||typeof r.bundleID!=="string"||typeof r.relativePath!=="string"||!(r.replacementData instanceof Uint8Array))throw Error("Regra inválida.");const expected=payload.replacementDigests[r.id];if(!(expected instanceof Uint8Array)||!eq(await sha(r.replacementData),expected))throw Error("Hash inválido na regra "+r.id+".");}return{format:"Pacote FireSiX .3105 · integridade validada",details:["Assinatura e envelope schema v3 reconhecidos.","AES-GCM, fingerprint e hashes de conteúdo validados.","Payload plist descriptografado com sucesso.","Regras verificadas: "+p.rules.length,"Bundle IDs: "+p.bundleIdentifiers.join(", "),"Proteção por senha: "+(e.isPasswordProtected?"sim":"não"),"Somente leitura: nenhum conteúdo foi aplicado."]};}

async function identifyFile(file) {
  if (file.size === 0) throw new Error("O arquivo está vazio.");
  if (file.size > MAX_FILE_SIZE) throw new Error("O limite desta versão é 100 MB por arquivo.");
  const head = new Uint8Array(await file.slice(0, 64).arrayBuffer());
  const ascii = new TextDecoder().decode(head);
  if (ascii.startsWith("UnityFS\0")) {
    return inspectUnityFS(file, head);
  }
  if (ascii.startsWith("3105PATCH\\0")) {\n    return inspect3105(file);\n  }\n  if (head[0] === 0x50 && head[1] === 0x4b && [0x03, 0x05, 0x07].includes(head[2])) {
    return inspectZip(file);
  }
  throw new Error("Formato não reconhecido. Selecione um ZIP, UnityFS ou pacote .3105 válido.");
}

async function inspectUnityFS(file, head) {
  if (file.size < 32) throw new Error("Cabeçalho UnityFS incompleto.");
  const view = new DataView(head.buffer, head.byteOffset, head.byteLength);
  const version = view.getUint32(8, false);
  if (version < 1 || version > 20) throw new Error("Versão UnityFS fora do intervalo esperado.");
  let offset = 12;
  const readString = () => {
    const start = offset;
    while (offset < head.length && head[offset] !== 0) offset++;
    if (offset >= head.length) throw new Error("Metadados UnityFS truncados.");
    const value = new TextDecoder("utf-8", { fatal: true }).decode(head.subarray(start, offset));
    offset++;
    return value;
  };
  const playerVersion = readString();
  const engineVersion = readString();
  if (offset + 20 > head.length) throw new Error("Cabeçalho UnityFS truncado antes dos metadados de tamanho.");
  const bundleSize = Number(view.getBigUint64(offset, false)); offset += 8;
  const compressedInfoSize = view.getUint32(offset, false); offset += 4;
  const uncompressedInfoSize = view.getUint32(offset, false); offset += 4;
  const flags = view.getUint32(offset, false);
  if (bundleSize !== file.size) throw new Error("O tamanho declarado no cabeçalho não corresponde ao arquivo.");
  if (compressedInfoSize > file.size || uncompressedInfoSize > 250 * 1024 * 1024) throw new Error("Metadados UnityFS excedem os limites de segurança.");
  return { format: "UnityFS · cabeçalho identificado", details: [
    "Versão do formato: " + version,
    "Player: " + (playerVersion || "não informado"),
    "Unity Engine: " + (engineVersion || "não informado"),
    "Tamanho declarado: " + formatSize(bundleSize),
    "Metadados comprimidos: " + formatSize(compressedInfoSize),
    "Flags: 0x" + flags.toString(16),
    "Esta versão não extrai nem altera o AssetBundle."
  ] };
}

async function inspectZip(file) {
  if (file.size < 22) throw new Error("Arquivo ZIP muito pequeno.");
  const tailSize = Math.min(file.size, 65557);
  const tail = new DataView(await file.slice(file.size - tailSize).arrayBuffer());
  let eocd = -1;
  for (let i = tail.byteLength - 22; i >= 0; i--) {
    if (u32(tail, i) === 0x06054b50) { eocd = i; break; }
  }
  if (eocd < 0) throw new Error("Diretório central ZIP não encontrado; ZIP64 ou arquivo incompleto não são aceitos.");
  const disk = u16(tail, eocd + 4);
  const centralDisk = u16(tail, eocd + 6);
  const diskCount = u16(tail, eocd + 8);
  const count = u16(tail, eocd + 10);
  const centralSize = u32(tail, eocd + 12);
  const centralOffset = u32(tail, eocd + 16);
  const commentLength = u16(tail, eocd + 20);
  if (disk || centralDisk || diskCount !== count) throw new Error("ZIP dividido em volumes não é suportado.");
  if (count === 0xffff || centralSize === 0xffffffff || centralOffset === 0xffffffff) throw new Error("ZIP64 não é suportado nesta versão.");
  if (count > 5000) throw new Error("O ZIP excede o limite de 5.000 entradas.");
  if (eocd + 22 + commentLength !== tail.byteLength) throw new Error("Estrutura final ZIP inconsistente.");
  if (centralOffset + centralSize > file.size - tailSize + eocd) throw new Error("Diretório central aponta para fora da região válida.");
  const directory = new DataView(await file.slice(centralOffset, centralOffset + centralSize).arrayBuffer());
  let cursor = 0;
  let fileCount = 0;
  let folderCount = 0;
  let totalUncompressed = 0;
  const samples = [];
  for (let index = 0; index < count; index++) {
    if (cursor + 46 > directory.byteLength || u32(directory, cursor) !== 0x02014b50) throw new Error("Entrada inválida no diretório central.");
    const flags = u16(directory, cursor + 8);
    const method = u16(directory, cursor + 10);
    const compressed = u32(directory, cursor + 20);
    const uncompressed = u32(directory, cursor + 24);
    const nameLength = u16(directory, cursor + 28);
    const extraLength = u16(directory, cursor + 30);
    const comment = u16(directory, cursor + 32);
    const nameStart = cursor + 46;
    if (nameStart + nameLength + extraLength + comment > directory.byteLength) throw new Error("Nome de arquivo ZIP truncado.");
    if (flags & 1) throw new Error("ZIP protegido por senha não é aceito.");
    if (flags & 0x40 || flags & 0x2000) throw new Error("Criptografia ZIP avançada não é suportada.");
    if (method !== 0 && method !== 8) throw new Error("Método de compressão ZIP não suportado.");
    const nameBytes = new Uint8Array(directory.buffer, directory.byteOffset + nameStart, nameLength);
    const name = new TextDecoder((flags & 0x800) ? "utf-8" : "windows-1252", { fatal: true }).decode(nameBytes);
    if (!name || name.startsWith("/") || name.startsWith("\\") || /^[A-Za-z]:/.test(name) || name.includes("\\") || name.split("/").some(part => part === ".." || part === ".")) {
      throw new Error("O ZIP contém um caminho absoluto ou inseguro: " + name);
    }
    if (uncompressed > 100 * 1024 * 1024) throw new Error("Um item excede o limite de 100 MB.");
    if (compressed === 0 && uncompressed > 0 || compressed > 0 && uncompressed / compressed > 100) throw new Error("Taxa de expansão ZIP excede o limite de segurança.");
    totalUncompressed += uncompressed;
    if (totalUncompressed > 250 * 1024 * 1024) throw new Error("O conteúdo descompactado excede 250 MB.");
    if (name.endsWith("/")) folderCount++; else fileCount++;
    if (samples.length < 8) samples.push(name);
    cursor = nameStart + nameLength + extraLength + comment;
  }
  if (cursor !== directory.byteLength) throw new Error("Tamanho do diretório central ZIP inconsistente.");
  return { format: "Arquivo ZIP · estrutura validada", details: [
    "Entradas: " + count + " (" + fileCount + " arquivos, " + folderCount + " pastas)",
    "Tamanho descompactado declarado: " + formatSize(totalUncompressed),
    "Amostra de caminhos: " + (samples.length ? samples.join(" · ") : "nenhum"),
    "A validação desta etapa não extrai nem executa arquivos."
  ] };
}

async function loadFile(file) {
  if (!file) return;
  currentFile = file;
  setStatus("Analisando assinatura e estrutura local…");
  try {
    const result = await identifyFile(file);
    $("file-name").textContent = file.name;
    $("file-size").textContent = formatSize(file.size);
    $("file-format").textContent = result.format;
    $("format-badge").textContent = result.format.startsWith("UnityFS") ? "UNITYFS" : result.format.includes("ZIP") ? "ZIP" : ".3105";
    $("details").replaceChildren(...result.details.map(line => {
      const p = document.createElement("p"); p.textContent = line; return p;
    }));
    panel.hidden = false;
    setStatus("Análise concluída. O arquivo permaneceu neste dispositivo.", "success");
  } catch (error) {
    panel.hidden = true;
    setStatus(error instanceof Error ? error.message : "Não foi possível analisar o arquivo.", "error");
  }
}
input.addEventListener("change", () => loadFile(input.files?.[0]));
zone.addEventListener("dragover", event => { event.preventDefault(); zone.classList.add("dragging"); });
zone.addEventListener("dragleave", () => zone.classList.remove("dragging"));
zone.addEventListener("drop", event => {
  event.preventDefault(); zone.classList.remove("dragging");
  const file = event.dataTransfer?.files?.[0];
  if (file) loadFile(file);
});
$("clear-button").addEventListener("click", () => {
  currentFile = null; input.value = ""; panel.hidden = true;
  setStatus("Arquivo removido da sessão. Selecione outro arquivo.");
});
let installPrompt = null;
window.addEventListener("beforeinstallprompt", event => {
  event.preventDefault(); installPrompt = event; $("install-button").hidden = false;
});
$("install-button").addEventListener("click", async () => {
  if (!installPrompt) return;
  installPrompt.prompt();
  await installPrompt.userChoice;
  installPrompt = null;
  $("install-button").hidden = true;
});
if ("serviceWorker" in navigator && location.protocol.startsWith("http")) {
  window.addEventListener("load", () => navigator.serviceWorker.register("./sw.js").catch(() => {}));
}
