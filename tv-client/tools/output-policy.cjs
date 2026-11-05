'use strict';
// Only known generated files may be removed automatically. An unknown
// file fails the build before ANY deletion, rather than silently deleting it.
const fs = require('node:fs');
const path = require('node:path');
const clientRoot = path.resolve(__dirname, '..');
const knownGeneratedFiles = new Set(['qa-mp4.js', 'qa-probe.js', 'vendor/hls-1.6.15.min.js']);
// Confirmed by inventory immediately after this installed Samsung SDK packages.
const knownTizenPackagingFiles = new Set(['.manifest.tmp', 'author-signature.xml', 'signature1.xml']);
const normalized = value => value.replace(/\\/g, '/');

function classifyOutput(relativeFiles, allowedOutput, platform) {
  const allowed = new Set(Array.from(allowedOutput, normalized));
  const diagnostics = [], unknown = [];
  for (const candidate of relativeFiles) {
    const name = normalized(candidate);
    if (name.startsWith('/') || /^[A-Za-z]:/.test(name) || name.split('/').some(part => part === '..' || !part)) {
      throw new Error('Ruta de salida fuera del paquete.');
    }
    if (allowed.has(name)) continue;
    if (knownGeneratedFiles.has(name) || platform === 'tizen' && knownTizenPackagingFiles.has(name)) diagnostics.push(name); else unknown.push(name);
  }
  if (unknown.length) throw new Error('Salida desconocida preservada; revisar antes de empaquetar: ' + unknown.join(', '));
  return diagnostics;
}

function planOutputCleanup(out, allowedOutput) {
  out = path.resolve(out);
  const expected = ['webos', 'tizen'].map(platform => path.join(clientRoot, 'dist', platform));
  const comparable = value => process.platform === 'win32' ? value.toLowerCase() : value;
  if (!expected.some(value => comparable(value) === comparable(out)) || comparable(fs.realpathSync(out)) !== comparable(out)) {
    throw new Error('La limpieza sólo admite directorios dist de plataforma reales dentro del cliente.');
  }
  const files = [];
  function walk(directory) {
    for (const entry of fs.readdirSync(directory, { withFileTypes: true })) {
      const absolute = path.join(directory, entry.name);
      if (entry.isSymbolicLink()) throw new Error('No se limpia una salida con enlaces o junctions.');
      if (entry.isDirectory()) walk(absolute);
      else if (entry.isFile()) files.push(path.relative(out, absolute));
      else throw new Error('Tipo de archivo de salida no admitido.');
    }
  }
  walk(out);
  return classifyOutput(files, allowedOutput, path.basename(out)).map(name => path.join(out, name));
}

function cleanOutput(out, allowedOutput) {
  const planned = planOutputCleanup(out, allowedOutput);
  // Preflight above must finish before the first deletion. No recursive delete
  // or dynamically constructed shell command is used.
  for (const filename of planned) fs.unlinkSync(filename);
  return planned.length;
}

if (require.main === module) {
  const assert = require('node:assert/strict');
  const allowed = new Set(['index.html', 'vendor/hls-1.7.4.min.js']);
  assert.deepEqual(classifyOutput(['index.html', 'vendor\\hls-1.7.4.min.js', 'qa-mp4.js', 'qa-probe.js', 'vendor/hls-1.6.15.min.js'], allowed),
    ['qa-mp4.js', 'qa-probe.js', 'vendor/hls-1.6.15.min.js']);
  assert.throws(() => classifyOutput(['qa-probe.js', 'my-notes.txt'], allowed), /desconocida preservada/);
  assert.throws(() => classifyOutput(['../other-project.txt'], allowed), /fuera/);
  assert.deepEqual(classifyOutput(['.manifest.tmp', 'author-signature.xml', 'signature1.xml'], allowed, 'tizen'),
    ['.manifest.tmp', 'author-signature.xml', 'signature1.xml']);
  assert.throws(() => classifyOutput(['author-signature.xml'], allowed, 'webos'), /desconocida preservada/);
  console.log('Política de salida correcta: diagnósticos exactos, rutas Windows y archivos ajenos preservados. Sin escrituras.');
}
module.exports = { classifyOutput, planOutputCleanup, cleanOutput };
