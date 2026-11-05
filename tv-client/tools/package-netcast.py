"""Create a separate LG NetCast 4.0/4.5 QA candidate from the shared TV app."""

import hashlib
import json
from pathlib import Path
import re
import subprocess
import tempfile
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo


ROOT = Path(__file__).resolve().parents[1]
MANIFEST = ROOT / "manifests" / "netcast"
OUTPUT = ROOT / "packages" / "NetCast-pruebas"
BOOTSTRAP = "netcast.js"
SOURCE_FILES = ("runtime", "services", "player", "app")


def make_package(output_dir=OUTPUT):
    subprocess.run(["node", "tools/check.cjs"], cwd=ROOT, check=True)
    subprocess.run(
        ["node", "-e", "require('acorn').parse(require('node:fs').readFileSync(process.argv[1], 'utf8'), {ecmaVersion: 5})",
         str(MANIFEST / "bootstrap.js")],
        cwd=ROOT, check=True,
    )
    version = json.loads((ROOT / "package.json").read_text(encoding="utf-8"))["version"]
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version):
        raise ValueError("Versión del cliente inválida")
    html = (ROOT / "index.html").read_text(encoding="utf-8")
    runtime_script = '<script src="src/runtime.js"></script>'
    if html.count(runtime_script) != 1:
        raise ValueError("Falta la entrada única del runtime compartido")
    html = html.replace(runtime_script, runtime_script + '\n  <script src="' + BOOTSTRAP + '"></script>')
    html = html.replace('<meta charset="utf-8">', '<meta http-equiv="Content-Type" content="text/html; charset=utf-8">')
    html = html.replace(
        "</head>",
        '  <meta http-equiv="Content-Security-Policy" content="default-src \'self\'; script-src \'self\'; '
        "style-src 'self' 'unsafe-inline'; connect-src http: https:; img-src 'self' data: http: https: blob:; "
        'media-src \'self\' http: https: blob:; object-src \'none\'; base-uri \'none\'; form-action \'none\'">\n</head>',
    )
    files = {
        "index.html": html.encode("utf-8"),
        "styles.css": (ROOT / "styles.css").read_bytes() + b"\n* { -webkit-box-sizing: border-box; }\n",
        "lgconfig.xml": (MANIFEST / "lgconfig.xml").read_bytes(),
        BOOTSTRAP: (MANIFEST / "bootstrap.js").read_bytes(),
        "assets/nexoLogoApp.png": (ROOT.parent / "nexoLogoApp.png").read_bytes(),
    }
    for source in SOURCE_FILES:
        name = f"src/{source}.js"
        files[name] = (ROOT / name).read_bytes()
    for dirname in ("fonts", "demo"):
        for asset in sorted((ROOT / "assets" / dirname).iterdir()):
            if asset.is_file() and asset.suffix in {".ttf", ".otf", ".txt", ".jpg", ".mp4"}:
                files[asset.relative_to(ROOT).as_posix()] = asset.read_bytes()
    # The shared HTML5 engine only requests hls.js when MSE is available.
    files["vendor/hls-1.7.4.min.js"] = (ROOT / "node_modules/hls.js/dist/hls.min.js").read_bytes()
    files["vendor/hls-LICENSE.txt"] = (ROOT / "node_modules/hls.js/LICENSE").read_bytes()
    files["build-info.json"] = json.dumps({
        "version": version, "target": "netcast-4.0-4.5", "physicalQualified": False, "storeAccepted": False
    }).encode("utf-8")

    output_dir.mkdir(parents=True, exist_ok=True)
    output = output_dir / f"NEXO-NetCast-{version}-PRUEBAS.zip"
    with tempfile.TemporaryDirectory(dir=output_dir) as staging:
        archive_path = Path(staging) / output.name
        with ZipFile(archive_path, "w", ZIP_DEFLATED) as archive:
            for name, content in sorted(files.items()):
                archive.writestr(ZipInfo(name), content, compress_type=ZIP_DEFLATED)
        with ZipFile(archive_path) as archive:
            if archive.testzip() or set(archive.namelist()) != set(files):
                raise ValueError("ZIP NetCast inválido")
        archive_path.replace(output)
    print(f"NetCast 4.0/4.5 · pruebas · {output}")
    print(f"SHA-256 {hashlib.sha256(output.read_bytes()).hexdigest()}")
    return output


if __name__ == "__main__":
    make_package()
