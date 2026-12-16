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

async function identifyFile(file) {
  if (file.size === 0) throw new Error("O arquivo está vazio.");
  if (file.size > MAX_FILE_SIZE) throw new Error("O limite desta versão é 100 MB por arquivo.");
  const head = new Uint8Array(await file.slice(0, 64).arrayBuffer());
  const ascii = new TextDecoder().decode(head);
  if (ascii.startsWith("UnityFS\0")) {
    return inspectUnityFS(file, head);
  }
  if (ascii.startsWith("3105PATCH\0")) {
    return { format: "Pacote FireSiX .3105", details: ["Assinatura .3105 reconhecida.", "A validação criptográfica completa será integrada ao fluxo de codec compatível."] };
  }
  if (head[0] === 0x50 && head[1] === 0x4b && [0x03, 0x05, 0x07].includes(head[2])) {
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
