from __future__ import annotations

from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter, ImageFont


ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "platform_exports" / "amazon_assets"
LOGO = ROOT / "nexoLogoApp.png"


BG = (5, 8, 18)
PANEL = (18, 24, 42)
PANEL2 = (22, 32, 56)
TEXT = (246, 249, 255)
MUTED = (151, 166, 195)
CYAN = (0, 211, 255)
BLUE = (18, 93, 255)
PURPLE = (102, 88, 255)
GREEN = (36, 210, 145)
PINK = (255, 79, 128)
ORANGE = (255, 161, 67)


def font(size: int, bold: bool = False) -> ImageFont.FreeTypeFont:
    candidates = [
        "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf" if bold else "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
        "/usr/share/fonts/truetype/liberation2/LiberationSans-Bold.ttf" if bold else "/usr/share/fonts/truetype/liberation2/LiberationSans-Regular.ttf",
    ]
    for path in candidates:
        if Path(path).exists():
            return ImageFont.truetype(path, size)
    return ImageFont.load_default()


def ensure_dirs() -> None:
    for sub in ["icons", "tablet/screenshots", "firetv/screenshots", "promo"]:
        (OUT / sub).mkdir(parents=True, exist_ok=True)


def rounded(draw: ImageDraw.ImageDraw, box, radius, fill, outline=None, width=1):
    draw.rounded_rectangle(box, radius=radius, fill=fill, outline=outline, width=width)


def gradient(size, top=BG, bottom=(9, 14, 32)):
    w, h = size
    img = Image.new("RGB", size, top)
    px = img.load()
    for y in range(h):
        t = y / max(1, h - 1)
        for x in range(w):
            glow = max(0, 1 - ((x / w - 0.82) ** 2 + (y / h - 0.12) ** 2) * 5)
            r = int(top[0] * (1 - t) + bottom[0] * t + PURPLE[0] * glow * 0.16)
            g = int(top[1] * (1 - t) + bottom[1] * t + CYAN[1] * glow * 0.10)
            b = int(top[2] * (1 - t) + bottom[2] * t + BLUE[2] * glow * 0.18)
            px[x, y] = (min(255, r), min(255, g), min(255, b))
    return img


def paste_logo(img: Image.Image, box, opacity=1.0):
    logo = Image.open(LOGO).convert("RGBA")
    x1, y1, x2, y2 = box
    logo.thumbnail((x2 - x1, y2 - y1), Image.Resampling.LANCZOS)
    layer = Image.new("RGBA", img.size, (0, 0, 0, 0))
    x = x1 + ((x2 - x1) - logo.width) // 2
    y = y1 + ((y2 - y1) - logo.height) // 2
    if opacity < 1:
        a = logo.getchannel("A").point(lambda p: int(p * opacity))
        logo.putalpha(a)
    layer.alpha_composite(logo, (x, y))
    img.alpha_composite(layer) if img.mode == "RGBA" else img.paste(layer.convert("RGB"), mask=layer.getchannel("A"))


