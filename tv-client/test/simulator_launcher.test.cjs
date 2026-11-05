'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const { prepareSimulator, sdkInvocation } = require('../tools/simulate-webos.cjs');

function fixture(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'nexo-simulator-test-'));
  t.after(() => {
    const resolved = path.resolve(root), parent = path.resolve(os.tmpdir());
    assert.equal(path.dirname(resolved), parent); assert.ok(path.basename(resolved).startsWith('nexo-simulator-test-'));
    fs.rmSync(resolved, { recursive: true, force: true });
  });
  const production = path.join(root, 'dist', 'webos'); fs.mkdirSync(path.join(production, 'src'), { recursive: true });
  fs.writeFileSync(path.join(production, 'index.html'), '<script src="src/runtime.js"></script>\n<script src="src/app.js"></script>');
  fs.writeFileSync(path.join(production, 'src', 'app.js'), '/* unchanged production fixture */');
  fs.writeFileSync(path.join(production, 'build-info.json'), JSON.stringify({ sourceSha256: 'fixture-source-hash', target: 'webos' }));
  fs.writeFileSync(path.join(root, 'outside.txt'), 'untouched');
  return { root, production, baseUrl: 'http://127.0.0.1:31416', token: 'b'.repeat(64) };
}
test('simulator preparation writes only its separate fixed directory and leaves production intact', t => {
  const f = fixture(t), before = fs.readFileSync(path.join(f.production, 'index.html'), 'utf8');
  const prepared = prepareSimulator(f), html = fs.readFileSync(path.join(prepared.output, 'index.html'), 'utf8');
  assert.equal(prepared.output, path.join(f.root, 'dist', 'webos-simulator'));
  assert.equal(fs.readFileSync(path.join(f.production, 'index.html'), 'utf8'), before);
  assert.ok(!fs.existsSync(path.join(f.production, 'simulator-bridge-config.js')));
  assert.ok(html.indexOf('src/runtime.js') < html.indexOf('simulator-bridge-config.js'));
  assert.ok(html.indexOf('simulator-source-resolver.js') < html.indexOf('src/app.js'));
  assert.equal(fs.readFileSync(path.join(prepared.output, 'src', 'app.js'), 'utf8'), '/* unchanged production fixture */');
  const info = JSON.parse(fs.readFileSync(path.join(prepared.output, 'build-info.json')));
  assert.equal(info.target, 'webos-simulator'); assert.equal(info.simulatorOnly, true); assert.equal(info.physicalQualified, false);
  prepared.cleanup(); prepared.cleanup();
  assert.ok(!fs.existsSync(path.join(prepared.output, 'simulator-bridge-config.js')));
  assert.equal(fs.readFileSync(path.join(f.root, 'outside.txt'), 'utf8'), 'untouched');
});
test('unknown simulator files are preserved and block overwrite before mutation', t => {
  const f = fixture(t), output = path.join(f.root, 'dist', 'webos-simulator'); fs.mkdirSync(output);
  fs.writeFileSync(path.join(output, 'stale.js'), 'old');
  fs.writeFileSync(path.join(output, 'index.html'), 'unchanged old index');
  assert.throws(() => prepareSimulator(f), /SIMULATOR_OUTPUT_UNKNOWN_FILE/);
  assert.equal(fs.readFileSync(path.join(output, 'stale.js'), 'utf8'), 'old');
  assert.equal(fs.readFileSync(path.join(output, 'index.html'), 'utf8'), 'unchanged old index');
  assert.ok(!fs.existsSync(path.join(output, 'simulator-bridge-config.js')));
  assert.ok(fs.existsSync(path.join(f.production, 'index.html')));
});
test('simulator preparation rejects links and a production bundle already containing simulator injection', t => {
  const f = fixture(t);
  fs.appendFileSync(path.join(f.production, 'index.html'), '<script src="simulator-bridge-config.js"></script>');
  assert.throws(() => prepareSimulator(f), /SIMULATOR_PRODUCTION_CONTAMINATED/);
  fs.writeFileSync(path.join(f.production, 'index.html'), '<script src="src/app.js"></script>');
  const outside = path.join(f.root, 'outside-dir'); fs.mkdirSync(outside);
  const output = path.join(f.root, 'dist', 'webos-simulator');
  try { fs.symlinkSync(outside, output, process.platform === 'win32' ? 'junction' : 'dir'); }
  catch (error) { if (error.code === 'EPERM') { t.diagnostic('OS does not permit fixture link creation.'); return; } throw error; }
  assert.throws(() => prepareSimulator(f), /SIMULATOR_OUTPUT_SYMLINK/);
  fs.unlinkSync(output); assert.ok(fs.existsSync(outside));
});
test('SDK invocation uses the installed official CLI and explicit simulator 26 arguments without shell interpolation', () => {
  const root = path.resolve(__dirname, '..'), simulatorPath = path.resolve('fixture-sdk');
  const command = sdkInvocation({ root, simulatorPath });
  assert.equal(command.command, process.execPath);
  assert.deepEqual(command.args, [path.join(root, 'node_modules', '@webos-tools', 'cli', 'bin', 'ares-launch.js'), '--simulator', '26', '--simulator-path', simulatorPath, path.join(root, 'dist', 'webos-simulator')]);
  assert.throws(() => sdkInvocation({ version: '26 && other' }), /SIMULATOR_VERSION/);
});
