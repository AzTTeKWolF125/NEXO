"""Generate original synthetic MJPEG/AVI and artwork with bundled Pillow.

No network or encoder installation. All output belongs to the QA directory.
"""
import argparse
import io
from pathlib import Path
import struct

from PIL import Image, ImageDraw, ImageFont


def chunk(tag, payload):
    return tag + struct.pack('<I', len(payload)) + payload + (b'\0' if len(payload) & 1 else b'')


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--output', default='.tmp/desktop_qa/synthetic.avi')
    args = parser.parse_args()
    target = Path(args.output).resolve()
    target.parent.mkdir(parents=True, exist_ok=True)
    width, height, fps, seconds = 480, 270, 15, 12
    font_path = Path('C:/Windows/Fonts/segoeuib.ttf')
    font = ImageFont.truetype(str(font_path), 24) if font_path.exists() else ImageFont.load_default()
    frames = []
    for index in range(fps * seconds):
        image = Image.new('RGB', (width, height), '#0a0d14')
        draw = ImageDraw.Draw(image)
        for x in range(0, width, 30):
            draw.line((x, 0, x, height), fill='#142637')
        for y in range(0, height, 30):
            draw.line((0, y, width, y), fill='#142637')
        x = 20 + (index * 4) % 380
        draw.rounded_rectangle((x, 120, x + 70, 190), radius=12, fill='#00e5ff')
        draw.text((24, 20), 'NEXO  /  QA LOCAL', font=font, fill='white')
        draw.text((24, 58), f'VIDEO SINTETICO   {index / fps:04.1f} s', font=font, fill='#00e5ff')
        draw.text((24, 218), 'SIN RED EXTERNA', font=font, fill='white')
        data = io.BytesIO()
        image.save(data, 'JPEG', quality=85)
        frames.append(data.getvalue())
    maximum = max(map(len, frames))
    avih = struct.pack('<14I', 1_000_000 // fps, maximum * fps, 0, 0x10,
                       len(frames), 0, 1, maximum, width, height, 0, 0, 0, 0)
    strh = struct.pack('<4s4sIHH8I4h', b'vids', b'MJPG', 0, 0, 0,
                       0, 1, fps, 0, len(frames), maximum, 0xffffffff, 0,
                       0, 0, width, height)
    strf = struct.pack('<IiiHH4sIiiII', 40, width, height, 1, 24,
                       b'MJPG', width * height * 3, 0, 0, 0, 0)
    header = chunk(b'LIST', b'hdrl' + chunk(b'avih', avih) +
                   chunk(b'LIST', b'strl' + chunk(b'strh', strh) + chunk(b'strf', strf)))
    movie = bytearray(b'movi')
    index_entries = bytearray()
    for frame in frames:
        index_entries += struct.pack('<4sIII', b'00dc', 0x10, len(movie), len(frame))
        movie += chunk(b'00dc', frame)
    body = b'AVI ' + header + chunk(b'LIST', movie) + chunk(b'idx1', index_entries)
    target.write_bytes(b'RIFF' + struct.pack('<I', len(body)) + body)
    # Validate every compressed frame independently before the player QA.
    for frame in frames:
        with Image.open(io.BytesIO(frame)) as image:
            image.verify()
    poster = Image.new('RGB', (360, 540), '#101d30')
    draw = ImageDraw.Draw(poster)
    draw.rounded_rectangle((22, 22, 338, 518), radius=24, outline='#00e5ff', width=3)
    draw.text((45, 110), 'NEXO', font=font, fill='white')
    draw.text((45, 165), 'QA LOCAL', font=font, fill='#00e5ff')
    draw.text((45, 320), 'DATOS DE', font=font, fill='white')
    draw.text((45, 365), 'EJEMPLO', font=font, fill='white')
    poster.save(target.parent / 'poster.png')
    backdrop = Image.new('RGB', (1280, 720), '#0a1524')
    draw = ImageDraw.Draw(backdrop)
    for x in range(60, 1280, 80):
        draw.line((x, 0, x - 120, 720), fill='#124252', width=2)
    draw.text((80, 100), 'NEXO / QA LOCAL / DATOS DE EJEMPLO', font=font, fill='#00e5ff')
    backdrop.save(target.parent / 'backdrop.png')
    print(f'QA_SYNTHETIC_VIDEO frames={len(frames)} fps={fps} duration={seconds}s bytes={target.stat().st_size}')


if __name__ == '__main__':
    main()
