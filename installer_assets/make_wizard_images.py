"""Рисует картинки мастера установки (BMP) в стиле приложения. Запуск: python make_wizard_images.py"""
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

HERE = Path(__file__).parent
ICON = HERE.parent / "app.ico"
BG1, BG2 = (17, 19, 24), (26, 31, 42)       # графит
ACCENT, TEXT, MUTED = (91, 156, 255), (236, 239, 245), (140, 148, 163)
FONTS = ["/usr/share/fonts/opentype/inter/Inter-Bold.otf", "C:/Windows/Fonts/segoeuib.ttf", "DejaVuSans-Bold.ttf"]
FONTS_R = ["/usr/share/fonts/opentype/inter/Inter-Regular.otf", "C:/Windows/Fonts/segoeui.ttf", "DejaVuSans.ttf"]


def font(paths, size):
    for p in paths:
        try: return ImageFont.truetype(p, size)
        except OSError: continue
    return ImageFont.load_default()


def make_icon():
    """Иконка приложения: синяя плитка с буквами RMP (в цвет интерфейса)."""
    N = 1024
    tile = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    grad = Image.new("RGBA", (N, N)); gd = ImageDraw.Draw(grad)
    c1, c2 = (104, 167, 255), (47, 111, 228)
    for y in range(N):
        t = y / N; gd.line([(0, y), (N, y)], fill=tuple(int(c1[i] + (c2[i] - c1[i]) * t) for i in range(3)) + (255,))
    mask = Image.new("L", (N, N), 0); ImageDraw.Draw(mask).rounded_rectangle([0, 0, N - 1, N - 1], radius=int(N * 0.23), fill=255)
    tile.paste(grad, (0, 0), mask)
    d = ImageDraw.Draw(tile); size = int(N * 0.40)
    while True:                                           # подгоняем шрифт, чтобы RMRP влезало с полями
        f = font(FONTS, size); box = d.textbbox((0, 0), "RMRP", font=f)
        if box[2] - box[0] <= N * 0.76 or size < 40: break
        size -= 8
    d.text(((N - (box[2] - box[0])) / 2 - box[0], (N - (box[3] - box[1])) / 2 - box[1]), "RMRP", font=f, fill=(255, 255, 255))
    return tile


_ICON = None
def icon(size):
    global _ICON
    if _ICON is None: _ICON = make_icon()
    return _ICON.resize((size, size), Image.LANCZOS)


def large(w, h):
    k = 4; W, H = w * k, h * k
    im = Image.new("RGB", (W, H), BG1); d = ImageDraw.Draw(im)
    for y in range(H):                                   # вертикальный градиент
        t = y / H; d.line([(0, y), (W, y)], fill=tuple(int(BG1[i] + (BG2[i] - BG1[i]) * t) for i in range(3)))
    d.rectangle([0, 0, 3 * k, H], fill=ACCENT)           # акцентная полоса слева
    s = int(w * 0.46 * k); ic = icon(s)
    im.paste(ic, (int(w * 0.14 * k), int(h * 0.10 * k)), ic)
    x = int(w * 0.14 * k)
    d.text((x, int(h * 0.36 * k)), "RMRP", font=font(FONTS, int(w * 0.17 * k)), fill=TEXT)
    d.text((x, int(h * 0.36 * k) + int(w * 0.19 * k)), "Assistant", font=font(FONTS, int(w * 0.17 * k)), fill=TEXT)
    d.rectangle([x, int(h * 0.60 * k), x + int(w * 0.14 * k), int(h * 0.60 * k) + 2 * k], fill=ACCENT)
    f = font(FONTS_R, int(w * 0.082 * k))
    for i, line in enumerate(["Правила RMRP", "за секунды.", "Сервер «Патрики»"]):
        d.text((x, int(h * 0.64 * k) + i * int(w * 0.12 * k)), line, font=f, fill=TEXT if i < 2 else MUTED)
    return im.resize((w, h), Image.LANCZOS)


def small(n):
    k = 4; N = n * k
    im = Image.new("RGB", (N, N), (255, 255, 255)); ic = icon(int(N * 0.86)); o = (N - ic.width) // 2
    im.paste(ic, (o, o), ic)
    return im.resize((n, n), Image.LANCZOS)


if __name__ == "__main__":
    for w, h, tag in [(164, 314, "100"), (246, 459, "150"), (328, 628, "200")]:
        large(w, h).save(HERE / f"wizard_{tag}.bmp")
    for n, tag in [(55, "100"), (82, "150"), (110, "200")]:
        small(n).save(HERE / f"wizard_small_{tag}.bmp")
    make_icon().save(ICON, sizes=[(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)])
    print("ok")
