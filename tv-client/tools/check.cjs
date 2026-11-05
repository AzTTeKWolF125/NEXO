'use strict';
const fs = require('node:fs');
const path = require('node:path');
const acorn = require('acorn');
const root = path.resolve(__dirname, '..');
let checked = 0;
const failures = [];
function walkFiles(dir) {
  return fs.readdirSync(dir, { withFileTypes: true }).flatMap(entry => entry.isDirectory() ? walkFiles(path.join(dir, entry.name)) : [path.join(dir, entry.name)]);
}
function problem(file, message) { failures.push(path.relative(root, file) + ': ' + message); }
function inspectAst(node, file) {
  if (!node || typeof node !== 'object') return;
  if (node.type === 'Literal' && typeof node.value === 'string') {
    const value = node.value;
    if (/https?:\/\/[^\s/]+:[^\s/@]+@/i.test(value) || /[?&](?:username|password|token|api_key)=[^&\s'"+]+/i.test(value) || /\/(?:live|movie|series)\/[^\s/]+\/[^\s/]+\/\d+\./i.test(value)) {
      problem(file, 'posible credencial embebida en un literal URL (valor omitido).');
    }
  }
  if (node.type === 'VariableDeclarator' && node.id && /^(?:password|passwd|secret|apiKey|accessToken)$/i.test(node.id.name || '') && node.init && node.init.type === 'Literal' && typeof node.init.value === 'string' && node.init.value.length) {
    problem(file, 'posible secreto estático (valor omitido).');
  }
  if (node.type === 'Property' && /^(?:username|password|passwd|secret|apiKey|accessToken)$/i.test(node.key.name || node.key.value || '') && node.value && node.value.type === 'Literal' && typeof node.value.value === 'string' && node.value.value.length) {
    problem(file, 'posible credencial fija en objeto (valor omitido).');
  }
  for (const value of Object.values(node)) {
    if (Array.isArray(value)) value.forEach(item => inspectAst(item, file));
    else if (value && typeof value === 'object') inspectAst(value, file);
  }
}
for (const file of walkFiles(path.join(root, 'src')).filter(file => file.endsWith('.js'))) {
  const source = fs.readFileSync(file, 'utf8');
  try { inspectAst(acorn.parse(source, { ecmaVersion: 5, sourceType: 'script' }), file); checked++; }
  catch (error) { problem(file, 'no es ES5: ' + error.message); }
  if (/\beval\s*\(|new\s+Function\s*\(/.test(source)) problem(file, 'evaluación dinámica no permitida.');
  if (/(?:console\.(?:log|error|warn)|JSON\.stringify)\s*\(\s*(?:credentials|password)\s*\)/.test(source)) problem(file, 'posible exportación de credenciales.');
}
const appinfoFile = path.join(root, 'manifests/webos/appinfo.json');
try {
  const app = JSON.parse(fs.readFileSync(appinfoFile, 'utf8'));
  for (const key of ['id', 'version', 'type', 'main', 'title', 'icon']) if (!app[key]) problem(appinfoFile, 'falta ' + key);
  if (app.id !== 'com.nexo.player.tv' || app.title !== 'NEXO' || app.vendor !== 'NEXO') problem(appinfoFile, 'identidad webOS incorrecta.');
  if (app.type !== 'web' || app.main !== 'index.html' || !/^\d+\.\d+\.\d+$/.test(app.version || '')) problem(appinfoFile, 'tipo, main o versión inválido.');
  if (app.disableBackHistoryAPI !== true) problem(appinfoFile, 'NEXO necesita recibir Back para su navegación.');
  if (!Array.isArray(app.requiredACG) || !app.requiredACG.includes('systemconfig.query')) problem(appinfoFile, 'falta ACG documentado para getSystemInfo en plataformas que lo exigen.');
  if (app.minWebOSVersion || app.requiredPermissions) problem(appinfoFile, 'no añadir campos de otras variantes webOS sin evidencia TV.');
} catch (error) { problem(appinfoFile, 'JSON inválido: ' + error.message); }
const configFile = path.join(root, 'manifests/tizen/config.xml');
try {
  const xml = fs.readFileSync(configFile, 'utf8');
  if (!/<feature\s+name="http:\/\/tizen\.org\/feature\/screen\.size\.all"\s*\/>/.test(xml)) problem(configFile, 'falta el tamaño de pantalla requerido por Samsung Seller Office.');
  for (const pattern of [/required_version="2\.3"/, /<tizen:profile name="tv-samsung"\s*\/>/, /http:\/\/tizen.org\/privilege\/internet/, /http:\/\/tizen.org\/privilege\/tv.inputdevice/, /<content src="index.html"\s*\/>/, /<access origin="\*"/]) if (!pattern.test(xml)) problem(configFile, 'falta requisito manifest: ' + pattern);
  if (!/<name>NEXO<\/name>/.test(xml) || !/<author>NEXO<\/author>/.test(xml) || !/<tizen:application\b[^>]*id="NexoPlayTv\.NEXO"[^>]*package="NexoPlayTv"/.test(xml)) problem(configFile, 'identidad Tizen incorrecta.');
  if (!/<tizen:application[^>]+id="[A-Za-z0-9]{10}\.[A-Za-z0-9]+"[^>]+package="[A-Za-z0-9]{10}"/.test(xml)) problem(configFile, 'application/package ID no cumplen estructura.');
  if (/<tizen:metadata\b[^>]*key="http:\/\/samsung\.com\/tv\/metadata\/use\.ime"[^>]*value="false"/.test(xml)) problem(configFile, 'el IME integrado de Samsung debe estar habilitado.');
} catch (error) { problem(configFile, error.message); }
const pkg = JSON.parse(fs.readFileSync(path.join(root, 'package.json'), 'utf8'));
const htmlFile = path.join(root, 'index.html');
try {
  const html = fs.readFileSync(htmlFile, 'utf8');
  if (!/<title>NEXO<\/title>/.test(html)) problem(htmlFile, 'título NEXO obligatorio.');
  for (const match of html.matchAll(/<script\b[^>]*\bsrc=["']([^"']+)["']/g)) {
    if (/^(?:https?:)?\/\//.test(match[1])) problem(htmlFile, 'los scripts deben estar empaquetados, sin CDN.');
    else if (!fs.existsSync(path.join(root, match[1]))) problem(htmlFile, 'falta script local ' + match[1]);
  }
} catch (error) { problem(htmlFile, error.message); }
const appVersion = JSON.parse(fs.readFileSync(appinfoFile, 'utf8')).version;
const tizenVersion = /<widget\b[^>]*\bversion="([^"]+)"/.exec(fs.readFileSync(configFile, 'utf8'));
if (appVersion !== pkg.version || !tizenVersion || tizenVersion[1] !== pkg.version) failures.push('Las versiones package.json/appinfo.json/config.xml deben coincidir.');
if (!checked) failures.push('No se encontraron fuentes JavaScript.');
if (failures.length) { console.error(failures.join('\n')); process.exitCode = 1; }
else console.log('Check correcto: ' + checked + ' fuentes ES5, manifiestos coherentes y sin patrones de credenciales fijas. El escáner no sustituye revisión de secretos.');
