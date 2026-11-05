"""Authorized, one-file AV1 compatibility conversion on the media server.

Keeps a hash-verified original outside the catalog. Publishes only after
decoding the whole new file, checking frames/tracks and inspecting quality.
"""
import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import pwd
import re
import shutil
import subprocess
import time

SOURCE = Path('/mnt/disco2/Series/Los diarios de la boticaria/Temporada 3/S03E01.mp4')
WORK = Path('/mnt/disco2/.nexo-transcodes/boticaria-s03e01-20261002')
BACKUP = WORK / 'S03E01.original-av1.mp4'
READY = WORK / 'S03E01.compatible-validated.mp4'
REPORT = WORK / 'report.json'
FFMPEG = '/home/xui/bin/ffmpeg_bin/4.4/ffmpeg'
FFPROBE = '/home/xui/bin/ffmpeg_bin/4.4/ffprobe'


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def digest(path):
    h = hashlib.sha256()
    with path.open('rb') as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b''):
            h.update(block)
    return h.hexdigest()


def save(report):
    tmp = REPORT.with_suffix('.tmp')
    tmp.write_text(json.dumps(report, indent=2), encoding='utf-8')
    os.replace(tmp, REPORT)
    print(json.dumps({'status': report['status'], 'work': str(WORK)}), flush=True)


def probe(path):
    return json.loads(subprocess.check_output([
        'runuser', '-u', 'xui', '--', FFPROBE, '-v', 'error',
        '-show_streams', '-show_format', '-show_chapters', '-of', 'json', str(path),
    ]))


def ffmpeg(args, log_name):
    with (WORK / log_name).open('xb') as log:
        subprocess.run(['runuser', '-u', 'xui', '--', FFMPEG,
                        '-hide_banner', '-nostdin', '-n', *args],
                       stdout=log, stderr=log, check=True)


def settings():
    return [
        '-map', '0', '-map_metadata', '0', '-map_chapters', '0', '-c', 'copy',
        '-c:v:0', 'libx264', '-preset', 'medium', '-crf', '16',
        '-profile:v:0', 'high', '-level:v:0', '4.0', '-pix_fmt', 'yuv420p',
        '-vf', 'scale=iw:ih:flags=bicubic+accurate_rnd:sws_dither=ed,format=yuv420p',
        '-threads:v:0', '10', '-filter_threads', '1', '-refs:v:0', '3',
        '-bf:v:0', '3', '-g:v:0', '48', '-maxrate:v:0', '12M', '-bufsize:v:0', '24M',
        '-color_range', 'tv', '-colorspace', 'bt709', '-color_trc', 'bt709',
        '-color_primaries', 'bt709', '-movflags', '+faststart',
    ]


