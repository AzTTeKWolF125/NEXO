'use strict';
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const cp = require('node:child_process');
const { cleanOutput } = require('./output-policy.cjs');

const root = path.resolve(__dirname, '..');
const dist = path.join(root, 'dist');
const logo = path.resolve(root, '..', 'nexoLogoApp.png');
const staticAssets = path.join(root, 'assets');
const hlsBundle = path.join(root, 'node_modules/hls.js/dist/hls.min.js');
const hlsLicense = path.join(root, 'node_modules/hls.js/LICENSE');
const csp = "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; connect-src http: https:; img-src 'self' data: http: https: blob:; media-src 'self' http: https: blob:; object-src 'self'; base-uri 'none'; form-action 'none'";

function filesIn(dir) {
  return fs.readdirSync(dir, { withFileTypes: true }).flatMap(entry => {
    const target = path.join(dir, entry.name);
    return entry.isDirectory() ? filesIn(target) : [target];
  }).sort();
}

function allowedOutputFor(platform) {
  if (!['webos', 'tizen'].includes(platform)) throw new Error('Plataforma de salida no admitida.');
  return new Set(['index.html', 'styles.css', 'build-info.json', platform === 'webos' ? 'appinfo.json' : 'config.xml',
    ...['nexoLogoApp.png', 'icon80.png', 'icon130.png', 'icon117.png'].map(file => path.join('assets', file)),
    ...filesIn(path.join(root, 'src')).map(file => path.join('src', path.relative(path.join(root, 'src'), file))),
    ...filesIn(staticAssets).map(file => path.join('assets', path.relative(staticAssets, file))),
    'vendor/hls-1.7.4.min.js', 'vendor/hls-LICENSE.txt']);
}

function build() {
  const check = cp.spawnSync(process.execPath, [path.join(__dirname, 'check.cjs')], { cwd: root, stdio: 'inherit' });
  if (check.status !== 0) throw new Error('No se empaqueta código que no supera npm run check.');
  const pkg = JSON.parse(fs.readFileSync(path.join(root, 'package.json'), 'utf8'));
  const inputs = ['package.json', 'manifests/webos/appinfo.json', 'manifests/tizen/config.xml', 'index.html', 'styles.css', ...filesIn(path.join(root, 'src')).map(file => path.relative(root, file)), ...filesIn(staticAssets).map(file => path.relative(root, file))];
  inputs.forEach(file => { if (!fs.existsSync(path.join(root, file))) throw new Error('Falta ' + file); });
  if (!fs.existsSync(logo)) throw new Error('Falta el logo original: ' + logo);
  const sourceHash = crypto.createHash('sha256');
  for (const file of inputs) { sourceHash.update(file.replace(/\\/g, '/')); sourceHash.update(fs.readFileSync(path.join(root, file))); }
  sourceHash.update(fs.readFileSync(logo));
  sourceHash.update(fs.readFileSync(hlsBundle)); sourceHash.update(fs.readFileSync(hlsLicense));
  const hash = sourceHash.digest('hex');

  // Remove only explicitly known generated files, preserving unknown files
  // with a blocking error. Never recurse-delete a computed directory.
  for (const platform of ['webos', 'tizen']) {
    const out = path.join(dist, platform);
    fs.mkdirSync(path.join(out, 'src'), { recursive: true });
    fs.mkdirSync(path.join(out, 'assets'), { recursive: true });
    fs.mkdirSync(path.join(out, 'vendor'), { recursive: true });
    cleanOutput(out, allowedOutputFor(platform));
    let html = fs.readFileSync(path.join(root, 'index.html'), 'utf8');
    if (!/http-equiv\s*=\s*["']Content-Security-Policy["']/i.test(html)) {
      html = html.replace(/<head([^>]*)>/i, '<head$1>\n  <meta http-equiv="Content-Security-Policy" content="' + csp + '">');
    }
    if (platform === 'tizen') {
      if (html.includes('$WEBAPIS')) throw new Error('index fuente debe ser común; el build inyecta WebAPI sólo Samsung.');
      html = html.replace(/<script\b/i, '<script type="text/javascript" src="$WEBAPIS/webapis/webapis.js"></script>\n  <script');
    }
    fs.writeFileSync(path.join(out, 'index.html'), html);
    fs.copyFileSync(path.join(root, 'styles.css'), path.join(out, 'styles.css'));
    for (const source of filesIn(path.join(root, 'src'))) {
      const target = path.join(out, 'src', path.relative(path.join(root, 'src'), source));
      fs.mkdirSync(path.dirname(target), { recursive: true }); fs.copyFileSync(source, target);
    }
    fs.copyFileSync(logo, path.join(out, 'assets', 'nexoLogoApp.png'));
    for (const asset of filesIn(staticAssets)) { const target = path.join(out, 'assets', path.relative(staticAssets, asset)); fs.mkdirSync(path.dirname(target), { recursive: true }); fs.copyFileSync(asset, target); }
    fs.copyFileSync(hlsBundle, path.join(out, 'vendor/hls-1.7.4.min.js'));
    fs.copyFileSync(hlsLicense, path.join(out, 'vendor/hls-LICENSE.txt'));
    const manifest = platform === 'webos' ? 'appinfo.json' : 'config.xml';
    fs.copyFileSync(path.join(root, 'manifests', platform, manifest), path.join(out, manifest));
    const resize = "from PIL import Image, ImageOps\nimport sys, os\nim = Image.open(sys.argv[1]).convert('RGBA')\nfor n in (80,130,117):\n tile = Image.new('RGBA', (n,n), (5,10,33,255))\n small = ImageOps.contain(im,(n,n),Image.Resampling.LANCZOS)\n tile.alpha_composite(small,((n-small.width)//2,(n-small.height)//2))\n tile.convert('RGB').save(os.path.join(sys.argv[2], 'icon'+str(n)+'.png'))\n";
    const resizeResult = cp.spawnSync(process.env.NEXO_PYTHON || 'python', ['-c', resize, logo, path.join(out, 'assets')], { encoding: 'utf8' });
    if (resizeResult.status !== 0) throw new Error('Se requiere Python 3 + Pillow para reescalar el logo. Instalar Pillow==12.2.0. ' + (resizeResult.stderr || ''));
    fs.writeFileSync(path.join(out, 'build-info.json'), JSON.stringify({ app: pkg.name, version: pkg.version, sourceSha256: hash, target: platform, physicalQualified: false, candidateMinimum: platform === 'webos' ? '1.x (sin mínimo manifest inventado)' : '2.3' }, null, 2) + '\n');
  }
  console.log('Build ' + pkg.version + ' -> dist/webos y dist/tizen. SHA256 fuente ' + hash + '. Validación física pendiente.');
  return { version: pkg.version, sourceSha256: hash };
}
if (require.main === module) {
  try { build(); } catch (error) { console.error(error.message); process.exitCode = 1; }
}
module.exports = { build, root, dist, allowedOutputFor };
