const encoder = new TextEncoder();
const MAGIC = encoder.encode('3105PATCH\0');
const SCHEMA_VERSION = 3;
const MAX_PASSWORD_BYTES = 1024, MIN_KDF_ITERATIONS = 100000, DEFAULT_KDF_ITERATIONS = 250000, MAX_KDF_ITERATIONS = 1000000;
const MAX_PATH_BYTES = 4096, MAX_AUTHOR_BYTES = 160;
function bytesToBase64(bytes){let binary='';for(let i=0;i<bytes.length;i+=0x8000)binary+=String.fromCharCode(...bytes.subarray(i,Math.min(i+0x8000,bytes.length)));return btoa(binary);}
function xmlEscape(v){return String(v).replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;').replace(/"/g,'&quot;').replace(/'/g,'&apos;');}
function plistValue(v){
 if(v instanceof Uint8Array)return `<data>${bytesToBase64(v)}</data>`;
 if(v instanceof Date)return `<date>${v.toISOString().replace(/\.\d{3}Z$/,'Z')}</date>`;
 if(typeof v==='boolean')return v?'<true/>':'<false/>';
 if(typeof v==='number'){if(!Number.isSafeInteger(v))throw Error('Valor numérico inválido para plist.');return `<integer>${v}</integer>`;}
 if(typeof v==='string')return `<string>${xmlEscape(v)}</string>`;
 if(Array.isArray(v))return `<array>${v.map(plistValue).join('')}</array>`;
 if(v&&typeof v==='object')return `<dict>${Object.entries(v).filter(([,x])=>x!==undefined&&x!==null).map(([k,x])=>`<key>${xmlEscape(k)}</key>${plistValue(x)}`).join('')}</dict>`;
 throw Error('Tipo de valor não suportado no plist.');
}
function plistXML(v){return `<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0">${plistValue(v)}</plist>`;}
function randomBytes(n){return crypto.getRandomValues(new Uint8Array(n));}
function uuidString(){return crypto.randomUUID().toUpperCase();}
async function sha256(d){return new Uint8Array(await crypto.subtle.digest('SHA-256',d));}
async function aesGcmSeal(plain,keyBytes,aad){const nonce=randomBytes(12),key=await crypto.subtle.importKey('raw',keyBytes,{name:'AES-GCM'},false,['encrypt']);const encrypted=new Uint8Array(await crypto.subtle.encrypt({name:'AES-GCM',iv:nonce,additionalData:aad,tagLength:128},key,plain));const combined=new Uint8Array(12+encrypted.length);combined.set(nonce);combined.set(encrypted,12);return combined;}
async function derivePasswordKey(password,salt,iterations){if(iterations<MIN_KDF_ITERATIONS||iterations>MAX_KDF_ITERATIONS||encoder.encode(password).length>MAX_PASSWORD_BYTES)throw Error('Senha ou iterações PBKDF2 fora dos limites do formato 3105.');const material=await crypto.subtle.importKey('raw',encoder.encode(password),'PBKDF2',false,['deriveBits']);return new Uint8Array(await crypto.subtle.deriveBits({name:'PBKDF2',hash:'SHA-256',salt,iterations},material,256));}
function canonicalBundleID(v){if(typeof v!=='string'||v.length>255||v.trim()!==v||v.includes('/')||v.includes('\\')||/[\u0000-\u001f\u007f]/.test(v))throw Error('Bundle ID inválido.');const p=v.split('.');if(p.length<2||p.some(x=>!x||!/^[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?$/.test(x)))throw Error('Bundle ID inválido.');return v;}
function canonicalRelativePath(v){if(typeof v!=='string'||!v||encoder.encode(v).length>MAX_PATH_BYTES||v.trim()!==v||v.startsWith('/')||v.includes('\\')||v.includes('//')||/[\u0000-\u001f\u007f]/.test(v))throw Error('Caminho relativo inválido.');if(v.split('/').some(x=>!x||x==='.'||x==='..'||x.includes(':')))throw Error('Caminho relativo inseguro.');return v;}
function validateProject(p){
 if(!p||typeof p.name!=='string'||!p.name.trim()||encoder.encode(p.name).length>120)throw Error('Nome do projeto inválido.');
 if(typeof p.author!=='string'||p.author.trim()!==p.author||encoder.encode(p.author).length>MAX_AUTHOR_BYTES||/[\u0000-\u001f\u007f]/.test(p.author))throw Error('Autor inválido.');
 if(p.isPrivate)throw Error('Projetos privados exigem senha; esta versão não habilita esse modo.');
 if(!Array.isArray(p.bundleIdentifiers)||!p.bundleIdentifiers.length||!Array.isArray(p.rules)||!p.rules.length)throw Error('O projeto precisa de Bundle ID e ao menos uma regra.');
 const bundles=new Set(p.bundleIdentifiers.map(canonicalBundleID));if(bundles.size!==p.bundleIdentifiers.length)throw Error('Bundle IDs duplicados.');
 const targets=new Set(),ids=new Set(),directoryIDs=new Set(),directoryTargets=new Set();
 const uuidPattern=/^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$/;
 if(p.id!==undefined&&!uuidPattern.test(p.id))throw Error('ID do projeto deve ser um UUID válido.');
 for(const r of p.rules){if(!r||typeof r.id!=='string'||!uuidPattern.test(r.id))throw Error('ID de regra deve ser um UUID válido.');canonicalBundleID(r.bundleID);canonicalRelativePath(r.relativePath);if(!bundles.has(r.bundleID))throw Error('Regra aponta para Bundle ID não declarado.');if(!r.replacementFilename||r.replacementFilename.includes('/')||r.replacementFilename.includes('\\')||/[\u0000-\u001f\u007f]/.test(r.replacementFilename)||encoder.encode(r.replacementFilename).length>255)throw Error('Nome de arquivo inválido.');if(!(r.replacementData instanceof Uint8Array))throw Error('Dados de substituição ausentes.');if(ids.has(r.id))throw Error('IDs de regra duplicados.');ids.add(r.id);const k=r.bundleID+'\\0'+r.relativePath;if(targets.has(k))throw Error('Destinos duplicados.');targets.add(k);}
 if(!Array.isArray(p.directories??[]))throw Error('Lista de diretórios inválida.');
 for(const d of (p.directories??[])){if(!d||typeof d.id!=='string'||!uuidPattern.test(d.id))throw Error('ID de diretório deve ser um UUID válido.');canonicalBundleID(d.bundleID);canonicalRelativePath(d.relativePath);if(!bundles.has(d.bundleID))throw Error('Diretório aponta para Bundle ID não declarado.');if(directoryIDs.has(d.id))throw Error('IDs de diretório duplicados.');directoryIDs.add(d.id);const k=d.bundleID+'\\0'+d.relativePath;if(directoryTargets.has(k))throw Error('Diretórios duplicados.');directoryTargets.add(k);}

}
export async function create3105Package(project,options={}){
 const password=options.password??null,iterations=options.kdfIterations??DEFAULT_KDF_ITERATIONS;validateProject(project);const packageID=project.id??uuidString();
 const p={id:packageID,name:project.name,author:project.author??'',isPrivate:Boolean(project.isPrivate),createdAt:project.createdAt instanceof Date?project.createdAt:new Date(project.createdAt??Date.now()),updatedAt:project.updatedAt instanceof Date?project.updatedAt:new Date(project.updatedAt??Date.now()),bundleIdentifiers:project.bundleIdentifiers,directories:project.directories??[],rules:project.rules.map(r=>({id:r.id,bundleID:r.bundleID,relativePath:r.relativePath,replacementFilename:r.replacementFilename,replacementData:r.replacementData}))};
 const contentKey=randomBytes(32),protectedPackage=typeof password==='string'&&password.length>0;if(p.isPrivate&&!protectedPackage)throw Error('Projeto privado exige senha.');
 const replacementDigests={};for(const r of p.rules)replacementDigests[r.id]=await sha256(r.replacementData);
 const payload={project:p,replacementDigests},payloadAAD=encoder.encode(`3105PATCH/v${SCHEMA_VERSION}/payload/${packageID}`);
 const encryptedPayload=await aesGcmSeal(encoder.encode(plistXML(payload)),contentKey,payloadAAD);
 const envelope={schemaVersion:SCHEMA_VERSION,keyAADVersion:protectedPackage?SCHEMA_VERSION:undefined,packageID,isPasswordProtected:protectedPackage,kdfSalt:undefined,kdfIterations:undefined,wrappedContentKey:undefined,publicContentKey:protectedPackage?undefined:contentKey,keyFingerprint:await sha256(contentKey),encryptedPayload};
 if(protectedPackage){const salt=randomBytes(16),wrappingKey=await derivePasswordKey(password,salt,iterations);envelope.kdfSalt=salt;envelope.kdfIterations=iterations;envelope.wrappedContentKey=await aesGcmSeal(contentKey,wrappingKey,encoder.encode(`3105PATCH/v${SCHEMA_VERSION}/key/${packageID}`));}
 const body=encoder.encode(plistXML(envelope)),out=new Uint8Array(MAGIC.length+body.length);out.set(MAGIC);out.set(body,MAGIC.length);return out;
}
export function makeTestProject(){const data=encoder.encode('FireSiX Patch Builder cross-runtime codec test');return{id:uuidString(),name:'FireSiX Controlled Test',author:'FireSiX',isPrivate:false,createdAt:new Date(),updatedAt:new Date(),bundleIdentifiers:['com.firesix.patchtest'],directories:[],rules:[{id:uuidString(),bundleID:'com.firesix.patchtest',relativePath:'Assets/patch-builder-smoke-test.txt',replacementFilename:'patch-builder-smoke-test.txt',replacementData:data}]};}
