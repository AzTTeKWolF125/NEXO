"""Read-only IPK/WGT payload verification. Never extracts or runs a package."""
import argparse
import base64
import hashlib
import io
import json
import re
import struct
import tarfile
import zipfile
from datetime import datetime, timezone
from pathlib import Path, PurePosixPath
from urllib.parse import unquote
from xml.etree import ElementTree as ET

ROOT = Path(__file__).resolve().parent.parent
APP_ID = "com.nexo.player.tv"
MAX_BYTES = 64 * 1024 * 1024


def require(condition, message):
    if not condition:
        raise ValueError(message)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def safe_name(name):
    name = name.replace("\\", "/")
    while name.startswith("./"):
        name = name[2:]
    parts = PurePosixPath(name).parts
    require(name and not name.startswith("/") and not re.match(r"^[A-Za-z]:", name)
            and ".." not in parts, "Unsafe archive path")
    return name.rstrip("/")


def read_zip(data):
    result = {}
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        entries = archive.infolist()
        require(len(entries) <= 1024 and sum(e.file_size for e in entries) <= MAX_BYTES, "ZIP budget exceeded")
        for entry in entries:
            name = safe_name(entry.filename)
            require((entry.external_attr >> 16) & 0o170000 != 0o120000, "ZIP symbolic link")
            if entry.is_dir():
                continue
            require(name not in result and entry.file_size <= 16 * 1024 * 1024, "ZIP duplicate or oversized file")
            result[name] = archive.read(entry)
    return result


def read_tar(data):
    result, total = {}, 0
    with tarfile.open(fileobj=io.BytesIO(data), mode="r:*") as archive:
        for index, entry in enumerate(archive):
            require(index < 1024, "TAR member budget exceeded")
            name = safe_name(entry.name)
            if entry.isdir():
                continue
            total += entry.size
            require(entry.isfile() and entry.size <= 16 * 1024 * 1024 and total <= MAX_BYTES,
                    "TAR link, special file or size budget exceeded")
            require(name not in result, "Duplicate TAR file")
            result[name] = archive.extractfile(entry).read()
    return result


def read_ar(data):
    require(data.startswith(b"!<arch>\n") and len(data) <= MAX_BYTES, "Invalid IPK/ar envelope")
    result, position = {}, 8
    while position < len(data):
        require(position + 60 <= len(data), "Truncated ar header")
        header = data[position:position + 60]
        require(header[58:60] == b"`\n", "Invalid ar header")
        name = safe_name(header[:16].decode("ascii").strip().rstrip("/"))
        size = int(header[48:58].decode("ascii").strip())
        position += 60
        require(0 <= size <= MAX_BYTES and position + size <= len(data) and name not in result, "Invalid ar member")
        result[name] = data[position:position + size]
        position += size + size % 2
    require(set(result) == {"debian-binary", "control.tar.gz", "data.tar.gz"}
            and result["debian-binary"] == b"2.0\n", "Unexpected IPK outer members")
    return result


def current_source_hash():
    def files(directory):
        return sorted((p for p in directory.rglob("*") if p.is_file()), key=lambda p: str(p))
    inputs = [ROOT / p for p in ["package.json", "manifests/webos/appinfo.json", "manifests/tizen/config.xml", "index.html", "styles.css"]]
    inputs += files(ROOT / "src") + files(ROOT / "assets")
    value = hashlib.sha256()
    for file in inputs:
        require(not file.is_symlink(), "Source link rejected")
        value.update(file.relative_to(ROOT).as_posix().encode())
        value.update(file.read_bytes())
    for file in [ROOT.parent / "nexoLogoApp.png", ROOT / "node_modules/hls.js/dist/hls.min.js", ROOT / "node_modules/hls.js/LICENSE"]:
        value.update(file.read_bytes())
    return value.hexdigest()


def expected_files(platform):
    files = {p.relative_to(ROOT / "src").as_posix(): p for p in (ROOT / "src").rglob("*") if p.is_file()}
    expected = {"src/" + name: p.read_bytes() for name, p in files.items()}
    expected.update({"assets/" + p.relative_to(ROOT / "assets").as_posix(): p.read_bytes()
                     for p in (ROOT / "assets").rglob("*") if p.is_file()})
    manifest = "appinfo.json" if platform == "webos" else "config.xml"
    expected[manifest] = (ROOT / "manifests" / platform / manifest).read_bytes()
    expected["styles.css"] = (ROOT / "styles.css").read_bytes()
    expected["assets/nexoLogoApp.png"] = (ROOT.parent / "nexoLogoApp.png").read_bytes()
    expected["vendor/hls-1.7.4.min.js"] = (ROOT / "node_modules/hls.js/dist/hls.min.js").read_bytes()
    expected["vendor/hls-LICENSE.txt"] = (ROOT / "node_modules/hls.js/LICENSE").read_bytes()
    build_source = (ROOT / "tools/build.cjs").read_text(encoding="utf-8")
    csp = re.search(r'const csp = "([^"]+)";', build_source).group(1)
    html = (ROOT / "index.html").read_bytes().decode("utf-8")
    if not re.search(r'http-equiv\s*=\s*["\']Content-Security-Policy["\']', html, re.I):
        html = re.sub(r"<head([^>]*)>", lambda m: m.group(0) + '\n  <meta http-equiv="Content-Security-Policy" content="' + csp + '">', html, count=1, flags=re.I)
    if platform == "tizen":
        require("$WEBAPIS" not in html, "Native Samsung bootstrap leaked into common source")
        html = re.sub(r"<script\b", '<script type="text/javascript" src="$WEBAPIS/webapis/webapis.js"></script>\n  <script', html, count=1, flags=re.I)
    expected["index.html"] = html.encode("utf-8")
    return expected


