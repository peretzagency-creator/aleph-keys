#!/usr/bin/env python3
"""Draws the Rozkladka app icon: two keycaps on paper, A behind, Ї in front, a red swap arc.
Writes tools/AppIcon.icns (and build/icon_1024.png for a look). PERETZ palette: paper #f8f6f0, ink #2e2e2e, red #be2e24."""
import os, subprocess, shutil, math
from PIL import Image, ImageDraw, ImageFilter, ImageFont, ImageChops

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
S = 4  # supersampling
W = 1024 * S
PAPER_TOP, PAPER_BOT = (252, 250, 245), (238, 233, 223)
INK, RED = (46, 46, 46), (190, 46, 36)


def font(size, weight="Semibold", rounded=False):
    f = ImageFont.truetype("/System/Library/Fonts/" + ("SFNSRounded.ttf" if rounded else "SFNS.ttf"), size)
    try:
        f.set_variation_by_name(weight)
    except Exception:
        pass
    return f


def squircle_mask(size, box, n=5.0):
    """Continuous-corner (superellipse) mask like macOS icons."""
    x0, y0, x1, y1 = box
    m = Image.new("L", (size, size), 0)
    d = ImageDraw.Draw(m)
    cx, cy, a, b = (x0 + x1) / 2, (y0 + y1) / 2, (x1 - x0) / 2, (y1 - y0) / 2
    pts = []
    for i in range(720):
        t = 2 * math.pi * i / 720
        c, s = math.cos(t), math.sin(t)
        pts.append((cx + a * math.copysign(abs(c) ** (2 / n), c), cy + b * math.copysign(abs(s) ** (2 / n), s)))
    d.polygon(pts, fill=255)
    return m


def vgrad(size, top, bot):
    g = Image.new("RGB", (1, size))
    for y in range(size):
        t = y / (size - 1)
        g.putpixel((0, y), tuple(round(top[i] + (bot[i] - top[i]) * t) for i in range(3)))
    return g.resize((size, size))


def keycap(canvas, box, letter, face_top, face_bot, ink, lift, letter_size):
    """A keycap: soft shadow, darker skirt, lighter face, letter."""
    x0, y0, x1, y1 = box
    w = x1 - x0
    r = int(w * 0.22)
    # shadow
    sh = Image.new("L", canvas.size, 0)
    ImageDraw.Draw(sh).rounded_rectangle((x0 + 10 * S, y0 + lift + 26 * S, x1 + 10 * S, y1 + lift + 30 * S), r, fill=110)
    sh = sh.filter(ImageFilter.GaussianBlur(30 * S))
    canvas.paste(Image.new("RGB", canvas.size, (120, 108, 92)), (0, 0), sh)
    # skirt (the side of the key)
    skirt = Image.new("L", canvas.size, 0)
    ImageDraw.Draw(skirt).rounded_rectangle((x0, y0 + lift, x1, y1 + lift), r, fill=255)
    canvas.paste(Image.new("RGB", canvas.size, tuple(int(c * 0.86) for c in face_bot)), (0, 0), skirt)
    # face
    inset = int(w * 0.07)
    fbox = (x0 + inset, y0 + int(inset * 0.55), x1 - inset, y1 - int(inset * 1.6))
    face = Image.new("L", canvas.size, 0)
    ImageDraw.Draw(face).rounded_rectangle(fbox, int(r * 0.8), fill=255)
    grad = vgrad(canvas.size[0], face_top, face_bot)
    canvas.paste(grad, (0, 0), face)
    # thin light edge on top of the face
    edge = Image.new("L", canvas.size, 0)
    ImageDraw.Draw(edge).rounded_rectangle(fbox, int(r * 0.8), outline=150, width=3 * S)
    edge = ImageChops.multiply(edge, vgrad(canvas.size[0], (255,) * 3, (0,) * 3).convert("L"))
    canvas.paste(Image.new("RGB", canvas.size, (255, 255, 255)), (0, 0), edge)
    # letter
    d = ImageDraw.Draw(canvas)
    f = font(letter_size)
    cx, cy = (fbox[0] + fbox[2]) / 2, (fbox[1] + fbox[3]) / 2
    d.text((cx, cy), letter, font=f, fill=ink, anchor="mm")


def main():
    img = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    # icon plate (macOS grid: 824 px plate inside 1024)
    pad = 100 * S
    plate_box = (pad, pad, W - pad, W - pad)
    # plate shadow
    sh = squircle_mask(W, (pad, pad + 14 * S, W - pad, W - pad + 14 * S)).filter(ImageFilter.GaussianBlur(22 * S))
    img.paste(Image.new("RGBA", (W, W), (0, 0, 0, 90)), (0, 0), sh)
    plate = vgrad(W, PAPER_TOP, PAPER_BOT)
    canvas = plate.copy()

    # back key: A
    k = 440 * S
    keycap(canvas, (168 * S, 150 * S, 168 * S + k, 150 * S + k), "A",
           (236, 232, 224), (222, 216, 205), (150, 143, 132), 26 * S, 236 * S)
    # front key: Ї
    keycap(canvas, (404 * S, 386 * S, 404 * S + k, 386 * S + k), "Ї",
           (255, 254, 251), (243, 239, 231), INK, 26 * S, 248 * S)

    # red swap arrow in the free corner, bottom left: from under A round to Ї
    d = ImageDraw.Draw(canvas)
    cx, cy, rr = 392 * S, 618 * S, 196 * S
    arc_box = (cx - rr, cy - rr, cx + rr, cy + rr)
    d.arc(arc_box, start=110, end=172, fill=RED, width=24 * S)
    a = math.radians(110)
    ex, ey = cx + rr * math.cos(a), cy + rr * math.sin(a)
    tx, ty = math.sin(a), -math.cos(a)   # counter-clockwise: towards Ї
    nx, ny = math.cos(a), math.sin(a)
    L, H = 70 * S, 44 * S
    tip = (ex + tx * L, ey + ty * L)
    d.polygon([tip, (ex + nx * H, ey + ny * H), (ex - nx * H, ey - ny * H)], fill=RED)
    mask = squircle_mask(W, plate_box)
    img.paste(canvas.convert("RGBA"), (0, 0), mask)
    # hairline rim
    rim = squircle_mask(W, plate_box)
    inner = squircle_mask(W, (pad + 3 * S, pad + 3 * S, W - pad - 3 * S, W - pad - 3 * S))
    rim = ImageChops.subtract(rim, inner)
    img.paste(Image.new("RGBA", (W, W), (0, 0, 0, 28)), (0, 0), rim)

    big = img.resize((1024, 1024), Image.LANCZOS)
    os.makedirs(os.path.join(ROOT, "build"), exist_ok=True)
    big.save(os.path.join(ROOT, "build", "icon_1024.png"))

    iconset = os.path.join(ROOT, "build", "AppIcon.iconset")
    shutil.rmtree(iconset, ignore_errors=True)
    os.makedirs(iconset)
    for base in (16, 32, 128, 256, 512):
        for scale in (1, 2):
            px = base * scale
            name = f"icon_{base}x{base}{'@2x' if scale == 2 else ''}.png"
            big.resize((px, px), Image.LANCZOS).save(os.path.join(iconset, name))
    subprocess.run(["iconutil", "-c", "icns", iconset, "-o", os.path.join(ROOT, "tools", "AppIcon.icns")], check=True)
    print("tools/AppIcon.icns")


if __name__ == "__main__":
    main()
