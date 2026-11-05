'use strict';
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const cp = require('node:child_process');

const clientRoot = path.resolve(__dirname, '..');
const configName = 'simulator-bridge-config.js';
const resolverName = 'simulator-source-resolver.js';

function ensurePlainDirectory(dir) {
  if (fs.existsSync(dir) && fs.lstatSync(dir).isSymbolicLink()) throw new Error('SIMULATOR_OUTPUT_SYMLINK');
  fs.mkdirSync(dir, { recursive: true });
  if (!fs.lstatSync(dir).isDirectory()) throw new Error('SIMULATOR_OUTPUT_NOT_DIRECTORY');
}
function filesIn(dir) {
  const result = [];
  for (const item of fs.readdirSync(dir, { withFileTypes: true })) {
    const file = path.join(dir, item.name);
    if (item.isSymbolicLink()) throw new Error('SIMULATOR_COPY_SYMLINK');
    if (item.isDirectory()) result.push(...filesIn(file));
    else if (item.isFile()) result.push(file);
    else throw new Error('SIMULATOR_COPY_SPECIAL_FILE');
  }
  return result;
}
function prepareSimulator(options) {
  options = options || {};
  const root = fs.realpathSync(options.root || clientRoot);
  const dist = path.join(root, 'dist');
  const production = path.join(dist, 'webos');
  const output = path.join(dist, 'webos-simulator');
  const baseUrl = String(options.baseUrl || '');
  const token = String(options.token || '');
  if (!/^http:\/\/127\.0\.0\.1:[0-9]{1,5}$/.test(baseUrl) || !/^[A-Za-z0-9_-]{32,256}$/.test(token)) throw new Error('SIMULATOR_CONFIG');
  if (path.dirname(output) !== dist || path.basename(output) !== 'webos-simulator') throw new Error('SIMULATOR_OUTPUT_PATH');
  ensurePlainDirectory(dist);
  if (!fs.existsSync(path.join(production, 'index.html')) || fs.lstatSync(production).isSymbolicLink()) throw new Error('SIMULATOR_BUILD_REQUIRED');
  const sourceFiles = filesIn(production);
  const html = fs.readFileSync(path.join(production, 'index.html'), 'utf8');
  if (/simulator-(?:bridge-config|source-resolver)\.js|__NexoSimulatorBridge/.test(html)) throw new Error('SIMULATOR_PRODUCTION_CONTAMINATED');
  if (!/<script\b[^>]*src=["']src\/app\.js["']/i.test(html)) throw new Error('SIMULATOR_APP_SCRIPT_MISSING');
  ensurePlainDirectory(output);
  const expected = new Set(sourceFiles.map(file => path.relative(production, file)));
  expected.add(configName); expected.add(resolverName);
  /* Refuse unknown files before any overwrite. Only known generated files
     inside the fixed directory may be replaced; user files are untouched. */
  for (const oldFile of filesIn(output)) {
    if (!expected.has(path.relative(output, oldFile))) throw new Error('SIMULATOR_OUTPUT_UNKNOWN_FILE');
  }
  for (const source of sourceFiles) {
    const target = path.join(output, path.relative(production, source));
    fs.mkdirSync(path.dirname(target), { recursive: true }); fs.copyFileSync(source, target);
  }
  const injected = html.replace(/(<script\b[^>]*src=["']src\/app\.js["'])/i,
    '<script src="' + configName + '"></script>\n  <script src="' + resolverName + '"></script>\n  $1');
  fs.writeFileSync(path.join(output, 'index.html'), injected);
  fs.copyFileSync(path.join(__dirname, resolverName), path.join(output, resolverName));
  const infoPath = path.join(output, 'build-info.json');
  const info = fs.existsSync(infoPath) ? JSON.parse(fs.readFileSync(infoPath, 'utf8')) : {};
  info.target = 'webos-simulator'; info.simulatorOnly = true; info.physicalQualified = false;
  info.mediaBridge = 'PC FFmpeg HLS; not the television native decoder';
  fs.writeFileSync(infoPath, JSON.stringify(info, null, 2) + '\n');
  fs.writeFileSync(path.join(output, configName), 'window.__NexoSimulatorBridge = ' + JSON.stringify({ baseUrl, token }) + ';\n', { mode: 0o600 });
  return { output, cleanup() {
    const config = path.join(output, configName);
    if (!fs.existsSync(config)) return;
    if (fs.lstatSync(path.dirname(output)).isSymbolicLink() || fs.lstatSync(output).isSymbolicLink() || fs.lstatSync(config).isSymbolicLink()) throw new Error('SIMULATOR_CLEANUP_SYMLINK');
    fs.unlinkSync(config);
  } };
}
function sdkInvocation(options) {
  options = options || {};
  const root = path.resolve(options.root || clientRoot);
  const version = String(options.version || '26');
  if (!/^[0-9]{2}$/.test(version)) throw new Error('SIMULATOR_VERSION');
  const simulatorPath = path.resolve(options.simulatorPath || process.env.NEXO_WEBOS_SIMULATOR || path.join(os.homedir(), 'Desktop', 'webOS_TV_26_Simulator_1.5.0'));
  const cli = path.join(root, 'node_modules', '@webos-tools', 'cli', 'bin', 'ares-launch.js');
  return { command: process.execPath, args: [cli, '--simulator', version, '--simulator-path', simulatorPath, path.join(root, 'dist', 'webos-simulator')], cwd: root };
}
function launchSdk(options) {
  const command = sdkInvocation(options);
  if (!fs.existsSync(command.args[0])) return Promise.reject(new Error('SIMULATOR_CLI_MISSING'));
  if (!fs.existsSync(command.args[4])) return Promise.reject(new Error('SIMULATOR_SDK_MISSING'));
  return new Promise((resolve, reject) => {
    const child = cp.spawn(command.command, command.args, { cwd: command.cwd, windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] });
    let finished = false;
    const timer = setTimeout(() => { if (!finished) { finished = true; child.kill(); reject(new Error('SIMULATOR_SDK_TIMEOUT')); } }, 15000);
    child.stdout.resume(); child.stderr.resume();
    child.once('error', () => { if (!finished) { finished = true; clearTimeout(timer); reject(new Error('SIMULATOR_SDK_START')); } });
    child.once('exit', code => { if (!finished) { finished = true; clearTimeout(timer); code === 0 ? resolve() : reject(new Error('SIMULATOR_SDK_EXIT')); } });
  });
}
async function start(options) {
  options = options || {};
  if (!options.skipBuild) require('./build.cjs').build();
  const bridgeModule = require('./simulator-media-bridge.cjs');
  const bridge = await bridgeModule.startBridge({ host: '127.0.0.1', port: 0, ffmpegPath: options.ffmpegPath || process.env.NEXO_FFMPEG,
    realtimeHlsInput: true, initialBurstSeconds: 6, readySegments: 3, playlistSegments: 8 });
  let prepared, closed = false;
  async function close() {
    if (closed) return; closed = true;
    try { if (prepared) prepared.cleanup(); } finally { await bridge.close(); }
  }
  try {
    prepared = prepareSimulator({ baseUrl: bridge.baseUrl, token: bridge.token });
    if (options.launch !== false) await launchSdk(options);
    return { output: prepared.output, close };
  } catch (error) { await close(); throw error; }
}
async function main() {
  const args = process.argv.slice(2);
  function value(name) { const index = args.indexOf(name); return index >= 0 ? args[index + 1] : undefined; }
  if (args.includes('--help')) { console.log('node tools/simulate-webos.cjs [--simulator-path SDK_DIR] [--ffmpeg PATH] [--skip-build]\nConstruye producción y abre una copia separada para el simulador. Ctrl+C cierra sólo el puente local.'); return; }
  const session = await start({ simulatorPath: value('--simulator-path'), ffmpegPath: value('--ffmpeg'), skipBuild: args.includes('--skip-build') });
  console.log('NEXO en simulador webOS: puente PC local activo. No valida el decodificador de un TV. Ctrl+C detiene el puente.');
  async function stop() { await session.close(); process.exitCode = 0; }
  process.once('SIGINT', stop); process.once('SIGTERM', stop);
}
if (require.main === module) main().catch(() => { console.error('No se pudo iniciar la variante del simulador. Revisa SDK, FFmpeg y el build local.'); process.exitCode = 1; });
module.exports = { prepareSimulator, sdkInvocation, start };
