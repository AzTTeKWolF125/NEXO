'use strict';
const http = require('node:http');
const fs = require('node:fs');
const path = require('node:path');
const root = path.resolve(__dirname, '..');
const args = process.argv.slice(2);
const portArg = args.indexOf('--port');
const port = Number(portArg >= 0 ? args[portArg + 1] : process.env.PORT || 8080);
if (!Number.isInteger(port) || port < 1 || port > 65535) throw new Error('Puerto inválido.');
const contentRoot = fs.existsSync(path.join(root, 'dist/webos/index.html')) ? path.join(root, 'dist/webos') : root;
const mime = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8', '.json': 'application/json; charset=utf-8', '.png': 'image/png', '.jpg': 'image/jpeg', '.mp4': 'video/mp4', '.ttf':'font/ttf', '.otf':'font/otf', '.txt':'text/plain; charset=utf-8' };
const server = http.createServer((req, res) => {
  if (req.method !== 'GET' && req.method !== 'HEAD') { res.writeHead(405); res.end(); return; }
  let relative;
  try { relative = decodeURIComponent(new URL(req.url, 'http://127.0.0.1').pathname); } catch (ignore) { res.writeHead(400); res.end(); return; }
  const file = path.resolve(contentRoot, '.' + (relative === '/' ? '/index.html' : relative));
  const inside = path.relative(contentRoot, file);
  if (inside.startsWith('..') || path.isAbsolute(inside) || inside.split(path.sep).some(part => part.startsWith('.')) || (!inside.startsWith('src' + path.sep) && !inside.startsWith('assets' + path.sep) && !inside.startsWith('vendor' + path.sep) && !['index.html', 'styles.css', 'build-info.json', 'appinfo.json'].includes(inside))) {
    res.writeHead(403); res.end(); return;
  }
  fs.stat(file, (err, stat) => {
    if (err || !stat.isFile()) { res.writeHead(404); res.end(); return; }
    res.writeHead(200, { 'Content-Type': mime[path.extname(file)] || 'application/octet-stream', 'Content-Length': stat.size, 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff' });
    if (req.method === 'HEAD') res.end(); else fs.createReadStream(file).pipe(res);
  });
});
if (require.main === module) server.listen(port, '127.0.0.1', () => console.log('Vista PC (no valida TV): http://127.0.0.1:' + port + ' — ' + path.relative(root, contentRoot)));
module.exports = server;
