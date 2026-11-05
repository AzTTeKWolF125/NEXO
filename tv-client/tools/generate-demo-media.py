"""Recreate NEXO original demonstration clips and cover artwork."""

import importlib.util
import math
from pathlib import Path
import subprocess

from PIL import Image, ImageDraw, ImageFont


ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / "assets" / "demo"
WIDTH, HEIGHT = 854, 480
FPS, SECONDS = 25, 45
SAMPLES = (
    ("costa", "Costa al amanecer", "Horizonte costero", (0, 226, 242), 330),
    ("orbita", "Órbita", "Un viaje entre planetas", (159, 150, 255), 392),
    ("ciudad", "Ciudad de neón", "Luces después del anochecer", (247, 126, 188), 440),
)


def font(size, weight="Regular"):
    return ImageFont.truetype(str(ROOT / "assets" / "fonts" / f"Roboto-{weight}.ttf"), size)


def background(size, accent):
    small = Image.new("RGB", (120, 80))
    pixels = small.load()
    for y in range(80):
        for x in range(120):
            glow = max(0, 1 - math.hypot((x - 84) / 91, (y - 29) / 72)) ** 2 * 0.30
            pixels[x, y] = tuple(round(base + component * glow) for base, component in zip((7, 12, 25), accent))
    return small.resize(size, Image.Resampling.BICUBIC)


def illustration(draw, key, accent, x, y, scale):
    def box(bounds):
        return tuple(round(value * scale + (x if index % 2 == 0 else y)) for index, value in enumerate(bounds))

    if key == "costa":
        draw.ellipse(box((-52, -65, 52, 39)), fill=(42, 114, 149), outline=accent, width=max(1, round(2 * scale)))
        draw.rectangle(box((-125, -8, 125, 100)), fill=(7, 25, 44))
        for index in range(8):
            offset = 14 * index
            draw.line(box((-124 + (index % 3) * 19, -8 + offset, 124 - (index % 4) * 14, -8 + offset)),
                      fill=accent if index == 0 else (28, 77, 105), width=max(1, round(scale)))
        draw.polygon([box(point) for point in ((-126, 44), (-90, 35), (-46, 55), (-13, 100), (-126, 100))], fill=(4, 14, 27))
    elif key in ("orbita", "serie"):
        for index in range(24):
            sx = (index * 89 % 257) - 128
            sy = (index * 67 % 177) - 92
            draw.ellipse(box((sx, sy, sx + 2, sy + 2)), fill=(194, 210, 234))
        draw.ellipse(box((-62, -62, 62, 62)), fill=(53, 62, 139), outline=accent, width=max(1, round(2 * scale)))
        draw.arc(box((-113, -49, 112, 58)), 0, 171, fill=accent, width=max(1, round(2 * scale)))
        draw.arc(box((-113, -49, 112, 58)), 190, 338, fill=(96, 107, 156), width=max(1, round(scale)))
        draw.ellipse(box((73, -69, 96, -46)), fill=(114, 142, 220))
    else:
        draw.ellipse(box((-58, -82, 58, 34)), fill=(118, 61, 118), outline=accent, width=max(1, round(2 * scale)))
        for index, (height, width) in enumerate(((44, 28), (93, 24), (62, 30), (123, 27), (82, 23), (105, 30), (67, 26), (51, 20))):
            left = -125 + index * 32
            draw.rectangle(box((left, 96 - height, left + width, 96)), fill=(9, 17, 34), outline=(98, 74, 126))
            for row in range(104 - height, 89, 13):
                draw.rectangle(box((left + 6, row, left + 11, row + 3)), fill=accent)
        draw.line(box((-125, 99, 125, 99)), fill=accent, width=max(1, round(2 * scale)))


