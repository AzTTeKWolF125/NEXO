"""One-file, reversible server maintenance; never scans or rewrites the library.

Run as root on the authorized media server. FFmpeg itself runs as xui.
Prepare validates an unpublished copy; publish is a separate explicit action.
No passwords or server credentials are stored in this script.
"""
import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import pwd
import shutil
import subprocess
import time

SOURCE = Path("/mnt/disco2/Series/Jojo's Bizarre Adventure/Temporada 6/S06E02.mkv")
WORK = Path('/mnt/disco2/.nexo-transcodes/jojo-s06e02-20261001')
BACKUP = WORK / 'S06E02.original-hi10.mkv'
READY = WORK / 'S06E02.compatible-validated.mkv'
REPORT = WORK / 'report.json'
FFMPEG = '/home/xui/bin/ffmpeg_bin/4.4/ffmpeg'
FFPROBE = '/home/xui/bin/ffmpeg_bin/4.4/ffprobe'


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
    raw = subprocess.check_output([
        'runuser', '-u', 'xui', '--', FFPROBE, '-v', 'error',
        '-show_streams', '-show_format', '-show_chapters', '-of', 'json', str(path),
    ])
    return json.loads(raw)


def ffmpeg(args, log_name):
    with (WORK / log_name).open('xb') as log:
        subprocess.run([
            'runuser', '-u', 'xui', '--', FFMPEG, '-hide_banner', '-nostdin',
            '-n', *args,
        ], stdout=log, stderr=log, check=True)


def settings():
    return [
        '-map', '0', '-map_metadata', '0', '-map_chapters', '0', '-c', 'copy',
        '-c:v:0', 'libx264', '-preset', 'medium', '-crf', '16',
        '-profile:v:0', 'high', '-level:v:0', '4.1', '-pix_fmt', 'yuv420p',
        '-vf', 'scale=iw:ih:flags=bicubic+accurate_rnd:sws_dither=ed,format=yuv420p',
        '-threads:v:0', '6', '-filter_threads', '1',
        '-refs:v:0', '3', '-bf:v:0', '3', '-g:v:0', '48',
        '-maxrate:v:0', '12M', '-bufsize:v:0', '24M',
        '-color_range', 'tv', '-colorspace', 'bt709',
        '-color_trc', 'bt709', '-color_primaries', 'bt709',
    ]


def prepare():
    assert not REPORT.exists(), 'Existing job: inspect instead of overwriting.'
    assert SOURCE.is_file() and not SOURCE.is_symlink()
    assert SOURCE.resolve() == SOURCE and SOURCE.stat().st_size > 1000000
    assert shutil.disk_usage(WORK).free > 10 * 1024**3, 'Need 10 GiB free.'
    src = probe(SOURCE)
    video = [s for s in src['streams'] if s['codec_type'] == 'video']
    assert len(video) == 1 and video[0]['codec_name'] == 'h264'
    assert video[0]['pix_fmt'] == 'yuv420p10le'
    assert (video[0]['width'], video[0]['height']) == (1920, 1080)
    assert video[0]['r_frame_rate'] == '24/1'
    stat = SOURCE.stat()
    source_hash = digest(SOURCE)
    report = dict(status='backing_up', started=time.time(), source=str(SOURCE),
                  source_sha256=source_hash, source_probe=src,
                  source_stat={'size': stat.st_size, 'mtime_ns': stat.st_mtime_ns,
                               'uid': stat.st_uid, 'gid': stat.st_gid, 'mode': stat.st_mode & 0o777},
                  video_settings=settings(), original_audio='bitstream copy',
                  quality_note='10-bit to 8-bit is not lossless; 1080p/24 retained, CRF 16.')
    save(report)
    assert not BACKUP.exists()
    shutil.copy2(SOURCE, BACKUP)
    assert digest(BACKUP) == source_hash, 'Backup mismatch.'
    report['status'] = 'encoding_sample'
    save(report)
    ffmpeg(['-ss', '300', '-threads', '2', '-i', str(BACKUP), '-t', '30',
            *settings(), str(WORK / 'compatibility-sample.mkv')], 'sample.log')
    sample = probe(WORK / 'compatibility-sample.mkv')
    assert sample['streams'][0]['pix_fmt'] == 'yuv420p'
    report['status'] = 'encoding_full'
    save(report)
    partial = WORK / 'S06E02.encoding.mkv'
    ffmpeg(['-threads', '2', '-i', str(BACKUP), *settings(),
            '-progress', str(WORK / 'progress.txt'), '-nostats', str(partial)], 'encode.log')
    dst = probe(partial)
    encoded = [s for s in dst['streams'] if s['codec_type'] == 'video'][0]
    assert encoded['codec_name'] == 'h264' and encoded['pix_fmt'] == 'yuv420p'
    assert encoded['level'] <= 41
    assert (encoded['width'], encoded['height'], encoded['r_frame_rate']) == (1920, 1080, '24/1')
    assert len(src['streams']) == len(dst['streams']), 'Streams were lost.'
    assert len(src.get('chapters', [])) == len(dst.get('chapters', [])), 'Chapters were lost.'
    assert abs(float(src['format']['duration']) - float(dst['format']['duration'])) < 0.2
    report['status'] = 'validating_full_decode'
    save(report)
    ffmpeg(['-v', 'error', '-xerror', '-err_detect', 'explode', '-threads', '2',
            '-i', str(partial), '-map', '0:v:0', '-map', '0:a?', '-f', 'null', '-'], 'decode.log')
    assert (WORK / 'decode.log').stat().st_size == 0, 'Inspect decode warnings before publishing.'
    report['status'] = 'validating_quality_samples'
    save(report)
    for second in (300, 750, 1200):
        # Compare to the same 8-bit/dither conversion, independently of compression.
        graph = ('[0:v]setpts=PTS-STARTPTS,format=yuv420p[a];'
                 '[1:v]scale=iw:ih:flags=bicubic+accurate_rnd:sws_dither=ed,'
                 'format=yuv420p,setpts=PTS-STARTPTS[b];[a][b]ssim')
        ffmpeg(['-ss', str(second), '-threads', '2', '-i', str(partial),
                '-ss', str(second), '-threads', '2', '-i', str(BACKUP),
                '-filter_complex_threads', '1', '-lavfi', graph, '-an',
                '-t', '10', '-f', 'null', '-'], f'ssim_{second}.log')
    assert digest(SOURCE) == source_hash, 'Source changed while encoding; do not replace.'
    os.replace(partial, READY)
    report.update(status='validated_not_published', output_probe=dst,
                  output_sha256=digest(READY), prepared_at=time.time())
    save(report)


def publish():
    report = json.loads(REPORT.read_text())
    assert report['status'] == 'validated_not_published'
    assert SOURCE.resolve() == SOURCE and not SOURCE.is_symlink()
    assert digest(SOURCE) == report['source_sha256'], 'Live source changed.'
    assert digest(BACKUP) == report['source_sha256'], 'Backup changed.'
    assert digest(READY) == report['output_sha256'], 'Validated output changed.'
    assert SOURCE.stat().st_dev == READY.stat().st_dev, 'Atomic replace requires same filesystem.'
    stat = report['source_stat']
    os.chown(READY, stat['uid'], stat['gid'])
    os.chmod(READY, stat['mode'])
    with READY.open('rb') as stream:
        os.fsync(stream.fileno())
    # Existing open readers retain the old inode; new requests get the validated file.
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
    assert os.geteuid() == 0, 'Run script as root; FFmpeg drops to xui.'
    WORK.mkdir(parents=True, exist_ok=True)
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