def make_icons():
    logo = Image.open(LOGO).convert("RGBA")
    for name, size in [("tablet_large_icon.png", 512), ("tablet_small_icon.png", 114)]:
        canvas = Image.new("RGBA", (size, size), (0, 0, 0, 0))
        badge = Image.new("RGBA", (size, size), (0, 0, 0, 0))
        d = ImageDraw.Draw(badge)
        margin = max(8, size // 12)
        d.rounded_rectangle((margin, margin, size - margin, size - margin), radius=size // 5, fill=(7, 13, 31, 230))
        d.rounded_rectangle((margin + 2, margin + 2, size - margin - 2, size - margin - 2), radius=size // 5, outline=(0, 211, 255, 130), width=max(2, size // 64))
        canvas.alpha_composite(badge)
        work = logo.copy()
        work.thumbnail((int(size * 0.72), int(size * 0.72)), Image.Resampling.LANCZOS)
        canvas.alpha_composite(work, ((size - work.width) // 2, (size - work.height) // 2))
        canvas.save(OUT / "icons" / name)

    tv = gradient((1280, 720)).convert("RGB")
    overlay = Image.new("RGBA", tv.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(overlay)
    d.rounded_rectangle((120, 98, 1160, 622), radius=42, fill=(7, 13, 31, 210), outline=(0, 211, 255, 120), width=4)
    tv = Image.alpha_composite(tv.convert("RGBA"), overlay)
    paste_logo(tv, (245, 160, 590, 505))
    d = ImageDraw.Draw(tv)
    d.text((630, 236), "NEXO", font=font(88, True), fill=TEXT)
    d.text((634, 340), "IPTV Player", font=font(42, False), fill=(183, 229, 255))
    tv.convert("RGB").save(OUT / "icons" / "firetv_app_icon_1280x720.png")


def draw_header(d, w, title, subtitle=None):
    d.text((64, 42), title, font=font(42, True), fill=TEXT)
    if subtitle:
        d.text((66, 96), subtitle, font=font(20), fill=MUTED)
    d.text((w - 260, 46), "NEXO", font=font(30, True), fill=TEXT)
    d.rounded_rectangle((w - 84, 42, w - 42, 84), radius=18, fill=(0, 211, 255, 50), outline=(0, 211, 255, 150), width=2)


def draw_tile(d, box, color, title, subtitle, icon_label, focused=False):
    x1, y1, x2, y2 = box
    fill = tuple(int(c * 0.30) for c in color)
    rounded(d, box, 24, fill, outline=(255, 255, 255, 225) if focused else (255, 255, 255, 35), width=4 if focused else 1)
    d.rounded_rectangle((x1, y2 - 58, x2, y2), radius=24, fill=(0, 0, 0, 74))
    d.text((x1 + 34, y1 + 34), icon_label, font=font(44, True), fill=(255, 255, 255))
    d.text((x1 + 34, y1 + 96), title, font=font(30, True), fill=TEXT)
    d.text((x1 + 34, y2 - 43), subtitle, font=font(18), fill=(220, 232, 248))


def draw_sidebar(d, h, active):
    labels = [("home", "Inicio", "H"), ("live", "TV", "TV"), ("vod", "Cine", "V"), ("series", "Series", "S"), ("settings", "Ajustes", "⚙")]
    x = 30
    y = 170
    for key, label, glyph in labels:
        selected = key == active
        fill = (0, 211, 255, 45) if selected else (18, 24, 42, 210)
        outline = (0, 211, 255, 170) if selected else (255, 255, 255, 26)
        d.rounded_rectangle((x, y, x + 78, y + 70), radius=22, fill=fill, outline=outline, width=2 if selected else 1)
        d.text((x + 19, y + 18), glyph, font=font(20, True), fill=TEXT if selected else MUTED)
        y += 86


def screenshot_firetv_dashboard():
    w, h = 1920, 1080
    img = gradient((w, h)).convert("RGBA")
    d = ImageDraw.Draw(img)
    draw_sidebar(d, h, "home")
    draw_header(d, w, "Inicio", "TV en directo, peliculas, series y descargas")
    draw_tile(d, (170, 190, 770, 700), CYAN, "TV en directo", "340 canales disponibles", "LIVE", True)
    draw_tile(d, (820, 190, 1335, 445), PINK, "Peliculas", "Catalogo actualizado", "VOD")
    draw_tile(d, (1380, 190, 1830, 445), PURPLE, "Series", "Temporadas y episodios", "SER")
    draw_tile(d, (820, 490, 1120, 700), GREEN, "EPG", "Guia de programacion", "EPG")
    draw_tile(d, (1160, 490, 1480, 700), BLUE, "Actualizar", "Solo por seccion", "SYNC")
    draw_tile(d, (1520, 490, 1830, 700), ORANGE, "Ajustes", "Cuenta y cache", "CFG")
    d.text((170, 772), "Continuar viendo", font=font(28, True), fill=TEXT)
    for i, (name, color) in enumerate([("Pelicula destacada", PINK), ("Serie T1-E4", PURPLE), ("Documental", CYAN)]):
        x = 170 + i * 480
        rounded(d, (x, 825, x + 420, 990), 22, (22, 32, 56), outline=(255, 255, 255, 40))
        d.rectangle((x + 20, 850, x + 160, 965), fill=tuple(int(c * 0.55) for c in color))
        d.text((x + 184, 854), name, font=font(22, True), fill=TEXT)
        d.text((x + 184, 892), "Continuar desde donde quedaste", font=font(16), fill=MUTED)
        d.rounded_rectangle((x + 184, 940, x + 380, 952), radius=6, fill=(255, 255, 255, 35))
        d.rounded_rectangle((x + 184, 940, x + 284, 952), radius=6, fill=CYAN)
    img.convert("RGB").save(OUT / "firetv/screenshots/firetv_01_dashboard.png")


def screenshot_firetv_live():
    w, h = 1920, 1080
    img = gradient((w, h), bottom=(3, 9, 24)).convert("RGBA")
    d = ImageDraw.Draw(img)
    draw_sidebar(d, h, "live")
    draw_header(d, w, "TV en directo", "Categorias, favoritos e historial")
    rounded(d, (170, 150, 570, 990), 24, (12, 20, 38), outline=(255, 255, 255, 32))
    d.text((205, 190), "Categorias", font=font(28, True), fill=TEXT)
    cats = [("TODO", "340"), ("Favoritos", "12"), ("Continuar", "8"), ("Nacionales", "48"), ("Deportes", "26"), ("Infantiles", "15")]
    for i, (name, count) in enumerate(cats):
        y = 245 + i * 94
        sel = i == 0
        rounded(d, (200, y, 540, y + 64), 18, (0, 211, 255, 68) if sel else (255, 255, 255, 16), outline=(0, 211, 255, 150) if sel else None, width=2)
        d.text((222, y + 18), name, font=font(20, True), fill=TEXT)
        d.text((493, y + 18), count, font=font(18), fill=MUTED)
    rounded(d, (610, 150, 1185, 990), 24, (12, 20, 38), outline=(255, 255, 255, 32))
    d.text((645, 190), "Canales", font=font(28, True), fill=TEXT)
    for i in range(8):
        y = 250 + i * 82
        focused = i == 1
        rounded(d, (645, y, 1148, y + 62), 16, (0, 211, 255, 55) if focused else (255, 255, 255, 14), outline=(255, 255, 255, 205) if focused else None, width=3)
        d.rounded_rectangle((665, y + 12, 720, y + 50), radius=10, fill=(28 + i * 13, 120, 180))
        d.text((740, y + 12), f"Canal {i + 1}", font=font(20, True), fill=TEXT)
        d.text((740, y + 38), "Programacion disponible", font=font(15), fill=MUTED)
    rounded(d, (1230, 150, 1835, 540), 24, (8, 16, 32), outline=(255, 255, 255, 32))
    d.rectangle((1260, 185, 1805, 490), fill=(24, 42, 70))
    d.text((1300, 315), "Vista previa del canal", font=font(34, True), fill=(206, 235, 255))
    rounded(d, (1230, 590, 1835, 990), 24, (12, 20, 38), outline=(255, 255, 255, 32))
    d.text((1270, 630), "Ahora", font=font(26, True), fill=TEXT)
    d.text((1270, 678), "Informacion de guia sincronizada", font=font(20), fill=MUTED)
    d.rounded_rectangle((1270, 740, 1780, 750), radius=6, fill=(255, 255, 255, 40))
    d.rounded_rectangle((1270, 740, 1515, 750), radius=6, fill=CYAN)
    img.convert("RGB").save(OUT / "firetv/screenshots/firetv_02_live.png")


def screenshot_firetv_player():
    w, h = 1920, 1080
    img = Image.new("RGBA", (w, h), (2, 5, 12, 255))
    d = ImageDraw.Draw(img)
    for i in range(0, w, 120):
        color = (10 + i % 80, 26, 46 + i % 90)
        d.rectangle((i, 0, i + 120, h), fill=color)
    veil = Image.new("RGBA", (w, h), (0, 0, 0, 105))
    img = Image.alpha_composite(img, veil)
    d = ImageDraw.Draw(img)
    d.text((90, 72), "Canal Nacional HD", font=font(34, True), fill=TEXT)
    d.rounded_rectangle((90, 860, 1830, 1010), radius=28, fill=(0, 0, 0, 135))
    controls = [("⏮", "Anterior"), ("↺10", "-10s"), ("▶", "Pausa"), ("10↻", "+10s"), ("⏭", "Siguiente"), ("⚙", "Audio/Subs")]
    for i, (glyph, label) in enumerate(controls):
        x = 180 + i * 260
        d.ellipse((x, 888, x + 72, 960), fill=(0, 211, 255, 210) if i == 2 else (255, 255, 255, 30), outline=(255, 255, 255, 70), width=2)
        d.text((x + 14, 905), glyph, font=font(21, True), fill=TEXT)
        d.text((x - 18, 970), label, font=font(16), fill=(220, 232, 248))
    d.rounded_rectangle((430, 815, 1600, 825), radius=5, fill=(255, 255, 255, 48))
    d.rounded_rectangle((430, 815, 820, 825), radius=5, fill=CYAN)
    d.text((430, 782), "Ahora: contenido en vivo", font=font(20, True), fill=TEXT)
    img.convert("RGB").save(OUT / "firetv/screenshots/firetv_03_player.png")


def tablet_frame(title, subtitle, active="home"):
    w, h = 1280, 800
    img = gradient((w, h)).convert("RGBA")
    d = ImageDraw.Draw(img)
    d.text((46, 34), "NEXO", font=font(30, True), fill=TEXT)
    d.text((46, 86), title, font=font(42, True), fill=TEXT)
    d.text((48, 140), subtitle, font=font(18), fill=MUTED)
    nav = [("Inicio", "home"), ("TV", "live"), ("Cine", "vod"), ("Series", "series"), ("Ajustes", "settings")]
    x = 46
    for label, key in nav:
        sel = key == active
        tw = d.textlength(label, font=font(16, True))
        d.rounded_rectangle((x, 720, x + tw + 34, 764), radius=18, fill=(0, 211, 255, 70) if sel else (18, 24, 42, 230), outline=(0, 211, 255, 150) if sel else (255, 255, 255, 25))
        d.text((x + 17, 732), label, font=font(16, True), fill=TEXT if sel else MUTED)
        x += int(tw) + 54
    return img, d


def screenshot_tablet_dashboard():
    img, d = tablet_frame("Inicio", "Una experiencia IPTV fluida para TV y celular", "home")
    draw_tile(d, (46, 200, 430, 520), CYAN, "TV en directo", "Canales por categoria", "LIVE", True)
    draw_tile(d, (462, 200, 815, 400), PINK, "Peliculas", "Continuar viendo", "VOD")
    draw_tile(d, (850, 200, 1232, 400), PURPLE, "Series", "Temporadas ordenadas", "SER")
    draw_tile(d, (462, 430, 815, 610), GREEN, "Descargas", "Modo offline movil", "DOWN")
    draw_tile(d, (850, 430, 1232, 610), ORANGE, "Ajustes", "Cuenta y cache", "CFG")
    img.convert("RGB").save(OUT / "tablet/screenshots/tablet_01_dashboard.png")


def screenshot_tablet_content():
    img, d = tablet_frame("Peliculas", "Filtros, favoritos y continuar viendo", "vod")
    rounded(d, (46, 190, 300, 680), 24, (12, 20, 38), outline=(255, 255, 255, 35))
    for i, label in enumerate(["TODO 240", "Favoritos 12", "Continuar 6", "Accion 42", "Drama 31"]):
        y = 225 + i * 78
        rounded(d, (76, y, 270, y + 48), 16, (0, 211, 255, 68) if i == 2 else (18, 24, 42, 235), outline=(255, 255, 255, 25))
        d.text((96, y + 13), label, font=font(15, True), fill=TEXT if i == 2 else MUTED)
    for i in range(8):
        x = 340 + (i % 4) * 215
        y = 190 + (i // 4) * 245
        focused = i == 0
        rounded(d, (x, y, x + 172, y + 220), 18, (24, 34, 58), outline=(255, 255, 255, 220) if focused else (255, 255, 255, 30), width=3 if focused else 1)
        d.rectangle((x + 16, y + 16, x + 156, y + 156), fill=(45 + i * 18, 72, 130))
        d.text((x + 16, y + 170), f"Titulo {i + 1}", font=font(16, True), fill=TEXT)
        d.rounded_rectangle((x + 16, y + 198, x + 150, y + 206), radius=4, fill=(255, 255, 255, 35))
        d.rounded_rectangle((x + 16, y + 198, x + 80, y + 206), radius=4, fill=CYAN)
    img.convert("RGB").save(OUT / "tablet/screenshots/tablet_02_content.png")


def screenshot_tablet_player():
    img = Image.new("RGBA", (1280, 800), (4, 8, 18, 255))
    d = ImageDraw.Draw(img)
    for y in range(0, 800, 80):
        d.rectangle((0, y, 1280, y + 80), fill=(8, 18 + y // 20, 40 + y // 12))
    img = Image.alpha_composite(img, Image.new("RGBA", img.size, (0, 0, 0, 96)))
    d = ImageDraw.Draw(img)
    d.text((54, 45), "Reproductor", font=font(32, True), fill=TEXT)
    d.text((54, 90), "Audio, subtitulos y progreso", font=font(18), fill=MUTED)
    rounded(d, (90, 575, 1190, 735), 28, (0, 0, 0, 135))
    d.rounded_rectangle((150, 625, 1130, 635), radius=6, fill=(255, 255, 255, 50))
    d.rounded_rectangle((150, 625, 520, 635), radius=6, fill=CYAN)
    d.text((150, 590), "Serie T1-E4", font=font(20, True), fill=TEXT)
    for i, label in enumerate(["-10", "Play", "+10", "Audio", "Subs"]):
        x = 270 + i * 150
        d.rounded_rectangle((x, 655, x + 96, 704), radius=20, fill=(0, 211, 255, 70) if i == 1 else (255, 255, 255, 22), outline=(255, 255, 255, 70))
        d.text((x + 22, 668), label, font=font(15, True), fill=TEXT)
    img.convert("RGB").save(OUT / "tablet/screenshots/tablet_03_player.png")


def make_promo_and_background():
    bg = gradient((1920, 1080)).convert("RGBA")
    d = ImageDraw.Draw(bg)
    paste_logo(bg, (92, 122, 430, 460), opacity=0.96)
    d.text((500, 220), "NEXO", font=font(86, True), fill=TEXT)
    d.text((506, 332), "IPTV para TV, tablets y celulares", font=font(40), fill=(205, 232, 255))
    for i, (label, color) in enumerate([("TV en directo", CYAN), ("Peliculas", PINK), ("Series", PURPLE), ("Descargas", GREEN)]):
        x = 510 + i * 315
        rounded(d, (x, 530, x + 260, 690), 28, tuple(int(c * 0.35) for c in color), outline=(255, 255, 255, 55))
        d.text((x + 30, 590), label, font=font(22, True), fill=TEXT)
    d.text((506, 790), "Catalogo cacheado, controles remotos y reproduccion optimizada.", font=font(28), fill=MUTED)
    bg.convert("RGB").save(OUT / "firetv" / "background_1920x1080.png")

    promo = bg.resize((1024, 576), Image.Resampling.LANCZOS).crop((0, 38, 1024, 538))
    promo.save(OUT / "promo" / "promotional_1024x500.png")


def main():
    ensure_dirs()
    make_icons()
    screenshot_firetv_dashboard()
    screenshot_firetv_live()
    screenshot_firetv_player()
    screenshot_tablet_dashboard()
    screenshot_tablet_content()
    screenshot_tablet_player()
    make_promo_and_background()


if __name__ == "__main__":
    main()