def verify_payload(files, platform, version, source_hash):
    expected = expected_files(platform)
    generated = {"build-info.json", "assets/icon80.png", "assets/icon130.png", "assets/icon117.png"}
    require(set(files) == set(expected) | generated, platform + " unexpected/missing payload file (including QA probes or private files)")
    for name, data in expected.items():
        require(files[name] == data, platform + " payload differs from current source: " + name)
    for name, data in files.items():
        require(not re.search(br"-----BEGIN [A-Z ]*PRIVATE KEY-----", data), "Private key content detected")
        target = ROOT / "dist" / platform / name
        require(target.is_file() and target.read_bytes() == data, platform + " package differs from dist: " + name)
    info = json.loads(files["build-info.json"])
    require(info["version"] == version and info["sourceSha256"] == source_hash
            and info["physicalQualified"] is False and info["target"] == platform, "Stale or invalid build-info")
    for size in [80, 130, 117]:
        png = files[f"assets/icon{size}.png"]
        require(png[:8] == b"\x89PNG\r\n\x1a\n" and struct.unpack(">II", png[16:24]) == (size, size), "Incorrect icon dimensions")
    if platform == "webos":
        manifest = json.loads(files["appinfo.json"])
        require(manifest["version"] == version and manifest["id"] == APP_ID, "Incorrect webOS manifest")
    else:
        manifest = ET.fromstring(files["config.xml"])
        application = manifest.find("{http://tizen.org/ns/widgets}application")
        require(manifest.attrib["version"] == version and application.attrib["required_version"] == "2.3"
                and application.attrib["id"] == "NexoPlayTv.NEXO", "Incorrect Tizen manifest")
        features = manifest.findall("{http://www.w3.org/ns/widgets}feature")
        require(sum(node.attrib.get("name") == "http://tizen.org/feature/screen.size.all" for node in features) == 1,
                "Missing or duplicate Samsung screen-size feature")
        ime = [node for node in manifest.findall("{http://tizen.org/ns/widgets}metadata")
               if node.attrib.get("key") == "http://samsung.com/tv/metadata/use.ime"]
        require(not ime or (len(ime) == 1 and ime[0].attrib.get("value") == "true"), "Tizen native IME must be enabled")
    return len(files)


def verify_signature_references(data, files, required_names=None):
    require(len(data) < 2 * 1024 * 1024 and b"<!DOCTYPE" not in data.upper() and b"<!ENTITY" not in data.upper(), "Unsafe signature XML")
    tree, checked, seen = ET.fromstring(data), 0, set()
    for reference in tree.iter("{http://www.w3.org/2000/09/xmldsig#}Reference"):
        uri = reference.attrib.get("URI", "")
        if uri.startswith("#"):
            continue  # Internal XML canonicalization is delegated to the SDK.
        name = safe_name(unquote(uri))
        require(name in files and name not in seen, "Signature references an absent or duplicate file")
        seen.add(name)
        method = reference.find("{http://www.w3.org/2000/09/xmldsig#}DigestMethod").attrib["Algorithm"]
        algorithm = {"http://www.w3.org/2000/09/xmldsig#sha1": "sha1", "http://www.w3.org/2001/04/xmlenc#sha256": "sha256", "http://www.w3.org/2001/04/xmlenc#sha512": "sha512"}.get(method)
        require(algorithm, "Unknown payload digest algorithm")
        claimed = reference.findtext("{http://www.w3.org/2000/09/xmldsig#}DigestValue")
        require(hashlib.new(algorithm, files[name]).digest() == base64.b64decode(claimed), "Signature payload digest mismatch")
        checked += 1
    require(checked > 0, "Signature has no payload references")
    if required_names is not None:
        require(seen == required_names, "Incomplete signature payload references")
    return checked