def prepare():
    require(not REPORT.exists(), 'Existing job; inspect instead of overwriting.')
    require(SOURCE.is_file() and SOURCE.resolve() == SOURCE and not SOURCE.is_symlink(), 'Unexpected source.')
    require(shutil.disk_usage(WORK).free > 10 * 1024**3, 'Need 10 GiB free.')
    src = probe(SOURCE)
    video = [s for s in src['streams'] if s['codec_type'] == 'video']
    require(len(video) == 1 and video[0]['codec_name'] == 'av1', 'Unexpected video codec.')
    require(video[0]['pix_fmt'] == 'yuv420p10le', 'Unexpected pixel format.')
    require((video[0]['width'], video[0]['height'], video[0]['r_frame_rate']) == (1920, 1080, '24/1'), 'Unexpected dimensions/fps.')
    require(video[0]['color_transfer'] == 'bt709', 'Different transfer function requires separate handling.')
    stat = SOURCE.stat()
    report = dict(status='backing_up', started=time.time(), source=str(SOURCE),
                  source_sha256=digest(SOURCE), source_probe=src,
                  source_stat={'size': stat.st_size, 'mtime_ns': stat.st_mtime_ns,
                               'uid': stat.st_uid, 'gid': stat.st_gid, 'mode': stat.st_mode & 0o777},
                  video_settings=settings(), original_audio='bitstream copy',
                  quality_note='AV1 10-bit to H.264 8-bit is not lossless; resolution/fps retained, CRF 16.')
    save(report)
    require(not BACKUP.exists(), 'Backup already exists.')
    shutil.copy2(SOURCE, BACKUP)
    require(digest(BACKUP) == report['source_sha256'], 'Backup mismatch.')
    report['status'] = 'encoding_sample'
    save(report)
    ffmpeg(['-ss', '300', '-c:v', 'libaom-av1', '-threads', '4', '-i', str(BACKUP),
            '-t', '15', *settings(), str(WORK / 'compatibility-sample.mp4')], 'sample.log')
    require(probe(WORK / 'compatibility-sample.mp4')['streams'][0]['pix_fmt'] == 'yuv420p', 'Sample failed.')
    report['status'] = 'encoding_full'
    save(report)
    partial = WORK / 'S03E01.encoding.mp4'
    ffmpeg(['-c:v', 'libaom-av1', '-threads', '4', '-i', str(BACKUP),
            *settings(), '-stats', str(partial)], 'encode.log')
    dst = probe(partial)
    encoded = [s for s in dst['streams'] if s['codec_type'] == 'video'][0]
    require(encoded['codec_name'] == 'h264' and encoded['pix_fmt'] == 'yuv420p' and encoded['level'] == 40, 'Output codec mismatch.')
    require((encoded['width'], encoded['height'], encoded['r_frame_rate']) == (1920, 1080, '24/1'), 'Dimensions/fps changed.')
    require(encoded.get('nb_frames') == video[0].get('nb_frames') and int(encoded['nb_frames']) > 0, 'Frame count changed.')
    require(len(src['streams']) == len(dst['streams']), 'Stream count changed.')
    require(len(src.get('chapters', [])) == len(dst.get('chapters', [])), 'Chapters changed.')
    require(abs(float(src['format']['duration']) - float(dst['format']['duration'])) < 0.2, 'Duration changed.')
    report['status'] = 'validating_full_decode'
    save(report)
    ffmpeg(['-v', 'error', '-xerror', '-err_detect', 'explode', '-threads', '4',
            '-i', str(partial), '-map', '0:v:0', '-map', '0:a?', '-f', 'null', '-'], 'decode.log')
    require((WORK / 'decode.log').stat().st_size == 0, 'Inspect decoding errors before publishing.')
    report['status'] = 'validating_quality_samples'
    save(report)
    scores = {}
    for second in (300, 750, 1200):
        graph = ('[0:v]setpts=PTS-STARTPTS,format=yuv420p[a];'
                 '[1:v]scale=iw:ih:flags=bicubic+accurate_rnd:sws_dither=ed,'
                 'format=yuv420p,setpts=PTS-STARTPTS[b];[a][b]ssim')
        log_name = f'ssim_{second}.log'
        ffmpeg(['-ss', str(second), '-threads', '2', '-i', str(partial),
                '-ss', str(second), '-c:v', 'libaom-av1', '-threads', '4', '-i', str(BACKUP),
                '-filter_complex_threads', '1', '-lavfi', graph, '-an',
                '-t', '10', '-f', 'null', '-'], log_name)
        found = re.search(r'All:([0-9.]+)', (WORK / log_name).read_text(errors='replace'))
        require(found is not None, 'No SSIM result; inspect comparison.')
        scores[str(second)] = float(found.group(1))
        require(scores[str(second)] >= 0.97, 'Quality/alignment below expected; inspect before publishing.')
    # Hash decoded audio samples to verify packet-copy retained audible data.
    hashes = []
    for label, path in [('original', BACKUP), ('new', partial)]:
        log_name = f'audio_{label}.log'
        ffmpeg(['-v', 'error', '-i', str(path), '-map', '0:a:0', '-vn',
                '-c:a', 'pcm_s16le', '-f', 'hash', '-hash', 'sha256', '-'], log_name)
        hashes.append((WORK / log_name).read_text().strip())
    require(hashes[0].startswith('SHA256=') and hashes[0] == hashes[1], 'Audio samples changed.')
    require(digest(SOURCE) == report['source_sha256'], 'Source changed during encoding.')
    os.replace(partial, READY)
    report.update(status='validated_not_published', output_probe=dst,
                  output_sha256=digest(READY), ssim_samples=scores, audio_pcm_hash=hashes[0], prepared_at=time.time())
    save(report)


def publish():
    report = json.loads(REPORT.read_text())
    require(report['status'] == 'validated_not_published', 'Output is not validated.')
    require(SOURCE.resolve() == SOURCE and not SOURCE.is_symlink(), 'Unexpected active path.')
    require(digest(SOURCE) == report['source_sha256'], 'Live source changed.')
    require(digest(BACKUP) == report['source_sha256'], 'Backup changed.')
    require(digest(READY) == report['output_sha256'], 'Output changed.')
    require(SOURCE.stat().st_dev == READY.stat().st_dev, 'Different filesystems.')
    stat = report['source_stat']
    os.chown(READY, stat['uid'], stat['gid'])
    os.chmod(READY, stat['mode'])
    with READY.open('rb') as stream:
        os.fsync(stream.fileno())
    os.replace(READY, SOURCE)
    for directory in (SOURCE.parent, WORK):
        fd = os.open(directory, os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(fd)
        finally:
            os.close(fd)
    report.update(status='published', published_at=time.time())
    save(report)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('action', choices=['prepare', 'publish'])
    args = parser.parse_args()
    require(os.geteuid() == 0, 'Run as root; FFmpeg drops to xui.')
    WORK.mkdir(parents=True, exist_ok=True)
    require(WORK.resolve() == WORK and not WORK.is_symlink(), 'Unexpected working path.')
    user = pwd.getpwnam('xui')
    os.chown(WORK, user.pw_uid, user.pw_gid)
    os.chmod(WORK, 0o755)
    with (WORK / 'job.lock').open('a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if args.action == 'prepare':
            prepare()
        else:
            publish()


if __name__ == '__main__':
    main()
