"""KatGaya launcher icon: a rupee coin cut in two, on the app's teal.

Colours are the app theme's own (ColorScheme.fromSeed(0xFF00897B), light):
primary 006B5F (background), primaryContainer 9EF2E3 (coin),
onPrimaryContainer 005048 (rupee sign and rim)."""
import math, os, sys
from PIL import Image, ImageDraw, ImageFont, ImageChops

BG = (0x00, 0x6B, 0x5F, 255)
COIN = (0x9E, 0xF2, 0xE3, 255)
INK = (0x00, 0x50, 0x48, 255)
FONT = 'C:/Windows/Fonts/seguibl.ttf'


def mark(size, coin=COIN, ink=INK, scale=1.0):
    """The coin with a slice cut from its edge (stopping short of the
    rupee sign) and pulled away; both cut edges outlined. Matches KatMark in
    lib/ui/widgets/brand.dart. Transparent background."""
    S = size * 4
    c = S / 2
    r = S * 0.5 * scale * 0.80
    w = r * 0.07
    a0, a1 = -80, -12            # degrees, clockwise from +x (as in Flutter)
    inner, outer = r * 0.46, r * 1.3
    mid = math.radians((a0 + a1) / 2)
    pull = r * 0.36
    ox, oy = math.cos(mid) * pull, math.sin(mid) * pull
    bx, by = -ox * 0.40, -oy * 0.40

    face = Image.new('RGBA', (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(face)
    d.ellipse([c - r, c - r, c + r, c + r], fill=coin)
    d.ellipse([c - r + w * 1.7, c - r + w * 1.7, c + r - w * 1.7, c + r - w * 1.7], outline=ink, width=int(w))
    f = ImageFont.truetype(FONT, int(r * 0.88))
    d.text((c - r * 0.14, c + r * 0.16), '\u20b9', font=f, fill=ink, anchor='mm')
    # Outline along the cut edges (half of it falls outside each piece).
    ew = int(w * 2)
    for a in (a0, a1):
        t = math.radians(a)
        p0 = (c + math.cos(t) * inner, c + math.sin(t) * inner)
        d.line([p0, (c + math.cos(t) * outer, c + math.sin(t) * outer)], fill=ink, width=ew)
        d.ellipse([p0[0] - w, p0[1] - w, p0[0] + w, p0[1] + w], fill=ink)
    d.arc([c - inner - w, c - inner - w, c + inner + w, c + inner + w], a0, a1, fill=ink, width=ew)
    # Keep the coin's own outline: nothing outside the circle.
    circle = Image.new('L', (S, S), 0)
    ImageDraw.Draw(circle).ellipse([c - r, c - r, c + r, c + r], fill=255)
    face.putalpha(ImageChops.multiply(face.getchannel('A'), circle))

    cut = Image.new('L', (S, S), 0)
    cd = ImageDraw.Draw(cut)
    cd.pieslice([c - outer, c - outer, c + outer, c + outer], a0, a1, fill=255)
    cd.ellipse([c - inner, c - inner, c + inner, c + inner], fill=0)
    alpha = face.getchannel('A')
    body_mask = ImageChops.subtract(alpha, cut)
    piece_mask = ImageChops.multiply(alpha, cut)

    def part(mask, dx, dy):
        im = Image.new('RGBA', (S, S), (0, 0, 0, 0))
        im.paste(face, (0, 0), mask)
        return im.transform((S, S), Image.AFFINE, (1, 0, -dx, 0, 1, -dy), Image.BICUBIC)

    img = Image.new('RGBA', (S, S), (0, 0, 0, 0))
    img.alpha_composite(part(body_mask, bx, by))
    img.alpha_composite(part(piece_mask, ox + bx, oy + by))
    return img.resize((size, size), Image.LANCZOS)


def rounded(size, radius=0.22, color=BG):
    S = size * 4
    m = Image.new('RGBA', (S, S), (0, 0, 0, 0))
    ImageDraw.Draw(m).rounded_rectangle([0, 0, S - 1, S - 1], radius=int(S * radius), fill=color)
    return m.resize((size, size), Image.LANCZOS)


def legacy(size):
    base = rounded(size)
    base.alpha_composite(mark(size, scale=0.86))
    return base


def main(res, preview):
    dens = {'mdpi': 1, 'hdpi': 1.5, 'xhdpi': 2, 'xxhdpi': 3, 'xxxhdpi': 4}
    for name, k in dens.items():
        folder = os.path.join(res, f'mipmap-{name}')
        os.makedirs(folder, exist_ok=True)
        legacy(int(48 * k)).save(os.path.join(folder, 'ic_launcher.png'))
        # Adaptive layers are 108dp; the launcher's mask keeps the middle
        # 66dp, so the coin sits in about 60% of the square.
        fg = mark(int(108 * k), scale=0.53)
        fg.save(os.path.join(folder, 'ic_launcher_foreground.png'))
        mono = Image.new('RGBA', fg.size, (255, 255, 255, 0))
        # Themed icons: one colour, the shape (with the rupee cut out).
        solid = mark(int(108 * k), coin=(255, 255, 255, 255), ink=(0, 0, 0, 0), scale=0.53)
        solid.save(os.path.join(folder, 'ic_launcher_monochrome.png'))
    big = legacy(512)
    big.save(preview)


if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2])