def read_webos(ipk, version):
    envelope = read_ar(ipk.read_bytes())
    control = read_tar(envelope["control.tar.gz"])
    require(set(control) == {"control"} and re.search(rb"(?m)^Version: " + re.escape(version.encode()) + rb"\r?$", control["control"]), "Incorrect IPK control metadata")
    ipk_data = read_tar(envelope["data.tar.gz"])
    prefix = f"usr/palm/applications/{APP_ID}/"
    metadata_name = f"usr/palm/packages/{APP_ID}/packageinfo.json"
    require(metadata_name in ipk_data and all(name.startswith(prefix) or name == metadata_name for name in ipk_data), "Unexpected files outside the IPK application")
    return {name[len(prefix):]: data for name, data in ipk_data.items() if name.startswith(prefix)}


def read_tizen(wgt, source_zip):
    tizen = read_zip(wgt.read_bytes())
    signatures = {name: tizen.pop(name) for name in ["author-signature.xml", "signature1.xml"]}
    signed = dict(tizen, **signatures)
    reference_counts = {name: verify_signature_references(data, signed, set(tizen) | ({"author-signature.xml"} if name == "signature1.xml" else set()))
                        for name, data in signatures.items()}
    unsigned = read_zip(source_zip.read_bytes())
    require(all(name.startswith("tizen/") for name in unsigned), "Unexpected source ZIP root")
    unsigned = {name[len("tizen/"):]: data for name, data in unsigned.items()}
    require(unsigned == tizen, "Unsigned source differs from the signed WGT payload")
    return tizen, reference_counts


def verify(version, platform="all"):
    require(json.loads((ROOT / "package.json").read_text())["version"] == version, "Requested version differs from source")
    source_hash, packages = current_source_hash(), ROOT / "packages"
    ipk = packages / f"{APP_ID}_{version}_all.ipk"
    wgt = packages / ("NEXO_TV_" + version.replace(".", "_") + ".wgt")
    source_zip = packages / "soporte" / "nexo-tizen-source-UNSIGNED.zip"
    installers = ([ipk] if platform != "tizen" else []) + ([wgt] if platform != "webos" else [])
    files = installers + ([source_zip] if wgt in installers else [])
    for file in files:
        require(file.is_file() and file.stat().st_size <= MAX_BYTES, "Missing or oversized package: " + file.name)
    counts, tizen_checks = {}, {}
    if ipk in installers:
        counts["webos"] = verify_payload(read_webos(ipk, version), "webos", version, source_hash)
    if wgt in installers:
        payload, references = read_tizen(wgt, source_zip)
        counts["tizen"] = verify_payload(payload, "tizen", version, source_hash)
        tizen_checks = {"unsignedSourceMatchesWgt": True, "signaturePayloadDigestCounts": references,
                        "cryptographicSignatureVerified": False, "certificateAndDuidTrustVerified": False}
    build_report = json.loads((packages / "build-report.json").read_text(encoding="utf-8-sig"))
    for file in installers:
        require(any(item.get("file") == file.name and item.get("sha256", "").lower() == digest(file.read_bytes())
                    for item in build_report["results"]), "SDK build-report hash mismatch")
    return {"generatedUtc": datetime.now(timezone.utc).isoformat(), "version": version, "sourceSha256": source_hash,
            "result": "passed", "payloadFileCounts": counts, "archiveCopiesMatchCurrentSourceAndDist": True,
            "privateKeysAndUnexpectedFilesAbsent": True, "iconsCorrectSize": True, "physicalTVTested": False,
            **tizen_checks,
            "files": [{"file": file.relative_to(packages).as_posix(), "sha256": digest(file.read_bytes())} for file in files]}


def self_test():
    # In-memory fixtures only; no dist/build/package writes.
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w") as archive:
        archive.writestr("src/app.js", b"safe")
    assert read_zip(buffer.getvalue()) == {"src/app.js": b"safe"}
    for name in ["../outside", "C:/outside", "/outside"]:
        try:
            safe_name(name)
        except ValueError:
            pass
        else:
            raise AssertionError("Unsafe path accepted")
    try:
        read_ar(b"!<arch>\ntruncated")
    except ValueError:
        pass
    else:
        raise AssertionError("Truncated IPK accepted")
    print("Archive verifier self-test passed; no extraction or filesystem writes.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--version", default=json.loads((ROOT / "package.json").read_text(encoding="utf-8"))["version"])
    parser.add_argument("--platform", choices=["all", "webos", "tizen"], default="all")
    parser.add_argument("--output")
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        self_test()
    else:
        default_report = "content-verification.json" if args.platform == "all" else f"{args.platform}-content-verification.json"
        output = (ROOT / (args.output or "packages/" + default_report)).resolve()
        require(output.is_relative_to(ROOT / "packages"), "Report must remain inside packages")
        try:
            result = verify(args.version, args.platform)
        except (ValueError, OSError, KeyError, zipfile.BadZipFile, tarfile.TarError, ET.ParseError) as error:
            result = {"result": "failed", "reason": str(error), "physicalTVTested": False}
        output.write_text(json.dumps(result, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        print(json.dumps(result, ensure_ascii=False))
        raise SystemExit(0 if result["result"] == "passed" else 1)