def cover(key, title, accent):
    size = (360, 240) if key in ("costa", "orbita") else (300, 450)
    width, height = size
    picture = background(size, accent)
    draw = ImageDraw.Draw(picture)
    illustration(draw, key, accent, width // 2, 92 if height == 240 else 177, 0.76 if height == 240 else 1.05)
    draw.rectangle((0, height - 64, width, height), fill=(7, 12, 25))
    draw.text((20, height - 55), "NEXO  /  DEMOSTRACIÓN", font=font(11, "Bold"), fill=accent)
    draw.text((20, height - 35), title, font=font(23, "Bold"), fill=(236, 244, 255))
    picture.save(OUTPUT / f"{key}.jpg", quality=87, optimize=True)


def clip(ffmpeg, key, title, description, accent, frequency):
    base = background((WIDTH, HEIGHT), accent)
    draw = ImageDraw.Draw(base)
    illustration(draw, key, accent, 633, 234, 1.31)
    draw.rounded_rectangle((52, 51, 181, 78), radius=13, outline=accent, width=1)
    draw.text((63, 56), "NEXO  /  DEMO", font=font(12, "Bold"), fill=accent)
    draw.text((52, 180), title, font=font(45, "Bold"), fill=(237, 244, 255))
    draw.text((54, 243), description, font=font(19), fill=(176, 192, 217))
    draw.text((54, 273), "Muestra audiovisual de NEXO", font=font(14), fill=(150, 169, 194))
    draw.line((54, 420, 800, 420), fill=(36, 52, 75), width=2)
    draw.text((54, 435), "SECUENCIA DE PRUEBA", font=font(11, "Bold"), fill=(153, 171, 196))
    timer_font = font(14, "Bold")
    total = FPS * SECONDS
    args = [ffmpeg, "-hide_banner", "-nostdin", "-loglevel", "error", "-y",
            "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{WIDTH}x{HEIGHT}", "-r", str(FPS), "-i", "pipe:0",
            "-f", "lavfi", "-i", f"sine=frequency={frequency}:sample_rate=48000:duration={SECONDS}",
            "-af", f"volume=0.20,tremolo=f=0.5:d=0.65,afade=t=in:d=0.4,afade=t=out:st={SECONDS - 0.4}:d=0.4",
            "-c:v", "libx264", "-threads", "2", "-preset", "fast", "-profile:v", "baseline", "-level:v", "3.0",
            "-pix_fmt", "yuv420p", "-crf", "24", "-maxrate", "112k", "-bufsize", "224k", "-g", "50",
            "-c:a", "aac", "-profile:a", "aac_low", "-b:a", "32k", "-movflags", "+faststart",
            str(OUTPUT / f"{key}.mp4")]
    with subprocess.Popen(args, stdin=subprocess.PIPE) as encode:
        for frame_index in range(total):
            image = base.copy()
            draw = ImageDraw.Draw(image)
            progress = frame_index / (total - 1)
            elapsed = frame_index / FPS
            end = 54 + round(746 * progress)
            draw.line((54, 420, end, 420), fill=accent, width=2)
            draw.ellipse((end - 3, 417, end + 3, 423), fill=accent)
            draw.text((756, 432), f"0:{int(elapsed):02d}", font=timer_font, fill=(237, 244, 255))
            orbit_x = 633 + round(152 * math.cos(elapsed / 2.3))
            orbit_y = 234 + round(112 * math.sin(elapsed / 2.3))
            draw.ellipse((orbit_x - 4, orbit_y - 4, orbit_x + 4, orbit_y + 4), fill=accent)
            encode.stdin.write(image.tobytes())
        encode.stdin.close()
        if encode.wait():
            raise RuntimeError(f"FFmpeg no pudo generar {key}.mp4")


def main():
    helper_path = ROOT / "tools" / "probe-media.py"
    spec = importlib.util.spec_from_file_location("media_probe", helper_path)
    helper = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(helper)
    ffmpeg = helper.find_ffmpeg({})
    OUTPUT.mkdir(parents=True, exist_ok=True)
    for key, title, description, accent, frequency in SAMPLES:
        cover(key, title, accent)
        clip(ffmpeg, key, title, description, accent, frequency)
    cover("serie", "Rutas de luz", (74, 215, 240))


if __name__ == "__main__":
    main()
